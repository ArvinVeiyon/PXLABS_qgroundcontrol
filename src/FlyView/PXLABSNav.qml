/****************************************************************************
 *
 * PXLABS G-Control: AutoNav controller (shared state, no UI). One instance in
 * MainWindow (mainWindow.autoNav); the Fly View AutoNav panel drives it.
 *
 * Rover side: companion rover_nav_manager, contract "Navigation" (Terra
 * outbox/2026-12-23_rover_map_contract.md, 2026-12-24) via pxlabs_cli nav-*.
 *
 * START SEQUENCE (Vinoth 2026-12-24, PXL-GC-UM-001 §6.10):
 *   Preview + Send in Manual, DISARMED (nothing moves) -> arm in Manual ->
 *   switch to AutoNav (rover holds zero speed) -> slide Start = the only thing
 *   that makes it drive. Stop keeps the plan (Start = continue); Cancel drops it.
 *
 * Keep-alive: nav-watch runs nav-status in a loop over ONE SSH session while a
 * ground rover is connected. This controller sends a heartbeat every 0.5 s;
 * if G-Control hangs or dies, the loop ends within ~2 s and the rover holds
 * (link_lost after 5 s without a poll). Nothing here resumes by itself.
 *
 * G-Control checks are an extra layer only: the rover refuses nav-start unless
 * PX4 is armed AND in AutoNav AND its position is good.
 *
 ****************************************************************************/

import QtQuick

import QGroundControl
import QGroundControl.PXLABS

