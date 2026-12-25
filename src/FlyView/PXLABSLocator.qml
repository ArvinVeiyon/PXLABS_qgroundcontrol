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
    property string mapName: ""              // saved map the operator has open; "" = none

    // unknown | off | starting | running | stopping
    property string state_:  "unknown"
    property string runningMap: ""           // map the rover uses while running; "" = not reported
    property string note:    ""              // last result for the operator
    property bool   noteBad: false
    property bool   noAnswer: false          // the last question was not answered

    readonly property bool busy: _req !== null
    readonly property bool _moving: nav !== null && (nav.driving === true || nav.possibleMotion === true || nav.starting === true)
    readonly property bool otherMap: state_ === "running" && runningMap.length > 0 && runningMap !== mapName
    readonly property bool canPress: !busy && !_moving &&
            (state_ === "running" || (state_ === "unknown" && noAnswer) || (state_ === "off" && mapName.length > 0))
    readonly property string buttonText: state_ === "starting" ? qsTr("Position: starting…")
            : state_ === "stopping" ? qsTr("Position: stopping…")
            : state_ === "running"  ? (otherMap ? qsTr("Stop position on %1").arg(runningMap) : qsTr("Stop position"))
            : state_ === "off"      ? qsTr("Show position")
            : noAnswer              ? qsTr("Position: ask again") : qsTr("Position: checking…")

    function press() {
        if (!canPress) return
        if (state_ === "off") _send("start")
        else if (state_ === "running") _send("stop")
        else check()
    }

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
                      starting: qsTr("starting") }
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
        r.succeeded.connect(function() { if (_done(r)) _status(_reply(r.output), "") })
        r.failed.connect(function(err) { if (_done(r)) _status(_reply(r.output), err) })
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
            _say(qsTr("Live position is off: it stopped on the rover (restart or fault)."), true)
        else if (!o.running) { if (!noteBad) _say(qsTr("Live position is off."), false) }
        else _say("", false)
    }
    function _lost(why) {
        state_ = "unknown"
        runningMap = ""
        noAnswer = true
        _say(qsTr("No answer from the rover: the position may still be running.") + (why.length ? " (" + why + ")" : ""), true)
        if (wanted && _tries < maxTries) { retry.interval = retryMs * Math.pow(2, _tries); _tries++; retry.restart() }
    }

    function _send(what) {
        const map = mapName
        state_ = what === "start" ? "starting" : "stopping"
        noAnswer = false
        _tries = 0
        _say(what === "start" ? qsTr("Starting the live position on %1. The ESCs must be on.").arg(map) : qsTr("Stopping the live position…"), false)
        const r = what === "start" ? Pxlabs.companion.locStart(map) : Pxlabs.companion.locStop()
        _track(r, false)
        const done = function(err) {
            if (!_done(r)) return
            const o = _reply(r.output)
            // A clear answer is shown; the real state is always asked afterwards.
            if (o && o.ok === false)
                _say((what === "start" ? qsTr("Position not started: %1") : qsTr("Position not stopped: %1"))
                     .arg(_reason(o.reason) || String(o.error || "?")) , true)
            else if (!o) _say(qsTr("No clear answer from the rover: checking."), true)
            state_ = "unknown"
            check()
        }
        r.succeeded.connect(function() { done("") })
        r.failed.connect(done)
    }

    // One line for the operator: what the position is doing now.
    function statusText(onMap) {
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
            if (r.complete === true || Date.now() - _loc._reqMs > _loc.statusTimeoutMs) { _loc._req = null; _loc._lost("") }
        }
    }
}
