/****************************************************************************
 *
 * PXLABS G-Control: switches the rover's live position on a saved map on / off.
 *
 * rover-map loc-start <map> / loc-stop / loc-status (companion, final fields 2026-12-25:
 * ok, running, map, started_utc, state, reason, already / was_running). It shows the
 * position only; it never drives. The service belongs to the ROVER: closing G-Control
 * leaves it running, so the state is always asked, never assumed.
 * A lost reply is never read as "off": the rover is asked again (Codex 2026-12-25).
 *
 ****************************************************************************/

import QtQuick

import QGroundControl
import QGroundControl.PXLABS

Item {
    id: _loc
    visible: false

    property var    live:    null            // PXLABSMapLive: its position line proves "running" at once
    property var    nav:     null            // PXLABSNav: reason texts, motion lock
    property bool   wanted:  false           // a map view is open on a ground rover
    property string mapSha:  ""              // its version
    property string mapName: ""              // saved map the operator has open; "" = none

    // unknown | off | starting | running | stopping
    property string state_:  "unknown"
    property string runningMap: ""           // map the rover uses while running; "" = not reported
    property string note:    ""              // last result for the operator
    property bool   noteBad: false
    property bool   noAnswer: false          // the last question was not answered

    readonly property bool busy: _req !== null
    readonly property bool changing: _req !== null && !_reqIsStatus     // a start / stop is under way: no AutoNav Start
    readonly property bool _moving: nav !== null && (nav.driving === true || nav.possibleMotion === true || nav.starting === true)
    readonly property bool otherMap: state_ === "running" && runningMap.length > 0 && runningMap !== mapName
    readonly property var  _ph: live !== null && live.locFresh === true ? live.loc : null
    readonly property var  choices: _ph !== null && _ph.phase === "choose_map" && !busy && !_moving ? _ph.fits : []
    signal openMap(string name)              // show the map the rover really uses
    // ---- where the rover stands: the rover's guess, or the operator's word ----------------------
    // The guess is the last place the rover knew (after a power-off somebody may have carried it), so it is
    // only shown until the operator confirms it; the rover's lidar must agree as well (companion 2026-12-25).
    readonly property bool _unplaced: _ph !== null && ["searching", "no_map_match", "choose_map"].indexOf(_ph.phase) >= 0
    readonly property var  guess: _ph !== null && _ph.guess && (_unplaced || _ph.phase === "waiting_sensors")
                                  && _ph.guess.map === mapName ? _ph.guess : null
    readonly property bool canPlace: wanted && _unplaced && !busy && !_moving && mapName.length > 0
    property bool placing: false
    property var  placed:  null              // {x, y, yaw | null} set by the operator, map metres
    property bool _dragMove: false
    // Without a live scan nobody can see whether the place is right.
    readonly property bool _scanSeen: live !== null && live.fresh === true
    readonly property bool canSendPlace: canPlace && _scanSeen && placing && placed !== null && placed.yaw !== null
    readonly property bool _placeOver: !wanted || (_ph !== null && !_unplaced && _ph.phase !== "waiting_sensors")
    on_PlaceOverChanged: if (_placeOver) {
        cancelPlacing()
        if (_hereBad) { _hereBad = false; _say("", false) }      // found after all: the old refusal is history
    }
    onMapNameChanged: cancelPlacing()
    onMapShaChanged:  cancelPlacing()
    // seen: the guess drawn when the operator pressed the button. Another one arrived since: ask again.
    function confirmGuess(seen) {
        if (live !== null && live.recheck) live.recheck()
        if (guess === null || !canPlace || !_scanSeen) return
        if (!seen || seen.x !== guess.x || seen.y !== guess.y || seen.yaw !== guess.yaw || seen.map !== guess.map) {
            _say(qsTr("The rover's guess changed: look again, then confirm."), true)
            _hereBad = true
            return
        }
        _send("here", mapName, guess)
    }
    function startPlacing()  { if (canPlace) { placed = null; placing = true } }
    function cancelPlacing() { placing = false; placed = null }
    // First press = the place, dragging = the direction. Later: drag on the rover moves it, beside it turns it.
    function placePress(x, y, nearM) {
        if (!placing) return
        _dragMove = placed !== null && placed.yaw !== null && Math.hypot(x - placed.x, y - placed.y) <= nearM
        if (placed === null || placed.yaw === null) placed = { x: x, y: y, yaw: null }
        else if (!_dragMove) placeDrag(x, y, nearM)
    }
    function placeDrag(x, y, minM) {
        if (!placing || placed === null) return
        if (_dragMove) placed = { x: x, y: y, yaw: placed.yaw }
        else if (Math.hypot(x - placed.x, y - placed.y) >= minM)
            placed = { x: placed.x, y: placed.y, yaw: Math.atan2(y - placed.y, x - placed.x) }
    }
    function sendPlace() { if (live !== null && live.recheck) live.recheck(); if (!canSendPlace) return; const p = placed; cancelPlacing(); _send("here", mapName, p) }

    readonly property bool canPress: !busy && (otherMap || !_moving) &&
            (state_ === "running" || (state_ === "unknown" && noAnswer) || (state_ === "off" && mapName.length > 0))
    readonly property string buttonText: state_ === "starting" ? qsTr("Position: starting…")
            : state_ === "stopping" ? qsTr("Position: stopping…")
            : state_ === "running"  ? (otherMap ? qsTr("Show rover's map") : qsTr("Stop position"))
            : state_ === "off"      ? qsTr("Show position")
            : noAnswer              ? qsTr("Position: ask again") : qsTr("Position: checking…")

    function press() {
        if (!canPress) return
        if (state_ === "off") _send("start")
        else if (otherMap) openMap(runningMap)
        else if (state_ === "running") _send("stop")
        else check()
    }

    // The rover finds its place on another map than the open one: change the rover to the open map.
    // Also while it still searches on another map (after every power-on): only then nothing said how to change it.
    readonly property bool searchesOther: state_ === "running" && _unplaced && _ph.trying.length > 0 && _ph.trying !== mapName
    readonly property bool offerUseMap: wanted && mapName.length > 0 && (otherMap || searchesOther)
    readonly property string roverMap: runningMap.length ? runningMap : searchesOther ? _ph.trying : ""
    readonly property bool canUseMap: offerUseMap && !busy && !_moving && mapName.length > 0
    function useMap() { if (canUseMap) _send("start") }
    readonly property string useMapQuestion: qsTr("The rover now uses the map %1.\n\nChange it to %2? The rover stands still and looks for its place on that map; this can take a minute.").arg(roverMap).arg(mapName)

    // Two maps fit: the operator picks one of those the rover named.
    function choose(name) { if (choices.indexOf(name) >= 0) _send("start", name) }

    // The live stream carries the service state: used at once, without asking (companion 2026-12-25).
    function _fromLive() {
        if (_ph === null || busy || !wanted) return
        const off = _ph.phase === "not_running" || _ph.phase === "no_map_saved"
        retry.stop()
        _tries = 0
        noAnswer = false
        runningMap = off ? "" : _ph.map
        state_ = off ? "off" : "running"
    }
    // A place given by the operator is tried for a short time; without a match the rover searches by itself again,
    // maybe on another map. Say so: the operator must know that the place was not taken.
    property string _placeTried: ""          // map on which the rover is trying the operator's place now
    function _watchPlace() {
        if (_ph === null) return
        if (_unplaced && _ph.startFrom === "operator") { if (_ph.trying.length) _placeTried = _ph.trying }
        else if (_placeTried.length && !busy && _unplaced) {
            _say(qsTr("The rover did not recognise that place on %1 and searches by itself again. Set the place once more: the lidar points must lie on the walls.").arg(_placeTried), true)
            _hereBad = true
            _placeTried = ""
        } else if (["valid", "estimated"].indexOf(_ph.phase) >= 0) _placeTried = ""
    }
    on_PhChanged: { _openTries = 0; _fromLive(); _watchPlace() }
    // No map open and the rover has confirmed one: open it. Repeated, because the recorder may not be
    // ready to fetch right after power-on; limited, so a failing fetch does not go on for ever.
    // Also for the rover's guess: the operator must see it to confirm it.
    readonly property string _mapToOpen: _ph === null ? "" : _ph.phase === "valid" ? _ph.map
                                         : _unplaced && _ph.guess ? _ph.guess.map : ""
    property int _openTries: 0
    property int openRetryMs: 4000
    Timer {
        interval: _loc.openRetryMs; repeat: true; triggeredOnStart: true
        running: _loc.wanted && _loc._mapToOpen.length > 0 && !_loc.mapName.length && _loc._openTries < 30
        onTriggered: { _loc._openTries++; _loc.openMap(_loc._mapToOpen) }
    }
    function _phaseText() {
        const names = { camera: qsTr("camera"), lidar: qsTr("lidar"), wheels: qsTr("wheel data"), clock: qsTr("the clock") }
        switch (_ph.phase) {
        case "waiting_sensors":
            // The ESCs stay off after power-on until someone moves the rover (Vinoth 2026-12-25).
            if (_ph.waitingFor.indexOf("wheels") >= 0) {
                const rest = _ph.waitingFor.filter(function(w) { return w !== "wheels" }).map(function(w) { return names[w] || w })
                return qsTr("Push the rover a little to wake the wheels") + (rest.length ? qsTr(" · also waiting for %1").arg(rest.join(", ")) : "")
            }
            return qsTr("Waiting for %1").arg(_ph.waitingFor.map(function(w) { return names[w] || w }).join(", ") || qsTr("the sensors"))
        case "searching":       return _ph.trying.length ? qsTr("Finding position on %1").arg(_ph.trying) : qsTr("Finding position")
        case "no_map_saved":    return qsTr("No accepted map on the rover")
        case "no_map_match":    return qsTr("No match from here: turn or move the rover a little")
        case "choose_map":      return qsTr("More than one map fits: choose %1").arg(_ph.fits.join(qsTr(" or ")))
        case "lost":            if (_ph.reason === "not_synchronised") return qsTr("Connecting…")
                                return qsTr("Local position lost") + (_ph.reason.length ? " (" + _reason(_ph.reason) + ")" : "")
        case "not_running":
            if (_ph.reason === "recording") return qsTr("Live position paused while recording a map")
            if (_ph.reason === "building")  return qsTr("Live position paused while a map is built")
            if (_ph.reason.indexOf("gave_up") === 0)
                return qsTr("Live position failed on the rover: press Show position") + " (" + _ph.reason.replace(/^gave_up:?\s*/, "") + ")"
            return qsTr("Live position is off") + (_ph.reason.length && _ph.reason !== "operator_stop" ? " (" + _reason(_ph.reason) + ")" : "")
        }
        return qsTr("Position not confirmed (%1)").arg(_ph.phase)       // a state this version does not know
    }

    property bool   _hereBad: false          // the last place was refused: keep saying why
    property var    _req:     null
    property double _reqMs:   0
    property bool   _reqIsStatus: false
    property int    _tries:   0
    property int    retryMs:  3000           // first repeat after a lost reply, doubled each time
    property int    maxTries: 4
    property int    statusTimeoutMs: 40000

    function _say(text, bad) { note = text; noteBad = bad === true }
    function _reason(r) {
        const own = { already_running: qsTr("position is already running on another map"),
                      rtabmap_running: qsTr("another map matching program is running on the rover"),
                      nav_manager_running: qsTr("the rover's navigation is already running"),
                      old_job_does_not_stop: qsTr("the old position program does not stop"),
                      map_export_outdated: qsTr("this map changed on the rover: open it again"),
                      map_image_mismatch: qsTr("map picture does not match: open the map again"),
                      map_not_exported: qsTr("open the map first (Indoor → Maps → View)"),
                      map_crop_unknown: qsTr("this map cannot be used for finding the position"),
                      disk_full: qsTr("the rover's disk is full"), busy: qsTr("the rover is busy: try again"),
                      starting: qsTr("starting"), map_tool_running: qsTr("a map tool is running"),
                      navigation_running: qsTr("the rover's navigation is running"),
                      odometry_reset: qsTr("wheel data restarted"), checking_map: qsTr("comparing the saved maps") }
        return !r ? "" : own[r] !== undefined ? own[r] : nav ? nav.reasonText(r) : r
    }
    function _reply(out) {
        const l = (out || "").split("\n")
        for (let i = l.length - 1; i >= 0; --i) {
            if (!l[i].trim().startsWith("{")) continue
            try { const o = JSON.parse(l[i]); if (o && typeof o === "object") return o } catch (e) { }
        }
        return null
    }

    function check() {
        if (_req !== null || !wanted) return
        retry.stop()
        const r = Pxlabs.companion.locStatus()
        _track(r, true)
        r.succeeded.connect(function() { if (_done(r)) { _status(_reply(r.output), ""); _fromLive() } })
        r.failed.connect(function(err) { if (_done(r)) { _status(_reply(r.output), err); _fromLive() } })
    }
    function _track(r, isStatus) { _req = r; _reqMs = Date.now(); _reqIsStatus = isStatus }
    function _done(r) { if (_req !== r) return false; _req = null; return true }

    function _status(o, err) {
        // Only a reply that says running true / false counts. Anything else: unknown.
        if (!o || typeof o.running !== "boolean") { _lost(o && o.error ? String(o.error) : ""); return }
        _tries = 0
        noAnswer = false
        runningMap = o.running && typeof o.map === "string" ? o.map : ""
        state_ = o.running ? "running" : "off"
        if (!o.running && o.map && typeof o.reason === "string" && o.reason.indexOf("died") === 0)
            _say(qsTr("Live position is off: it stopped on the rover (restart or fault)."), false)
        else if (!o.running) { if (!noteBad) _say(qsTr("Live position is off."), false) }
        else if (!_hereBad) _say("", false)
    }
    function _lost(why) {
        state_ = "unknown"
        runningMap = ""
        noAnswer = true
        _say(qsTr("No answer from the rover: the position may still be running.") + (why.length ? " (" + why + ")" : ""), true)
        if (wanted && _tries < maxTries) { retry.interval = retryMs * Math.pow(2, _tries); _tries++; retry.restart() }
    }

    function _send(what, name, pose) {
        const map = name || mapName
        _hereBad = false
        _placeTried = ""
        state_ = what === "stop" ? "stopping" : "starting"
        noAnswer = false
        _tries = 0
        _say(what === "here" ? qsTr("Telling the rover where it stands. The lidar must agree.")
             : what === "start" ? qsTr("Starting the live position on %1.").arg(map) : qsTr("Stopping the live position…"), false)
        const r = what === "here" ? Pxlabs.companion.locHere(map, pose.x, pose.y, pose.yaw)
                : what === "start" ? Pxlabs.companion.locStart(map) : Pxlabs.companion.locStop()
        _track(r, false)
        const done = function(err) {
            if (!_done(r)) return
            const o = _reply(r.output)
            // A clear answer is shown; the real state is always asked afterwards.
            if (what === "here" && /usage|unknown command|invalid choice/i.test(r.output || "") && !(o && o.reason))
                _say(qsTr("The rover software cannot take the place from here yet: turn or move the rover a little."), true)
            else if (o && o.ok === false && what === "here")
                _say(qsTr("Place not accepted: %1").arg(_reason(o.reason) || String(o.error || "?")), true)
            else if (o && o.ok === false)
                _say((what === "start" ? qsTr("Position not started: %1") : qsTr("Position not stopped: %1"))
                     .arg(_reason(o.reason) || String(o.error || "?")) , true)
            else if (!o) _say(qsTr("No clear answer from the rover: checking."), true)
            _hereBad = what === "here" && noteBad
            state_ = "unknown"
            check()
        }
        r.succeeded.connect(function() { done("") })
        r.failed.connect(done)
    }

    // One line for the operator: what the position is doing now.
    function statusText(onMap) {
        if (busy && !_reqIsStatus && note.length) return note
        if (_hereBad && noteBad && _unplaced) return note
        if (_ph !== null && !busy && !(noteBad && state_ === "off") && _ph.phase !== "valid" && _ph.phase !== "estimated") return _phaseText()
        if (state_ !== "running" || !onMap) return note
        if (onMap.state === "matched")   return qsTr("Position confirmed on %1").arg(mapName)
        if (onMap.state === "estimated") return qsTr("Position estimated from the wheels")
        return onMap.problem
    }

    onWantedChanged: if (wanted) { _tries = 0; check() } else retry.stop()
    // The position line of the live stream came or went: ask the rover, do not guess.
    readonly property bool _line: live !== null && live.positionFresh === true && live.position.source !== "none"
    on_LineChanged: if (wanted && !busy && (_line !== (state_ === "running"))) lineTimer.restart()
    Timer { id: lineTimer; interval: 2500; onTriggered: if (_loc._line !== (_loc.state_ === "running")) _loc.check() }
    Timer { id: retry; onTriggered: _loc.check() }
    // The command queue can drop a status question without a signal (a more urgent command came).
    Timer {
        interval: 1000; repeat: true; running: _loc._req !== null && _loc._reqIsStatus
        onTriggered: {
            const r = _loc._req
            if (r.complete === true || Date.now() - _loc._reqMs > _loc.statusTimeoutMs) { _loc._req = null; _loc._lost(""); _loc._fromLive() }
        }
    }
}