Item {
    id: _nav
    visible: false

    // ---- inputs (MainWindow) ------------------------------------------------
    property bool   wanted:  false            // a ground rover is connected
    property bool   armed:   false            // PX4 armed (G-Control's own view, MAVLink)
    property string flightMode: ""            // PX4 mode name (MAVLink); "" = unknown

    // ---- status from the rover (nav-watch) ----------------------------------
    property var    status:       null        // last {"ok":true,...} status, or null
    property double statusMs:     0
    property string managerError: ""          // e.g. "nav manager not running (no spool)"
    property string watchError:   ""
    // Monotonic clock (Codex R14D-3, R14E-2): Pxlabs.monoMs() (QElapsedTimer), read at every send,
    // receive and watchdog check; never the PC wall clock and never timer-tick counting.
    property double _now: Pxlabs.monoMs()
    function _clock() { _now = Pxlabs.monoMs(); return _now }
    readonly property bool watchActive: _stream !== null
    readonly property bool fresh: watchActive && status !== null && statusMs > 0 && (_now - statusMs) < staleMs
    property int    staleMs:      3000
    readonly property string navState: fresh ? (status.state || "unknown") : "unknown"
    readonly property bool planLoaded: fresh && status.plan_loaded === true
    readonly property bool resumable:  fresh && status.resumable === true
    readonly property var  job:        fresh && status.job ? status.job : null
    readonly property var  plan:       fresh && status.plan ? status.plan : null
    readonly property bool px4AutoNav: fresh && status.px4 ? status.px4.autonav === true : false
    readonly property bool driving:    fresh && (navState === "running" || navState === "waiting")
    readonly property var  limits:     fresh && status.limits ? status.limits : null
    // Motion state UNKNOWN: no fresh status although the rover was driving recently, or the
    // last start/stop got no answer. Shown as a warning and keeps the floating STOP visible.
    // possibleMotion latches on Start dispatch and on any driving report. ONLY a status from a
    // poll made AFTER the Start was answered, saying "not driving", clears it (Codex R14B-3, R14C-1).
    property bool   possibleMotion: false
    property double _motionClearAfterMs: 0      // a status counts only if the rover wrote it after this
    // Rover clock against ours. The answer was written before it arrived, so (arrival - rover time) is never
    // smaller than the true difference; the smallest of the last answers is the best limit (for live data age).
    property var    _clockOffsets: []
    readonly property double clockOffsetMax: _clockOffsets.length ? Math.min.apply(null, _clockOffsets) : NaN
    function _clockSample(o) {
        if (typeof o.stamp_utc !== "number" || typeof o.age_s !== "number" || !(o.stamp_utc > 0) || !(o.age_s >= 0)) return
        _clockOffsets = _clockOffsets.concat([_now - (o.stamp_utc + o.age_s) * 1000]).slice(-10)
    }
    property int    _motionClearAfterBeat: 0
    onDrivingChanged: if (driving) possibleMotion = true
    // Not tied to "wanted": choosing another vehicle must not take the STOP away (Codex full review).
    readonly property bool motionUnknown: !fresh && (possibleMotion || outcomeUnknown)
    // The floating Fly View STOP: from Start dispatch through any uncertainty.
    readonly property bool showStop: driving || possibleMotion || motionUnknown || stopping || starting || stopFailed || unresolvedStopSeq !== null
    property bool   stopFailed: false         // the last Stop / Cancel was not confirmed by the rover
    // stop_seq a Start carried whose outcome is UNKNOWN (-1 = none). Until the rover shows a later
    // stop, that Start may still arrive and drive: keep STOP up and say so.
    property var    unresolvedStopSeq: null
    // Effective plan on the ROVER (what Start would run): a loaded plan wins over a kept job
    // when their ids differ (re-target loaded before a stop, contract).
    readonly property bool newPlanOverJob: plan !== null && job !== null && plan.plan_id !== undefined &&
                                           job.plan_id !== undefined && plan.plan_id !== job.plan_id
    readonly property string roverPlanName: plan && plan.name ? plan.name : job && job.name ? job.name : ''
    signal statusUpdated()

    // ---- path preview -------------------------------------------------------
    // {key, map, kind:"goto"|"mission", legs:[[[x,y],...] | null], length_m, ok, reason}
    property var    preview:   null
    property bool   previewing: false
    property int    _previewGen: 0

    // ---- commands -----------------------------------------------------------
    property var    _sendReq:   null
    property var    _startReq:  null
    property var    _stopReq:   null
    readonly property bool sending:  _sendReq !== null
    readonly property bool starting: _startReq !== null
    readonly property bool stopping: _stopReq !== null
    property string sentKey:   ""             // key of the plan G-Control last sent OK (this session)
    property string sentPlanId: ""            // the rover's plan_id for that send (from its reply)
    property string feedback:  ""
    property bool   feedbackError: false
    property bool   outcomeUnknown: false     // last start/stop/send: the rover did not answer

    property var    _stream:    null
    // After a lost stream, wait longer than the rover's 5 s keep-alive watchdog + the remote
    // loop's 2 s read timeout before reconnecting, so the rover is sure to hold (Codex R14B-2).
    property int    _restartMs: 8000
    property int    heartbeatMs: 500
    // Heartbeats renew the rover keep-alive ONLY while the stream answers with a VALID status
    // (Codex R14-2, R14B-2). A new session sends ONE probe beat; continuous beats start only after
    // a valid status line. No valid status for aliveMs -> no beat, drop the session, wait _restartMs.
    property double _lastLineMs:   0        // SEND time of the beat behind the last valid status
    // Beat ids (Codex R14C-3): each beat is a number; the rover echoes the newest one before each
    // status. A status is dated by when G-Control SENT that beat, so delayed output is never fresh.
    property int    _beatId:       0
    property var    _beatSent:     ({})
    property double _echoSentMs:   0
    property int    _echoId:       0
    // The rover renews its keep-alive only for a beat that names an answer it sent less than 3 s ago
    // (companion 2026-12-25): a beat delayed on the way can no longer keep the rover driving.
    property int    _ackId:        0
    property int    _lastPollId:   0        // newest beat answered on this stream: an older answer is refused
    function _beat() {
        if (!_stream) return
        const now = _clock()
        _beatId++
        const m = _beatSent
        m[_beatId] = now
        for (const k in m) if (now - m[k] > 15000) delete m[k]
        _stream.send(_beatId + ":" + (_ackId > 0 ? _ackId : ""))
    }
    property double _watchStartMs: 0
    property int    aliveMs:       4000
    property int    connectGraceMs: 8000
    readonly property bool _gotStatus: _lastLineMs > 0 && _lastLineMs >= _watchStartMs
    readonly property bool _streamAlive: _stream !== null && _gotStatus && _now - _lastLineMs < aliveMs
    readonly property bool _probeExpired: _stream !== null && !_gotStatus && _now - _watchStartMs >= connectGraceMs

    function _say(t, e) { feedback = t; feedbackError = e === true }

    // ---- watch lifecycle ----------------------------------------------------
    onWantedChanged: wanted ? _startWatch() : _stopWatch()
    Component.onCompleted: if (wanted) _startWatch()
    Component.onDestruction: _stopWatch()

    function _startWatch() {
        if (_stream || !wanted) return
        const st = Pxlabs.companion.navWatch()
        if (!st) { watchError = qsTr("Could not start the nav status stream."); return }
        _stream = st
        _beatSent = ({})                         // nothing of an earlier stream may count (Codex review 3)
        _echoSentMs = 0; _echoId = 0; _lastPollId = 0; _ackId = 0
        _clockOffsets = []
        _watchStartMs = _clock()
        watchError = ""
        st.line.connect(function(text) { if (_nav._stream === st) _nav._onLine(text) })
        st.finished.connect(function(code, err) {
            if (_nav._stream !== st) return
            _nav._stream = null
            _nav.watchError = err && err.length ? err : qsTr("Nav status stream ended (exit %1).").arg(code)
            if (_nav.wanted) restart.restart()
        })
        _beat()                                  // ONE probe; more only after a valid status
    }
    function _stopWatch() {
        restart.stop()
        const st = _stream
        _stream = null
        if (st) st.stop()
        status = null
        statusMs = 0
    }
    Timer { id: restart; interval: _nav._restartMs; onTriggered: _nav._startWatch() }

    // Heartbeat: forwarded by the CLI to the rover-side loop. Runs on the GUI thread on
    // purpose: if G-Control's UI hangs, the heartbeat stops and the rover holds.
    Timer {
        interval: _nav.heartbeatMs; repeat: true; running: true
        onTriggered: {
            _nav._clock()
            if (!_nav._stream) return
            if (_nav._streamAlive) { _nav._beat(); return }
            if (!_nav._gotStatus && !_nav._probeExpired) return     // waiting for the probe's answer
            // Not answering: no heartbeat (the rover holds) and reconnect after _restartMs.
            _nav.watchError = qsTr("Nav status stream not answering: reconnecting.")
            _nav._stopWatch()
            if (_nav.wanted) restart.restart()
        }
    }

    function _onLine(text) {
        let o = null
        try { o = JSON.parse(text) } catch (e) { o = null }
        if (!o || typeof o !== "object") { _echoSentMs = 0; _echoId = 0; return }   // an echo is for the very next line only
        if (typeof o.hb === "string" && Object.keys(o).length === 1) {
            const t = _beatSent[o.hb]
            _echoSentMs = typeof t === "number" ? t : 0
            _echoId = typeof t === "number" ? parseInt(o.hb) : 0
            return
        }
        // rover-map nav-watch (native) carries the echo inside the status line: {"hb":"<id>", ...}.
        if (typeof o.hb === "string") {
            const t2 = _beatSent[o.hb]
            _echoSentMs = typeof t2 === "number" ? t2 : 0
            _echoId = typeof t2 === "number" ? parseInt(o.hb) : 0
        }
        // A status counts only right after (or with) the echo of a RECENT beat of this session.
        const polledMs = _echoSentMs, polledId = _echoId
        _echoSentMs = 0; _echoId = 0
        const age = _clock() - polledMs
        if (polledMs <= 0 || age < 0 || age >= aliveMs) return
        if (polledId < _lastPollId) return       // late answer, overtaken by a newer one
        // A status without an age, or with an old one, says nothing about now: it is neither acknowledged nor
        // does it renew the keep-alive (Codex full review).
        if (o.ok === true && (typeof o.age_s !== "number" || !(o.age_s >= 0) || o.age_s * 1000 + age >= aliveMs)) return
        if (o.ok === true && typeof o.state === "string") { _lastPollId = polledId; if (typeof o.hb === "string" && polledId > _ackId) _ackId = polledId }
        // The rover's snapshot was already age_s old when it answered; an unknown age counts as its limit, 3 s.
        const snapMs = (typeof o.age_s === "number" && o.age_s >= 0 ? Math.min(o.age_s, 60) : 3) * 1000
        _clockSample(o)
        if (o.ok === true && typeof o.state === "string") {
            _lastLineMs = polledMs               // only a valid, recent status renews the keep-alive
            // Clears only from a poll whose beat went out AFTER the Start was answered (beat order).
            // An unresolved Start (outcome unknown) is settled only by a LATER stop on the rover:
            // its stop counter moved past the one the Start carried, so the rover refuses it (R14E-1).
            // stop_seq is opaque (random start per manager run): compare for equality only.
            if (unresolvedStopSeq !== null && typeof o.stop_seq === "number" && o.stop_seq !== unresolvedStopSeq)
                unresolvedStopSeq = null
            if (o.state !== "running" && o.state !== "waiting" && !_startReq && unresolvedStopSeq === null &&
                    polledId > _motionClearAfterBeat && polledMs - snapMs > _motionClearAfterMs && age + snapMs < staleMs)
                possibleMotion = false
            if (o.state !== "running" && o.state !== "waiting" && age + snapMs < staleMs) stopFailed = false
            status = o
            statusMs = polledMs - (typeof o.age_s === "number" ? snapMs : 0)
            managerError = ""
            outcomeUnknown = false               // the rover answered: its state is known again
            statusUpdated()
        } else if (o.ok === false) {
            status = null
            statusMs = 0
            managerError = typeof o.error === "string" ? o.error : qsTr("nav status error")
            statusUpdated()
        }
    }

    // Last JSON object line of a CLI reply (stderr text may follow it).
    function _reply(out) {
        const lines = (out || "").split("\n")
        for (let i = lines.length - 1; i >= 0; --i) {
            const l = lines[i].trim()
            if (!l.startsWith("{")) continue
            try { const o = JSON.parse(l); if (o && typeof o === "object") return o } catch (e) { }
        }
        return null
    }
    function _unknownIn(out) { return (out || "").indexOf("OUTCOME UNKNOWN") >= 0 }
    // A command reply's status snapshot updates the picture but NOT freshness: only the
    // keep-alive stream proves the rover is answering now (Codex R14-2).
    function _applyReplyStatus(o) {
        if (o && o.status && typeof o.status.state === "string" && fresh) {
            status = o.status; statusUpdated()
        }
    }

    // ---- plan keys + preview ------------------------------------------------
    function gotoKey(map, goal) {
        if (!goal) return ""
        return "goto|" + map + "|" + (goal.place ? "p:" + goal.place : goal.x.toFixed(3) + "," + goal.y.toFixed(3))
    }
    function missionKey(map, mission) {
        if (!mission) return ""
        return "mission|" + map + "|" + mission.id + "|" + JSON.stringify(mission.steps)
    }
    function _goalBody(goal) {
        return goal.place ? { place: goal.place } : { goal: { x: goal.x, y: goal.y, yaw: null } }
    }
    function previewOk(key) { return preview !== null && preview.key === key && preview.ok === true }

    // Path to one goal from where the rover is now. Never drives.
    function previewGoto(map, goal) {
        if (!goal || !map) return
        _runPreview(gotoKey(map, goal), map, "goto", [_goalBody(goal)])
    }
    // Leg by leg: first leg from the rover, then from each place to the next. Never drives.
    function previewMission(map, mission, placeOf) {
        if (!mission || !map || !mission.steps.length) return
        const bodies = []
        for (let i = 0; i < mission.steps.length; ++i) {
            const b = { place: mission.steps[i].place }
            if (i > 0) {
                const p = placeOf(mission.steps[i - 1].place)
                if (!p) { _say(qsTr("✗ Step %1: its place no longer exists.").arg(i), true); return }
                b.start = { x: p.x, y: p.y, yaw: p.yaw === undefined ? null : p.yaw }
            }
            bodies.push(b)
        }
        _runPreview(missionKey(map, mission), map, "mission", bodies)
    }
    function clearPreview() { _previewGen++; preview = null; previewing = false }

    function _runPreview(key, map, kind, bodies) {
        const gen = ++_previewGen
        previewing = true
        preview = { key: key, map: map, kind: kind, legs: [], length_m: 0, ok: false, reason: "" }
        _say(qsTr("Planning path…"), false)
        const legs = []
        let total = 0
        const step = function(i) {
            if (gen !== _nav._previewGen) return
            if (i >= bodies.length) {
                _nav.preview = { key: key, map: map, kind: kind, legs: legs, length_m: total, ok: true, reason: "" }
                _nav.previewing = false
                _nav._say(qsTr("✓ Path planned: %1 m. Not sent yet.").arg(total.toFixed(1)), false)
                return
            }
            const req = Pxlabs.companion.navPlanPreview(map, JSON.stringify(bodies[i]))
            req.succeeded.connect(function() {
                if (gen !== _nav._previewGen) return
                const o = _nav._reply(req.output)
                if (!o || o.ok !== true) { _nav._previewFail(gen, key, map, kind, legs, qsTr("bad reply")); return }
                if (!Array.isArray(o.path) || o.path.length < 1) {
                    _nav._previewFail(gen, key, map, kind, legs,
                        (bodies.length > 1 ? qsTr("leg %1: ").arg(i + 1) : "") + _nav.reasonText(o.reason || "NO_VALID_PATH"))
                    return
                }
                legs.push(o.path)
                total += typeof o.length_m === "number" ? o.length_m : 0
                step(i + 1)
            })
            req.failed.connect(function(err) {
                if (gen !== _nav._previewGen) return
                const o = _nav._reply(req.output)
                _nav._previewFail(gen, key, map, kind, legs, o && o.error ? _nav.reasonText(o.error) : err)
            })
            // Killed by a Stop (silent completion): end the preview too (Codex R14-6).
            req.completeChanged.connect(function() {
                if (req.complete) Qt.callLater(function() {
                    if (gen === _nav._previewGen && _nav.previewing && legs.length === i)
                        _nav._previewFail(gen, key, map, kind, legs, qsTr("interrupted"))
                })
            })
        }
        step(0)
    }
    function _previewFail(gen, key, map, kind, legs, why) {
        if (gen !== _previewGen) return
        preview = { key: key, map: map, kind: kind, legs: legs, length_m: 0, ok: false, reason: why }
        previewing = false
        _say(qsTr("✗ No path: %1").arg(why), true)
    }

    // ---- Send (load) ----------------------------------------------------------
    // Re-target: while a Go here runs, a new goal may be sent and confirmed with Start.
    readonly property bool retargetOk: driving && job !== null && job.kind === "goto"
    function sendBlockers(key, kind) {
        const r = []
        if (!wanted) r.push(qsTr("No ground rover connected"))
        else if (!fresh) r.push(managerError.length ? qsTr("Rover nav: %1").arg(managerError) : qsTr("No nav status from the rover"))
        if (!previewOk(key)) r.push(previewing ? qsTr("Planning the path…") : qsTr("Preview the path first"))
        const retarget = kind === "goto" && retargetOk
        if (armed && !retarget)
            r.push(qsTr("Send while DISARMED (in Manual). Armed: only to re-target a running Go here."))
        else if (!armed && flightMode.length && flightMode !== "Manual")
            r.push(qsTr("Switch to Manual before Send (now: %1)").arg(flightMode))
        if (sending) r.push(qsTr("Sending…"))
        return r
    }
    function sendGoto(map, goal) {
        const key = gotoKey(map, goal)
        if (sendBlockers(key, "goto").length) return
        _load(Pxlabs.companion.navGotoLoad(map, JSON.stringify(_goalBody(goal))), key,
              goal.name && goal.name.length ? goal.name : qsTr("map point"))
    }
    function sendMission(map, mission) {
        const key = missionKey(map, mission)
        if (sendBlockers(key, "mission").length) return
        const body = { steps: mission.steps.map(function(s) { return { place: s.place, wait_s: s.wait_s } }) }
        _load(Pxlabs.companion.navMissionLoad(map, JSON.stringify(body)), key, mission.name)
    }
    function _load(req, key, label) {
        _sendReq = req
        outcomeUnknown = false
        _say(qsTr("Sending %1…").arg(label), false)
        req.succeeded.connect(function() {
            if (_nav._sendReq !== req) return
            _nav._sendReq = null
            const o = _nav._reply(req.output)
            if (o && o.ok === true && o.accepted === true) {
                _nav.sentKey = key
                _nav.sentPlanId = typeof o.plan_id === "string" ? o.plan_id
                                : o.status && o.status.plan && typeof o.status.plan.plan_id === "string" ? o.status.plan.plan_id : ""
                _nav._applyReplyStatus(o)
                _nav._say((_nav.bridge !== null ? qsTr("✓ Sent: %1. Next: confirm that Terra is on the floor.")
                                              : qsTr("✓ Sent: %1. Arm in Manual, switch to AutoNav, then slide Start.")).arg(label), false)
            } else {
                _nav._say(qsTr("✗ Rover rejected the plan: %1").arg(o ? _nav.reasonText(o.reason || o.error || "") : qsTr("bad reply")), true)
            }
        })
        req.failed.connect(function(err) {
            if (_nav._sendReq !== req) return
            _nav._sendReq = null
            const o = _nav._reply(req.output)
            _nav.outcomeUnknown = _nav._unknownIn(req.output)
            _nav._say(_nav.outcomeUnknown ? qsTr("⚠ Send: the rover did not answer. Check the status line before Start.")
                      : qsTr("✗ Send failed: %1").arg(o ? _nav.reasonText(o.reason || o.error || "") : err), true)
        })
    }

    // ---- Start / Stop / Cancel ------------------------------------------------
    // True only while the rover reports an accepted map match in the last seconds. RTAB-Map publishes a
    // pose BEFORE its first match too (metres wrong), so a pose alone never counts as a position.
    readonly property bool localised: fresh && status.localised === true
    // Why the rover is not drawn on `mapName`; "" = its position on that map is confirmed.
    function positionProblem(mapName) {
        if (!wanted) return qsTr("no ground rover connected")
        if (!fresh) return managerError.indexOf("not running") >= 0 ? qsTr("navigation not running on the rover")
                         : managerError.length ? managerError : qsTr("no navigation status from the rover")
        if (status.setup_problem) return reasonText(status.setup_problem)
        if (typeof status.localised !== "boolean") return qsTr("rover does not report it: update the companion")
        if (!localised) return status.loc_reason ? reasonText(status.loc_reason) : qsTr("not found on this map yet")
        if (status.map !== mapName) return qsTr("rover uses the map %1").arg(status.map || "?")
        if (status.pos_source !== "map" || !status.pose || typeof status.pose.x !== "number" || typeof status.pose.y !== "number" ||
            typeof status.pose.yaw !== "number") return qsTr("no position in the status")
        return ""
    }
    // Objection from the live position line (PXLABSMapLive.driveProblem); "" = none.
    property string livePositionProblem: ""
    property bool   positionChanging: false      // the live position is being started / stopped
    property string shownMapSha: ""              // version of the map the operator sees
    property var    recheckLive: null            // function: judge the age of the live data now
    property int    livePositionEpoch: -1        // rises when the rover's position was interrupted
    property string shownMap: ""                 // map the operator sees; "" = none
    function startBlockers() {
        const r = []
        if (!wanted) { r.push(qsTr("No ground rover connected")); return r }
        if (!fresh) { r.push(managerError.length ? qsTr("Rover nav: %1").arg(managerError) : qsTr("No nav status from the rover")); return r }
        if (unresolvedStopSeq !== null) { r.push(qsTr("Last Start outcome unknown: press STOP first (it settles the old Start)")); return r }
        if (planLoaded && startGuard() === null) r.push(qsTr("Rover nav manager has no start guard (plan_id + stop_seq): update the companion"))
        if (typeof status.localised !== "boolean") r.push(qsTr("Rover does not report if its position is known: update the companion"))
        else if (!localised) r.push(qsTr("Rover position not found on this map yet: drive a little in Manual")
                               + (status.loc_reason ? " (" + reasonText(status.loc_reason) + ")" : ""))
        if (positionChanging) r.push(qsTr("The live position is being started or stopped"))
        if (localised && livePositionProblem.length) r.push(livePositionProblem)
        else if (localised && (livePositionEpoch < 0 || !shownMapSha.length)) r.push(qsTr("Open the rover's map first: Start needs its position on that map"))
        if (shownMap.length && status.map !== shownMap) r.push(qsTr("Rover navigates on the map %1, not on the one shown").arg(status.map || "?"))
        if (status.setup_problem) r.push(qsTr("Rover not ready to drive: %1").arg(reasonText(status.setup_problem)))
        if (!planLoaded) r.push(qsTr("Nothing loaded: preview and Send a plan first"))
        const retarget = navState === "running" && plan !== null && plan.kind === "goto" && job !== null && job.kind === "goto" && newPlanOverJob
        // The arm / AutoNav hints come only after the bridge is ready: arming before it is refused or loses the position.
        const bridgeOpen = bridge !== null && planLoaded && !bridgeReady && bridge.reason !== "gps_active"
        if (bridgeOpen) r.push(bridgeText.length ? bridgeText : qsTr("The rover is not ready to arm yet"))
        if (planLoaded && !bridgeOpen && navState !== "waiting_start" && !retarget) {
            if (navState === "waiting_position") r.push(qsTr("Rover position not good enough yet"))
            else if (navState === "loaded" || navState === "stopped") {
                if (!armed) r.push(qsTr("Arm the rover (in Manual)"))
                if (!px4AutoNav) r.push(qsTr("Switch to AutoNav"))
            } else r.push(qsTr("Rover state: %1").arg(stateText(navState)))
        }
        if (plan && plan.start_refusal) r.push(qsTr("Rover would refuse: %1").arg(reasonText(plan.start_refusal)))
        if (sending) r.push(qsTr("Sending… (wait for the rover's answer)"))
        if (starting) r.push(qsTr("Starting…"))
        if (stopping) r.push(qsTr("Stopping…"))
        return r
    }
    // What Start would run, from the fresh status: {plan_id, stop_seq, name} or null when the rover
    // does not report both (old manager: Start is NOT offered, Codex R14B-1).
    function startGuard() {
        if (!fresh || typeof status.stop_seq !== "number" || !Number.isInteger(status.stop_seq)) return null
        const id = plan && typeof plan.plan_id === "string" && plan.plan_id.length ? plan.plan_id
                 : job && typeof job.plan_id === "string" && job.plan_id.length ? job.plan_id : ""
        if (!id.length) return null
        return { plan_id: id, stop_seq: status.stop_seq, name: roverPlanName, epoch: livePositionEpoch,
                 map: shownMap, sha: shownMapSha }
    }
    // expected: the guard captured when the operator BEGAN the slide. If the rover's plan or stop
    // counter changed since, nothing is sent (Codex R14B-4). The rover re-checks both.
    function start(expected) {
        _clock()
        if (recheckLive) recheckLive()
        if (startBlockers().length) return
        const g = startGuard()
        if (!g || !expected || expected.plan_id !== g.plan_id || expected.stop_seq !== g.stop_seq || expected.epoch !== g.epoch ||
                expected.map !== g.map || expected.sha !== g.sha) {
            _say(qsTr("✗ The plan, position or stop state changed during the slide: nothing sent. Check and slide again."), true)
            return
        }
        const req = Pxlabs.companion.navStart(JSON.stringify({ plan_id: g.plan_id, stop_seq: g.stop_seq, epoch: g.epoch, sha256: g.sha }))
        _startReq = req
        possibleMotion = true
        _motionClearAfterBeat = _beatId
        _motionClearAfterMs = _clock()
        outcomeUnknown = false
        _say(qsTr("Start sent…"), false)
        req.succeeded.connect(function() {
            if (_nav._startReq !== req) return
            _nav._startReq = null
            _nav._motionClearAfterBeat = _nav._beatId
            _nav._motionClearAfterMs = _nav._clock()
            const o = _nav._reply(req.output)
            _nav._applyReplyStatus(o)
            _nav._say(o && o.resumed === true ? qsTr("▶ Continuing from step %1.").arg((o.step || 0) + 1)
                      : o && o.retarget === true ? qsTr("▶ New goal: driving.") : qsTr("▶ Driving."), false)
        })
        req.failed.connect(function(err) {
            if (_nav._startReq !== req) return
            _nav._startReq = null
            _nav._motionClearAfterBeat = _nav._beatId
            _nav._motionClearAfterMs = _nav._clock()
            const o = _nav._reply(req.output)
            // Only the rover's own refusal is definite. A crash, kill, lost reply or anything else =
            // UNKNOWN (Codex R14D-1). A refusal never clears possibleMotion (an earlier trip may still
            // be driving, R14D-2): only a later "not driving" status does.
            const refused = o !== null && o.ok === false && (o.error === "refused" || o.error === "rejected") &&
                            !_nav._unknownIn(req.output)
            _nav.outcomeUnknown = !refused
            if (!refused) _nav.unresolvedStopSeq = g.stop_seq
            _nav._say(_nav.outcomeUnknown ? qsTr("⚠ Start: the rover did not answer. It MAY be driving: watch it, Stop if unsure.")
                      : qsTr("✗ Start refused: %1").arg(o ? _nav.reasonText(o.reason || o.error || "") : err), true)
        })
    }
    // Stop: rover stops, plan kept (Start = continue). Always allowed, idempotent.
    function stop()   { _halt(Pxlabs.companion.navStop(), true) }
    // Cancel: rover stops and the plan is dropped.
    function cancel() { _halt(Pxlabs.companion.navCancel(), false) }
    function _halt(req, keep) {
        _stopReq = req
        stopFailed = false
        if (_startReq) outcomeUnknown = true      // a start was in flight: watch the status line
        _say(keep ? qsTr("■ Stopping…") : qsTr("Cancelling…"), false)
        req.succeeded.connect(function() {
            if (_nav._stopReq !== req) return              // superseded by a newer Stop / Cancel (R14-7)
            _nav._stopReq = null
            const o = _nav._reply(req.output)
            _nav._applyReplyStatus(o)
            // Another vehicle is selected (no status stream): the rover's own confirmation settles it. Else the
            // STOP button would stay over the drone for ever (Codex recheck).
            if (!_nav.wanted && o && o.ok === true) { _nav.possibleMotion = false; _nav.unresolvedStopSeq = null; _nav.outcomeUnknown = false }
            if (keep) _nav._say(o && o.stopped === false ? qsTr("■ Nothing was running (%1).").arg(_nav.reasonText(o.reason || ""))
                                : qsTr("■ Stopped. Plan kept: slide Start to continue."), false)
            else { _nav.sentKey = ""; _nav._say(qsTr("Cancelled: plan dropped."), false) }
        })
        req.failed.connect(function(err) {
            if (_nav._stopReq !== req) return
            _nav._stopReq = null
            _nav.stopFailed = true
            _nav.outcomeUnknown = _nav._unknownIn(req.output)
            _nav._say((keep ? qsTr("✗ Stop NOT confirmed") : qsTr("✗ Cancel NOT confirmed")) +
                      qsTr(": RC to MANUAL with the sticks in the middle, or the RC kill switch. NOT Hold: it is refused without GPS. (%1)").arg(err), true)
        })
    }

    // ---- "Terra is on the floor" (position bridge, companion contract 2026-12-26) -------------------------
    // Indoors PX4 needs the wheel speed for its position. With the wheels in the air that speed makes the motors
    // swing, so the rover uses it only after the operator's word, given once for each loaded plan. null = old rover.
    readonly property var  bridge: fresh && status.bridge && typeof status.bridge.state === "string" ? status.bridge : null
    readonly property bool bridgeReady: bridge !== null && (bridge.state === "ready_to_arm" || bridge.state === "in_use")
    readonly property bool bridgeFault: bridge !== null && !bridgeReady &&
        ["px4_silent", "wheels_slip", "wheels_swing", "wheel_data_lost", "no_wheel_data", "bridge_not_running", "uncertainty_too_high"].indexOf(bridge.reason) >= 0
    // Plan the word is needed for; "" = no question now.
    readonly property string floorPlan: bridge !== null && bridge.needs_floor === true && !armed && !(status.px4 && status.px4.armed === true) &&
                                        typeof bridge.plan_id === "string" ? bridge.plan_id : ""
    property var _floorReq: null
    readonly property bool confirmingFloor: _floorReq !== null
    readonly property string bridgeText: {
        if (bridge === null) return ""
        const why = bridge.reason ? reasonText(bridge.reason) : ""
        switch (bridge.state) {
        case "ready_to_arm":  return qsTr("✓ Ready to arm: arm in Manual, then AutoNav, then slide Start")
        case "in_use":        return qsTr("✓ Wheel speed in use for the position")
        case "getting_ready": return qsTr("Getting ready: do not arm yet") + (why.length ? " (" + why + ")" : "")
        }
        if (bridge.needs_floor === true) return floorPlan.length ? qsTr("Before arming: is Terra on the floor?") : qsTr("Disarm first, then confirm that Terra is on the floor")
        return bridgeFault ? "⚠ " + why : planLoaded && why.length ? qsTr("Not ready to arm: %1").arg(why) : ""
    }
    // planId = the plan on the screen when the question was opened. Sent once; the screen follows only the rover's own state.
    function confirmFloor(planId) {
        _clock()
        if (_floorReq !== null || !planId || planId !== floorPlan) {
            if (_floorReq === null) _say(qsTr("✗ The plan or the rover's state changed: nothing sent. Look again."), true)
            return
        }
        const req = Pxlabs.companion.navFloor(JSON.stringify({ plan_id: planId, on_floor: true }))
        _floorReq = req
        _say(qsTr("Telling the rover that it is on the floor…"), false)
        const end = function() { if (_nav._floorReq !== req) return false; _nav._floorReq = null; return true }
        req.succeeded.connect(function() {
            if (!end()) return
            const o = _nav._reply(req.output)
            if (o && o.ok === true) _nav._say(qsTr("The rover has it. Wait for \"Ready to arm\"."), false)
            else _nav._say(qsTr("✗ Not confirmed: %1").arg(o ? _nav.reasonText(o.reason || o.error || "") : qsTr("bad reply")), true)
        })
        req.failed.connect(function(err) {
            if (!end()) return
            const o = _nav._reply(req.output)
            _nav._say(o ? qsTr("✗ Not confirmed: %1").arg(_nav.reasonText(o.reason || o.error || ""))
                        : qsTr("✗ No clear answer: NOT confirmed. Do not arm before \"Ready to arm\"."), true)
        })
        req.completeChanged.connect(function() { if (req.complete) Qt.callLater(function() { if (end()) _nav._say(qsTr("✗ Interrupted: NOT confirmed."), true) }) })
    }

    // ---- text -----------------------------------------------------------------
    function stateText(s) {
        switch (s) {
        case "idle":             return qsTr("idle (nothing loaded)")
        case "loaded":           return qsTr("plan loaded")
        case "waiting_start":    return qsTr("in AutoNav, holding: slide Start")
        case "waiting_position": return qsTr("waiting for a good position")
        case "running":          return qsTr("DRIVING")
        case "waiting":          return qsTr("waiting at a step")
        case "stopped":          return qsTr("stopped, plan kept")
        case "holding":          return qsTr("holding, plan kept")
        case "aborted":          return qsTr("aborted, plan dropped")
        case "done":             return qsTr("done")
        default:                 return qsTr("unknown")
        }
    }
    function reasonText(r) {
        const t = {
            // "on the floor" and the position bridge
            floor_not_confirmed: qsTr("confirm first that Terra is on the floor"), confirm_floor: qsTr("confirm that Terra is on the floor"),
            px4_unknown: qsTr("the flight controller does not answer: nobody can say if Terra is armed"),
            wheel_speed_not_used: qsTr("PX4 does not use the wheel speed: disarm and confirm the floor again"),
            disarm_first: qsTr("disarm first"), unknown_space_open: qsTr("the planner does not close the unmapped floor: driving is refused, tell Terra's software side"),
            position_not_valid: qsTr("the position on the map is not confirmed"), not_used: qsTr("not used for 10 minutes: confirm the floor again"),
            waiting_for_px4: qsTr("waiting for PX4"), waiting_for_bridge: qsTr("waiting for the wheel speed"), moving: qsTr("the rover must stand still"),
            no_wheel_data: qsTr("no wheel speed from the motors"), uncertainty_too_high: qsTr("PX4 is too unsure of its position: disarm and confirm the floor again"),
            bridge_not_running: qsTr("the wheel speed program is not running on the rover"),
            gps_active: qsTr("PX4 uses GPS: not needed"), gps_unknown: qsTr("the GPS state is not known"),
            wheels_slip: qsTr("the wheels slipped: Terra was stopped"), wheels_swing: qsTr("the wheels swung to and fro: is Terra lifted?"),
            wheel_data_lost: qsTr("the wheel speed was lost"), px4_silent: qsTr("PX4 did not answer: Terra was disarmed because of it"),
            guard_missing: qsTr("the rover did not get all Start checks: update G-Control"),
            no_link: qsTr("the link to the rover is not proven yet: wait 2 seconds, then slide again"),
            map_not_accepted: qsTr("this map is not accepted: Indoor → Mapping → Accept"),
            map_changed_since_accept: qsTr("the map changed: check it and accept it again"),
            zones_changed_since_accept: qsTr("the blocked areas changed: check them and accept the map again"),
            map_not_verified: qsTr("the rover cannot confirm that it uses the accepted map"),
            plan_id_used: qsTr("this plan was already used: Send again"),
            gcontrol_busy: qsTr("another command was running: nothing sent, slide again"),
            px4_left_autonav: qsTr("PX4 left AutoNav"), disarmed: qsTr("disarmed"),
            px4_status_stale: qsTr("PX4 status stale"), link_lost: qsTr("G-Control link lost"),
            position_bad: qsTr("position not good"), position_recovered: qsTr("position recovered"),
            position_lost: qsTr("position lost"), max_mission_time: qsTr("mission time limit"),
            operator_stop: qsTr("Stop pressed"), cancelled: qsTr("cancelled"), manager_error: qsTr("nav manager error"),
            resumed: qsTr("continued"), no_active_job: qsTr("no active job"), already_stopped: qsTr("already stopped"),
            position_changed: qsTr("the position changed: check the map and slide again"),
            map_changed: qsTr("the map changed on the rover: open it again, then slide again"),
            wrong_map: qsTr("wrong map on the rover"), map_not_exported: qsTr("map not exported on the rover"),
            places_map_mismatch: qsTr("places belong to another version of this map"),
            recording_running: qsTr("a mapping recording is running"), build_running: qsTr("a map build is running"),
            no_plan_loaded: qsTr("no plan loaded"), plan_expired: qsTr("plan expired (10 min without Start)"),
            px4_not_in_autonav: qsTr("PX4 not in AutoNav"), not_armed: qsTr("not armed"),
            not_localised: qsTr("rover not localised on this map"), no_eph: qsTr("no position accuracy"),
            eph_too_high: qsTr("position accuracy too poor"),
            stale_start: qsTr("a stop came after this Start"), plan_changed: qsTr("the plan changed"),
            // why the rover does not know its position (loc_reason)
            rtabmap_silent: qsTr("map matching not running"), confirming: qsTr("match found, confirming"),
            no_match: qsTr("no match yet, turn or move the rover a little"), match_too_old: qsTr("last map match too old"),
            position_jump: qsTr("position jumped"), rtabmap_restarted: qsTr("map matching restarted"),
            two_localisers: qsTr("two position sources running"), tf_mismatch: qsTr("position data does not agree"),
            pose_stale: qsTr("position data too old"),
            display_only: qsTr("position display only, driving is locked on the rover"),
            // position line (rover_nav_manager/position.py)
            starting: qsTr("finding position: wait, or drive a little in Manual"),
            nothing_selected: qsTr("no map or site chosen on the rover"),
            wrong_map_image: qsTr("map picture on the rover belongs to another map"),
            map_image_changed: qsTr("map on the rover was changed or is still loading"),
            not_synchronised: qsTr("position and lidar not from the same moment"),
            wrong_reference: qsTr("position belongs to another map or site"),
            no_report: qsTr("no position report on the rover"), report_stale: qsTr("position report too old"),
            report_out_of_order: qsTr("position reports out of order"), no_pose: qsTr("no position yet"),
            no_odometry: qsTr("no wheel odometry"), fix_too_old: qsTr("last confirmed position too old"),
            xy_error_too_high: qsTr("position not accurate enough"), yaw_error_too_high: qsTr("heading not accurate enough"),
            // setup faults on the rover: the operator cannot fix these from G-Control
            rtabmap_not_verified: qsTr("map matching setup not verified"),
            map_server_not_verified: qsTr("navigation map not verified"),
            autonav_not_verified: qsTr("AutoNav setup not verified"),
            motion_permit_not_enforced: qsTr("motion permit not active"),
            position_wait_not_enabled: qsTr("position wait not active"),
            // "Do not enter" areas (no-go zones), enforced on the rover
            nogo_missing: qsTr("no blocked areas set for this map"), nogo_invalid: qsTr("blocked areas are damaged"),
            nogo_wrong_map: qsTr("blocked areas belong to another map"), nogo_not_active: qsTr("blocked areas not active"),
            in_nogo_zone: qsTr("rover is in a blocked area: drive out in Manual"),
            goal_in_nogo_zone: qsTr("goal is in or too close to a blocked area"),
            goal_not_settled: qsTr("new goal not taken yet: slide Start again"), nav2_gone: qsTr("navigation stopped responding"),
            GOAL_OUTSIDE_MAP: qsTr("goal outside the map"), GOAL_OCCUPIED: qsTr("goal is on an obstacle"),
            START_OCCUPIED: qsTr("start is on an obstacle"), NO_VALID_PATH: qsTr("no free path"),
            TIMEOUT: qsTr("planner timed out")
        }
        if (typeof r !== "string" || !r.length) return ""
        if (r.indexOf("nav2_failed") === 0) return qsTr("Nav2 failed (%1)").arg(r.substring(12))
        return t[r] !== undefined ? t[r] : r
    }
    // One line for the panel: "DRIVING · step 2/3 · 1.4 m left"
    function statusLine() {
        if (!wanted) return qsTr("No ground rover")
        if (motionUnknown) return qsTr("⚠ NO STATUS — rover may still be moving. Watch it; STOP or RC if unsure.")
        if (unresolvedStopSeq !== null) return qsTr("⚠ Start outcome unknown: it may still arrive. Press STOP to settle it.")
        if (!fresh) return managerError.length ? qsTr("Rover nav: %1").arg(managerError)
                         : watchError.length ? watchError : qsTr("Waiting for nav status…")
        let s = stateText(navState)
        if (status.reason) s += " · " + reasonText(status.reason)
        if (job) {
            if (job.steps > 1) s += " · " + qsTr("step %1/%2").arg((job.step || 0) + 1).arg(job.steps)
            if (typeof job.distance_remaining === "number") s += " · " + qsTr("%1 m left").arg(job.distance_remaining.toFixed(1))
            if (typeof job.wait_left_s === "number" && navState === "waiting") s += " · " + qsTr("%1 s").arg(Math.round(job.wait_left_s))
        } else if (plan && plan.name) {
            s += " · " + plan.name
        }
        return s
    }
}
