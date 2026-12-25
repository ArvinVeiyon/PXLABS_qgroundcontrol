/****************************************************************************
 *
 * PXLABS G-Control: mapping drive recorder (shared state, no UI)
 *
 * One instance lives in MainWindow (mainWindow.mappingRecorder). It is used by
 * the Indoor view (Mapping section) and by the "● MAP REC" chip in the Fly
 * toolbar. Monitoring runs whatever view is visible.
 *
 * Sensor recording only: it never moves the rover, changes modes or writes
 * parameters. Contract v1: Terra ~/pxlabs_docs/codex/outbox/
 * 2026-12-23_rover_map_contract.md, via pxlabs_cli companion map-*.
 *
 * States (Codex RC7 Stage A, findings 1-4):
 *   unknown   : no recent, valid status. A recording MAY be running.
 *               Start is disabled; Stop is allowed.
 *   idle      : a valid status said "not recording". Start is allowed.
 *   recording : a valid status/start said "recording". Stop is allowed.
 * Ambiguous outcomes (lost reply, malformed JSON, failed Stop) -> unknown.
 * A recording stays "recording" only while status is fresh (_staleMs).
 * Polling: rover-map record-status --fast every 2 s, full (topic rates) every 15 s.
 *
 ****************************************************************************/

import QtQuick

import QGroundControl
import QGroundControl.PXLABS

Item {
    id: _rec
    visible: false

    // ---- public state -------------------------------------------------------
    property string recState:        "unknown"   // unknown | idle | recording
    property bool   maybeRecording: false       // a recording may exist (start sent or seen)
    property bool   died:           false       // recorder died on the rover (last valid reply)
    property bool   starting:       _startReq !== null
    property bool   stopping:       _stopReq !== null
    readonly property bool busy:    starting || stopping

    property string dir:            ""
    property real   sizeGb:         -1
    property real   minutes:        -1
    property real   freeGb:         -1
    property var    topics:         ({})          // measured rates (Hz); cleared when stale
    property var    expected:       ({})
    property var    dead:           []
    property double lastGoodMs:     0             // time of the last valid status/start reply
    property double topicsMs:       0             // time of the last measured topic rates

    property var    maps:           []
    property bool   mapsStale:      false
    property bool   mapsLoading:    _listReq !== null
    property double mapsTimeMs:     0

    // Fly View mini window (PXLABSMappingHud). Opens by itself when a recording
    // starts; the toolbar chip toggles it; its ✕ closes it.
    property bool   hudOpen:        false
    property bool   hudLidar:       true          // mini lidar picture in the Fly View window

    // ---- map build job (companion R3) ----
    property var    build:          null          // last valid build-status reply
    property bool   buildKnown:     false         // a valid build-status has been seen
    readonly property bool building: build !== null && build.building === true
    property bool   buildMaybe:     false         // a build may be running (start sent, not yet confirmed)
    property bool   buildBusy:      _buildReq !== null
    property bool   mapsAll:        false         // list every map, not only G-Control's

    // ---- saved map viewer (companion R4) ----
    property bool   flyIndoorLive:  false         // Fly View indoor map is shown (wants the live stream)
    property var    mapView:        null          // {name, url, width, height, resolution, origin, cells, sha256}
    property bool   mapLoading:     _getReq !== null
    property string mapLoadingName: ""

    property string feedback:       ""            // transient: result of the last command
    property bool   feedbackError:  false

    // "Idle" only counts while it is fresh (Codex R2-3): old idle evidence does not enable Start.
    readonly property bool idleFresh: recState === "idle" && (_now - lastGoodMs) < _staleMs
    // Start / View / Build need a fresh confirmed idle and no other mapping job (Codex R2-1).
    readonly property bool canMapOps: idleFresh && !busy && !jobRunning
    readonly property bool canStart:  canMapOps && !mapLoading && !building && !buildMaybe && !buildBusy
    readonly property bool canStop:   (recState === "recording" || recState === "unknown") && !stopping
    property bool   viewActive:     false         // Indoor view visible: keep idle status fresh
    readonly property bool showChip:  recState === "recording" || (recState === "unknown" && maybeRecording)
    readonly property bool healthBad: died || (recState === "recording" && dead.length > 0) ||
                                      (recState === "unknown" && maybeRecording)

    // Persistent instruction, derived from the validated state only.
    readonly property string instruction: {
        if (stopping)                   return qsTr("Stopping recorder…")
        if (starting)                   return qsTr("Starting recorder (10–15 s)…")
        if (recState === "unknown")        return maybeRecording
                                               ? qsTr("Status unknown. Recording may still be running. Stop is available.")
                                               : qsTr("Recorder status unknown (companion not reached yet).")
        if (recState === "recording")      return dead.length
                                               ? qsTr("⚠ Recording, but required topics are dead (see red rows).")
                                               : qsTr("● Recording. Drive slowly in Manual.")
        if (died)                       return qsTr("✗ Last recording DIED on the rover. Partial data may exist%1%2.")
                                               .arg(dir ? " in " + dir : "").arg(sizeGb >= 0 ? " (" + sizeGb.toFixed(1) + " GB)" : "")
        if (!idleFresh)                 return qsTr("Ready (status is getting old, checking…).")
        return qsTr("Ready. Rover stands still; you drive in Manual by RC after Start.")
    }

    readonly property real warnMinutes: 15
    readonly property real lowFreeGb:   5

    // ---- internals ----------------------------------------------------------
    property var    _pollReq:   null
    property var    _startReq:  null
    property var    _stopReq:   null
    property var    _listReq:   null
    property var    _buildReq:  null
    property var    _buildPollReq: null
    property var    _getReq:    null
    property bool   _listAgain: false
    property int _staleMs:      20000     // recording evidence expires after this (> one full status, ~8 s + SSH)
    property int _pollRecMs:    2000
    property int _pollUnkMs:    10000
    property int _discoveryMs:  8000
    property int _fullEveryMs:  15000     // full status (topic rates, ~7-8 s while recording)
    property int _topicsMaxAgeMs: 35000   // measured rates older than this are dropped
    property double _lastFullMs: 0
    property double _now:        Date.now()
    property int    _cmdGen:     0          // bumped by Start/Stop: older status replies are ignored (Codex R3-2)
    property int    _buildGen:   0          // bumped by Build start/stop (Codex R3-5)
    property double _getStartMs: 0
    property int    _getMaxMs:   300000     // whole export incl. downloads (Codex R4-2)
    property int    _unkBackoffMs: _pollUnkMs   // unknown retry interval: doubles on failures (max 60 s)
    property bool   _commsFeedback: false    // feedback came from a failed poll (cleared on recovery)

    // Shared sensor-health rule (Indoor rows and Fly View mini window, Codex R2-4).
    readonly property var topicNames: {
        const out = Object.keys(expected || {})
        for (const k in (topics || {})) if (out.indexOf(k) < 0) out.push(k)
        return out
    }
    function topicState(t) {
        if (dead.indexOf(t) >= 0) return "dead"
        const r = topics[t]
        if (typeof r !== "number") return "unmeasured"
        return r > 0.5 ? "ok" : "dead"
    }
    readonly property bool sensorsAllOk: topicNames.length > 0 && dead.length === 0 &&
                                         topicNames.every(function(t) { return _rec.topicState(t) === "ok" })

    // The CLI may print SSH noise around the JSON: take the last {...} line.
    function _json(text) {
        const lines = (text || "").split("\n")
        for (let i = lines.length - 1; i >= 0; --i) {
            const l = lines[i].trim()
            if (l.startsWith("{") && l.endsWith("}")) {
                try { return JSON.parse(l) } catch (e) { return null }
            }
        }
        return null
    }
    function _exitCode(errorText) {
        const m = /exit (\d+)/.exec(errorText || "")
        return m ? parseInt(m[1]) : -1
    }
    function _num(v)  { return (typeof v === "number") ? v : -1 }
    function _isStr(v) { return typeof v === "string" && v.length > 0 }

    // Each new message starts non-clearable; callers mark comms-type errors afterwards (Codex R8).
    function _say(text, isError) { feedback = text; feedbackError = isError === true; _commsFeedback = false }

    function _err(req, errorText) {
        const obj = _json(req.output)
        if (obj && _isStr(obj.error)) return "✗ " + obj.error + (obj.detail ? " (" + obj.detail + ")" : "")
        const code = _exitCode(errorText)
        if (code === 3) return qsTr("✗ ROZ-NAV2 not reachable from the companion.")
        if (code === 4) return qsTr("✗ Companion not reachable (SSH). Outcome unknown.")
        const t = (req.output || "").trim()
        return "✗ " + (t.length ? t.split("\n").pop() : errorText)
    }

    function _toUnknown() {
        recState = "unknown"
        topics = ({})
        dead = []
    }

    // Status reply: contract v1 always carries ok, recording and died.
    function _validStatus(o) {
        if (!o || o.ok !== true || typeof o.recording !== "boolean" || o.died !== false)
            return false
        if (o.recording && !_isStr(o.dir)) return false
        return true
    }

    function _applyStatus(o) {
        died = o.died === true
        // A recording seen for the first time (not one we already knew of) opens the mini window.
        if (o.recording && recState !== "recording" && !maybeRecording) hudOpen = true
        if (o.recording) {
            recState = "recording"
            maybeRecording = true
            dir = o.dir
        } else {
            recState = "idle"
            maybeRecording = false
            dir = o.dir || o.last_dir || dir
        }
        sizeGb  = _num(o.size_gb)
        minutes = _num(o.minutes)
        if (typeof o.free_gb === "number") freeGb = o.free_gb
        if (o.expected_hz && typeof o.expected_hz === "object") expected = o.expected_hz
        // --fast replies carry topics/dead = null (not measured): keep the last measured
        // rates while they are recent; drop them when old or when not recording.
        if (o.topics === null && o.dead === null) {
            if (!o.recording || Date.now() - topicsMs > _topicsMaxAgeMs) { topics = ({}); dead = [] }
        } else {
            topics = (o.topics && typeof o.topics === "object") ? o.topics : ({})
            dead   = Array.isArray(o.dead) ? o.dead : []
            topicsMs = Date.now()
        }
        lastGoodMs = Date.now()
        _now = lastGoodMs
        _unkBackoffMs = _pollUnkMs
        if (_commsFeedback) { feedback = ""; feedbackError = false; _commsFeedback = false }
    }

    // A confirmed recorder death is applied whatever the exit code was.
    function _applyDeathIfAny(o) {
        if (o && o.died === true) {
            died = true
            recState = "idle"
            maybeRecording = false
            // Never show the previous recording's path/size for this death (Codex R4-4).
            dir = (_isStr(o.dir) || _isStr(o.last_dir)) ? (o.dir || o.last_dir) : ""
            sizeGb = (typeof o.size_gb === "number") ? o.size_gb : -1
            minutes = -1
            // Replace any earlier success text (e.g. "Recording started") (Codex R5-2).
            _say(qsTr("✗ Recorder died on the rover."), true)
            topics = ({})
            dead = []
            lastGoodMs = Date.now()
            _now = lastGoodMs
            return true
        }
        return false
    }

    // ---- polling (single flight) ---------------------------------------------
    // interactive: operator asked (full status, Interactive priority).
    // fast: no rate measurement (companion R1, ~0.5 s).
    function refresh(interactive, fast) {
        if (_pollReq !== null || stopping || starting) return
        const useFast = fast === true
        if (!useFast) _lastFullMs = Date.now()
        const req = Pxlabs.companion.mapRecordStatus(!interactive, useFast)
        const gen = _cmdGen
        _pollReq = req
        req.succeeded.connect(function() {
            if (gen !== _rec._cmdGen) return      // issued before a Start/Stop: outdated
            const o = _rec._json(req.output)
            // Death first, on any exit path. Then only ok:true + died:false is a normal state.
            if (_rec._applyDeathIfAny(o)) return
            if (_rec._validStatus(o)) {
                _rec._applyStatus(o)
            } else {
                // Negative / contradictory / malformed: never treat as idle; keep Stop, retry.
                if (_rec.recState !== "unknown") _rec._toUnknown()
                _rec._failedPoll()
                _rec._say(qsTr("✗ Unexpected recorder status reply."), true)
                _rec._commsFeedback = true
            }
        })
        req.failed.connect(function(errorText) {
            if (gen !== _rec._cmdGen) return
            const o = _rec._json(req.output)
            if (_rec._applyDeathIfAny(o)) return
            _rec._failedPoll()
            if (interactive || _rec.maybeRecording || _rec.recState !== "idle") {
                _rec._say(_rec._err(req, errorText), true)
                _rec._commsFeedback = true
            }
        })
        // completeChanged also fires on a silent cancel (preempted background poll).
        req.completeChanged.connect(function() { if (req.complete && _rec._pollReq === req) _rec._pollReq = null })
    }

    function _failedPoll() {
        if (recState === "unknown") _unkBackoffMs = Math.min(60000, _unkBackoffMs * 2)
    }

    // ---- commands ----------------------------------------------------------
    // purpose: "map" = the rover makes the map by itself after Stop; "test" = test drive for testMap.
    signal nameTaken(string name)
    signal testNotStarted(string reason)   // the recording is saved, but the rover did not start its check
    property bool jobRunning: false          // the rover is making a map (PXLABSMapCreate)
    function start(label, purpose, testMap) {
        if (!canStart) return
        _say("", false)
        died = false
        _cmdGen++
        maybeRecording = true          // from here on, a recording may exist
        recState = "unknown"           // pending: Stop allowed, View/Build/Start blocked (Codex R2-1)
        hudOpen = true                 // operator drives in Fly View: show the mini window
        const req = Pxlabs.companion.mapRecordStart(label, purpose || "", testMap || "")
        _startReq = req
        req.succeeded.connect(function() {
            const o = _rec._json(req.output)
            if (_rec._applyDeathIfAny(o)) { _rec._say(qsTr("✗ Recorder died right after start."), true); return }
            if (o && o.ok === true && o.recording === true && _rec._isStr(o.dir)) {
                o.died = false
                _rec._applyStatus(o)
                _rec.sizeGb = 0
                _rec.minutes = 0
                _rec._say(qsTr("✓ Recording started → %1").arg(o.dir), false)
            } else {
                _rec._toUnknown()
                _rec._say(qsTr("⚠ Start reply unclear. Checking status…"), true)
            }
        })
        req.failed.connect(function(errorText) {
            const o = _rec._json(req.output)
            if (_rec._applyDeathIfAny(o)) return
            if (_rec._exitCode(errorText) === 2) {
                // Usage error: rejected before anything ran. Back to idle.
                _rec.maybeRecording = false
                _rec.recState = "idle"
            } else {
                _rec._toUnknown()
            }
            const refusals = { map_exists: qsTr("✗ This map name is already used. The next free name is filled in."),
                               no_wheel_data: qsTr("✗ Push the rover a little to wake the wheels, then start again."),
                               unknown_map: qsTr("✗ The rover does not know this map.") }
            const why = o && typeof o.reason === "string" ? o.reason : ""
            _rec._say(refusals[why] || _rec._err(req, errorText), true)
            if (why === "map_exists") _rec.nameTaken(label)
            // Outcome-unknown (not a refusal): cleared by the next valid status (harness S4c).
            const c = _rec._exitCode(errorText)
            if (c !== 1 && c !== 2) _rec._commsFeedback = true
        })
        req.completeChanged.connect(function() {
            if (!req.complete) return
            _rec._startReq = null
            // The bus marks a request complete BEFORE it emits succeeded/failed,
            // so decide after those handlers have run.
            Qt.callLater(function() {
                if (_rec.recState === "unknown") _rec.refresh(true, true)
            })
        })
    }

    function stop() {
        if (!canStop) return            // also deduplicates a pending Stop
        // Submitted at once even while Start is pending: the bus inserts Stop after any
        // queued Start and never kills a running Start, so it keeps its priority (Codex R4-1).
        _cmdGen++
        _say("", false)
        const req = Pxlabs.companion.mapRecordStop()
        _stopReq = req
        req.succeeded.connect(function() {
            const o = _rec._json(req.output)
            // Death first: never report "Saved" for a recorder that died (Codex R3-3).
            if (o && o.died === true) {
                _rec._applyDeathIfAny(o)
                _rec._say(qsTr("✗ Recorder had died. Partial data may exist%1.").arg(_rec.dir ? " in " + _rec.dir : ""), true)
                return
            }
            const valid = o && o.ok === true && o.recording === false && typeof o.was_recording === "boolean"
            if (!valid) {
                _rec._toUnknown()
                _rec._say(qsTr("⚠ Stop reply unclear. Checking status…"), true)
                return
            }
            _rec.recState = "idle"
            _rec.maybeRecording = false
            _rec.topics = ({})
            _rec.dead = []
            // A confirmed Stop is fresh idle evidence (bench 2026-12-23: Stop pre-empted the
            // running status poll, so "idle" looked 20 s old and dropped to unknown).
            _rec.lastGoodMs = Date.now()
            _rec._now = _rec.lastGoodMs
            if (o.was_recording === false) {
                _rec.died = o.died === true
                if (_rec._isStr(o.last_dir)) _rec.dir = o.last_dir
                _rec._say(_rec.died ? qsTr("✗ Recorder had already died. Partial data in %1").arg(_rec.dir || "?")
                                    : qsTr("Nothing was recording. Last: %1").arg(o.last_dir || qsTr("none")),
                          _rec.died)
            } else if (_rec._isStr(o.dir) && typeof o.size_gb === "number" && typeof o.duration_s === "number") {
                _rec.died = false
                _rec.dir = o.dir
                _rec.sizeGb = o.size_gb
                _rec._say(qsTr("✓ Saved %1 GB, %2 min → %3")
                          .arg(o.size_gb.toFixed(1)).arg((o.duration_s / 60).toFixed(1)).arg(o.dir), false)
                if (o.map_test && o.map_test.ok === false && typeof o.map_test.reason === "string" && o.map_test.stage === undefined) _rec.testNotStarted(o.map_test.reason)
            } else {
                _rec._say(qsTr("⚠ Recorder stopped, but the save details are missing. Check Saved maps."), true)
            }
        })
        req.failed.connect(function(errorText) {
            const o = _rec._json(req.output)
            if (_rec._applyDeathIfAny(o)) { _rec._say(_rec._err(req, errorText), true); return }
            _rec._toUnknown()
            _rec._say(_rec._err(req, errorText), true)
            const c = _rec._exitCode(errorText)
            if (c !== 1 && c !== 2) _rec._commsFeedback = true
        })
        req.completeChanged.connect(function() {
            if (!req.complete) return
            _rec._stopReq = null
            // The bus marks a request complete BEFORE it emits succeeded/failed,
            // so decide on the re-check after those handlers have run.
            Qt.callLater(function() { if (_rec.recState === "unknown") _rec.refresh(true, true) })
        })
    }

    function listMaps(all) {
        // Record the choice first: a click during a running List must not be lost
        // (bench 2026-12-23: "Show all" ticked but never fetched). Re-list when it ends.
        if (all !== undefined) mapsAll = all === true
        if (_listReq !== null) { _listAgain = true; return }
        const req = Pxlabs.companion.mapList(mapsAll)
        _listReq = req
        req.succeeded.connect(function() {
            const o = _rec._json(req.output)
            const ok = o && o.ok === true && Array.isArray(o.maps) &&
                       o.maps.every(function(m) { return m && _rec._isStr(m.name) })
            if (ok) {
                _rec.maps = o.maps
                _rec.mapsStale = false
                _rec.mapsTimeMs = Date.now()
            } else {
                _rec.mapsStale = true
                _rec._say(qsTr("✗ Unexpected map list reply. Showing the previous list."), true)
            }
        })
        req.failed.connect(function(errorText) {
            _rec.mapsStale = true
            _rec._say(_rec._err(req, errorText), true)
        })
        req.completeChanged.connect(function() {
            if (!req.complete || _rec._listReq !== req) return
            _rec._listReq = null
            if (_rec._listAgain) { _rec._listAgain = false; Qt.callLater(function() { _rec.listMaps() }) }
        })
    }

    // ---- map build (R3) ------------------------------------------------------
    function _validBuild(o) {
        return o && typeof o.building === "boolean" && ("stage" in o)
    }
    function refreshBuild(interactive) {
        if (_buildPollReq !== null) return
        const req = Pxlabs.companion.mapBuildStatus(!interactive)
        const gen = _buildGen
        _buildPollReq = req
        req.succeeded.connect(function() {
            if (gen !== _rec._buildGen) return    // issued before a Build start/stop: outdated (R3-5)
            const o = _rec._json(req.output)
            // Only a coherent ok:true reply settles build uncertainty (Codex R4-3).
            if (_rec._validBuild(o) && (o.ok === true || o.died === true)) {
                const wasBuilding = _rec.building || _rec.buildMaybe
                _rec.build = o
                _rec.buildKnown = true
                _rec.buildMaybe = false
                if (wasBuilding && !o.building) _rec.listMaps()   // finished: refresh the list
            } else if (interactive) {
                _rec._say(qsTr("✗ Unexpected build status reply."), true)
            }
        })
        req.failed.connect(function(errorText) {
            if (gen !== _rec._buildGen) return
            const o = _rec._json(req.output)
            // A failed poll settles uncertainty only on explicit terminal evidence (death).
            if (_rec._validBuild(o) && o.died === true) { _rec.build = o; _rec.buildKnown = true; _rec.buildMaybe = false }
            else if (interactive || _rec.buildMaybe) _rec._say(_rec._err(req, errorText), true)
        })
        req.completeChanged.connect(function() { if (req.complete && _rec._buildPollReq === req) _rec._buildPollReq = null })
    }
    function startBuild(bag, mapName) {
        if (_buildReq !== null || building || buildMaybe || !canMapOps || mapLoading) return
        _say("", false)
        buildMaybe = true              // until a valid build-status says otherwise (Codex R2-5)
        _buildGen++
        const req = Pxlabs.companion.mapBuildStart(bag, mapName)
        _buildReq = req
        req.succeeded.connect(function() {
            const o = _rec._json(req.output)
            if (o && o.ok === true && o.building === true) {
                _rec.build = { building: true, died: false, stage: "starting", progress: 0,
                               eta_s: o.eta_s, map_name: o.map_name || mapName, bag: o.bag || bag }
                _rec.buildKnown = true
                _rec._say(qsTr("✓ Map build started: %1 (about %2 min)").arg(mapName)
                          .arg(typeof o.eta_s === "number" ? Math.ceil(o.eta_s / 60) : "?"), false)
            } else {
                _rec._say(qsTr("⚠ Build reply unclear. Checking build status…"), true)
            }
        })
        req.failed.connect(function(errorText) {
            // Exit 1/2 = refused before anything ran; anything else = outcome unknown.
            const code = _rec._exitCode(errorText)
            if (code === 1 || code === 2) _rec.buildMaybe = false
            _rec._say(_rec._err(req, errorText), true)
        })
        req.completeChanged.connect(function() {
            if (!req.complete) return
            _rec._buildReq = null
            Qt.callLater(function() { _rec.refreshBuild(true) })
        })
    }
    function stopBuild() {
        if (_buildReq !== null || !(building || buildMaybe)) return
        _buildGen++
        const req = Pxlabs.companion.mapBuildStop()
        _buildReq = req
        req.succeeded.connect(function() {
            const o = _rec._json(req.output)
            if (!o || o.ok !== true || typeof o.was_building !== "boolean") {
                _rec._say(qsTr("⚠ Stop-build reply unclear. Checking build status…"), true)
                return
            }
            _rec._say(o.was_building === true
                      ? (o.partial_map === true ? qsTr("Stopping build: a partial map will be saved.")
                                                : qsTr("Stopping build: no usable map (stopped before playback)."))
                      : qsTr("No build was running."), false)
        })
        req.failed.connect(function(errorText) { _rec._say(_rec._err(req, errorText), true) })
        req.completeChanged.connect(function() {
            if (!req.complete) return
            _rec._buildReq = null
            Qt.callLater(function() { _rec.refreshBuild(true) })
        })
    }

    // ---- saved map viewer (R4) --------------------------------------------------
    // stillWanted: optional check when the map arrives (automatic opening: the operator may have chosen another).
    function viewMap(name, stillWanted) {
        if (_getReq !== null || !canMapOps || building || buildMaybe) return
        mapLoadingName = name
        _say(qsTr("Fetching map %1 (a first export can take up to 3 min)…").arg(name), false)
        // Own process, not the command queue: never delays Start/Stop (Codex R3-4).
        const st = Pxlabs.companion.mapGet(name)
        _getReq = st
        _getStartMs = Date.now()
        let out = ""
        st.line.connect(function(text) { out += text + "\n" })
        st.finished.connect(function(code, errorText) {
            if (_rec._getReq !== st) return
            _rec._getReq = null
            _rec.mapLoadingName = ""
            const o = _rec._json(out)
            if (code !== 0) {
                const fake = { output: out }
                _rec._say(_rec._err(fake, errorText || ("Command failed (exit " + code + ")")), true)
                return
            }
            const ok = o && o.ok === true && _rec._isStr(o.local_png) && typeof o.width === "number" &&
                       typeof o.height === "number" && typeof o.resolution === "number" && o.resolution > 0 &&
                       Array.isArray(o.origin) && o.origin.length >= 2 && o.origin.every(function(v) { return typeof v === "number" && isFinite(v) })
            if (!ok) { _rec._say(qsTr("✗ Unexpected map reply."), true); return }
            if (stillWanted && !stillWanted()) { _rec._say("", false); return }
            _rec.mapView = { name: name, url: "file:///" + o.local_png.replace(/\\/g, "/"),
                             width: o.width, height: o.height, resolution: o.resolution,
                             origin: o.origin, cells: o.cells || null, sha256: o.sha256 }
            _rec._say(qsTr("✓ Map %1 loaded (%2 × %3 m).").arg(name)
                      .arg((o.width * o.resolution).toFixed(1)).arg((o.height * o.resolution).toFixed(1)), false)
        })
    }

    // ---- timers ------------------------------------------------------------
    // Polls while recording, or while a recording may exist. Independent of any view.
    Timer {
        interval: _rec.recState === "recording" ? _rec._pollRecMs
                : _rec.recState === "unknown"   ? (_rec.maybeRecording ? _rec._pollUnkMs : _rec._unkBackoffMs)
                : _rec._pollUnkMs
        repeat:   true
        // recording: every 2 s · unknown: always (backoff when nothing is known) ·
        // idle: only while the Indoor view is open, to keep "idle" fresh (Codex R2-3).
        running:  _rec.recState === "recording" || _rec.recState === "unknown" ||
                  (_rec.recState === "idle" && _rec.viewActive)
        // --fast every tick; a full status (topic rates) every _fullEveryMs while recording.
        onTriggered: _rec.refresh(false, !(_rec.recState === "recording" && Date.now() - _rec._lastFullMs >= _rec._fullEveryMs))
    }

    // Freshness: old evidence of a recording expires to "unknown".
    Timer {
        interval: 1000
        repeat:   true
        running:  true
        onTriggered: {
            _rec._now = Date.now()
            // Old evidence (recording OR idle) expires to unknown: Stop available, no REC chip
            // unless a recording may exist (Codex R3-4).
            // Recording evidence expires even while Stop is pending (Codex R5-1); the chips show
            // "STOPPING…" until the request settles. maybeRecording, the pending Stop and its dedup are kept.
            if (_rec._now - _rec.lastGoodMs > _rec._staleMs &&
                (_rec.recState === "recording" || (_rec.recState === "idle" && !_rec.busy))) _rec._toUnknown()
            // export watchdog: a stuck transfer must not lock Start/View/Build (Codex R4-2)
            if (_rec._getReq !== null && _rec._now - _rec._getStartMs > _rec._getMaxMs) {
                const st = _rec._getReq
                _rec._getReq = null
                _rec.mapLoadingName = ""
                st.stop()
                _rec._say(qsTr("✗ Map fetch took too long (over %1 s) and was stopped.").arg(Math.round(_rec._getMaxMs / 1000)), true)
            }
            // measured rates expire on time, not only on fast replies (Codex R2-4)
            if (_rec.topicsMs > 0 && _rec._now - _rec.topicsMs > _rec._topicsMaxAgeMs &&
                Object.keys(_rec.topics).length > 0) { _rec.topics = ({}); _rec.dead = [] }
        }
    }

    // Build progress while a build runs.
    Timer {
        interval: 3000
        repeat:   true
        running:  _rec.building || _rec.buildMaybe
        onTriggered: _rec.refreshBuild(false)
    }

    // One background discovery shortly after start: finds a recording left
    // running by an earlier session or a lost Start reply.
    Timer {
        interval: _rec._discoveryMs
        running:  _rec._discoveryMs > 0
        onTriggered: _rec.refresh(false, true)
    }
}
