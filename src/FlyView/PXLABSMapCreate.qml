/****************************************************************************
 *
 * PXLABS G-Control: making a new map, step by step (state only, no UI).
 *
 * rover-map map-create / map-create-status / map-create-stop / map-accept (companion contract
 * 2026-12-25, final). The job runs on the ROVER and survives a closed app, a lost link and a power
 * cut, so its stage is always asked, never assumed. Recording with purpose "map" starts the job by
 * itself after Stop. Nothing here moves the rover; test drives are driven by hand.
 * One mapping drive is enough (Vinoth 2026-12-25): test drives are optional and only warn.
 * Stages: building, cleaning, exporting, needs_zones, needs_test_drive, testing, ready, accepted,
 *         stopped, failed; null = no job yet.
 *
 ****************************************************************************/

import QtQuick

import QGroundControl
import QGroundControl.PXLABS

Item {
    id: _mc
    visible: false

    property var    recorder: null           // PXLABSMappingRecorder
    property var    zones:    null           // PXLABSZones: blocked areas of the open map
    property bool   wanted:   false          // the Indoor view is open
    property var    job:      null           // last valid status, or null
    property bool   known:    false          // a valid answer has been received
    property bool   unsure:   false          // a command was sent and its outcome is not known yet
    property string feedback: ""
    property bool   feedbackError: false

    readonly property string stage:   job !== null && typeof job.stage === "string" ? job.stage : ""
    readonly property string mapName: job !== null && typeof job.map === "string" ? job.map : ""
    readonly property string bag:     job !== null && typeof job.bag === "string" ? job.bag : ""
    readonly property string sha:     job !== null && typeof job.sha256 === "string" ? job.sha256 : ""
    readonly property bool   running: job !== null && job.running === true
    readonly property var    tests:   job !== null && Array.isArray(job.tests) ? job.tests : []
    // Test drives only inform: a warning and the places where the rover did not know the map.
    readonly property string warning: job !== null && typeof job.warning === "string" ? job.warning : ""
    readonly property var    weakSpots: job !== null && Array.isArray(job.weak_spots) ? job.weak_spots.filter(function(w) {
        return w && isFinite(w.x) && isFinite(w.y) && typeof w.x === "number" && typeof w.y === "number" }) : []
    // A test whose check broke off (no result) can be judged again without driving again.
    readonly property var    brokenTest: { for (let i = tests.length - 1; i >= 0; --i) { const t = tests[i]
        if (t && typeof t.bag === "string" && (t.reason === "check_died" || t.reason === "stopped")) return t } return null }
    readonly property bool   busy:    _cmdReq !== null
    // Two questions without an answer, or a view opened again later: the shown stage may be old, so no command on it.
    property bool   stale:    false
    property int    _misses:  0
    property double _lastMs:  0
    readonly property bool   canCommand: known && !stale && !busy && !unsure
    readonly property bool   canRetry:   canCommand && !running && (stage === "failed" || stage === "stopped") && bag.length > 0 && mapName.length > 0
    readonly property bool   canTest:    canCommand && !running && (stage === "ready" || stage === "accepted" || stage === "needs_test_drive") && mapName.length > 0 && recorder !== null && recorder.canStart
    readonly property bool   canCheckAgain: canCommand && !running && brokenTest !== null && mapName.length > 0
    // The operator accepts the picture on the screen, so exactly that picture must be open.
    readonly property bool   pictureOpen: recorder !== null && recorder.mapView !== null && mapName.length > 0 && sha.length > 0 &&
                                          recorder.mapView.name === mapName && recorder.mapView.sha256 === sha
    // Accept is for the picture AND the blocked areas on the screen: both read from the rover, nothing unsaved.
    readonly property bool   zonesShown: zones === null || (zones.mapName === mapName && zones.mapSha === sha && zones.loaded && !zones.dirty && zones.draft === null && !zones.shaMismatch && zones.zonesId.length > 0)
    readonly property bool   canAccept:  canCommand && !running && stage === "ready" && pictureOpen && zonesShown
    readonly property bool   _needZones: wanted && stage === "ready" && pictureOpen && zones !== null && zones.mapName === mapName && !zones.loaded && !zones.loading
    on_NeedZonesChanged: if (_needZones) Qt.callLater(function() { if (_mc && _mc._needZones) _mc.zones.reload() })
    // 1 record, 2 build, 3 blocked areas, 4 accept, 5 done; 0 = no job
    readonly property int    step: ({ building: 2, cleaning: 2, exporting: 2, stopped: 2, failed: 2, needs_zones: 3,
                                      needs_test_drive: 4, testing: 4, ready: 4, accepted: 5 })[stage] || 0

    // Share of the pictures (%) a test drive must match to pass; kept on the rover, only for the warning.
    property var    rule:     null           // { min_percent, default, min, max } or null = not asked
    property string ruleText: ""

    property var _ruleReq: null
    property var _cmdReq:  null
    property var _pollReq: null
    property int _gen:     0

    function _say(t, bad) { feedback = t; feedbackError = bad === true }
    function _json(t) {
        const l = (t || "").split("\n")
        for (let i = l.length - 1; i >= 0; --i) {
            if (!l[i].trim().startsWith("{")) continue
            try { const o = JSON.parse(l[i]); if (o && typeof o === "object") return o } catch (e) { }
        }
        return null
    }
    // ok is false for a failed job as well: the stage tells a status from a refused question.
    function _valid(o) { return o !== null && typeof o.running === "boolean" && "stage" in o && (o.stage === null || typeof o.stage === "string") }

    function reasonText(r) {
        const t = { recording_too_short: qsTr("the recording is too short"), no_camera_images: qsTr("the recording has no camera images"),
                    no_lidar: qsTr("the recording has no lidar"), disk_full: qsTr("the rover's disk is full"),
                    build_died: qsTr("the build stopped by a fault"), map_empty: qsTr("the map is empty"),
                    export_failed: qsTr("the map picture could not be made"),
                    power_lost: qsTr("the power went off during the recording: record again"),
                    map_exists: qsTr("this name is already used"), unknown_map: qsTr("the rover does not know this map"),
                    not_ready: qsTr("the map is not ready to accept"), sha_mismatch: qsTr("the map changed on the rover: open it again"),
                    no_wheel_data: qsTr("push the rover a little to wake the wheels"),
                    never_matched: qsTr("the rover never found itself"), too_few_frames: qsTr("too short: drive longer"),
                    too_many_lost: qsTr("the position was lost too often"),
                    position_lost: qsTr("the position was lost during the drive"),
                    check_died: qsTr("the check broke off: press Check again"), stopped: qsTr("the check was stopped: press Check again"),
                    build_running: qsTr("the rover is still making or checking a map"), recording_running: qsTr("a recording is running"),
                    already_judged: qsTr("this drive was already checked"), own_recording: qsTr("this is the drive the map was made from"),
                    no_recording: qsTr("the rover does not have this recording"), bad_value: qsTr("this value is not allowed"),
                    zones_changed: qsTr("the blocked areas were changed meanwhile: look at them, then accept again"),
                    map_export_outdated: qsTr("the map picture is older than the map: open the map again"),
                    map_changed: qsTr("the map changed on the rover: open it again") }
        return !r ? "" : t[r] !== undefined ? t[r] : String(r)
    }
    function stageText() {
        if (!known) return qsTr("Asking the rover…")
        if (stale) return qsTr("⚠ No answer from the rover. Last known: %1").arg(_stageText())
        return _stageText()
    }
    function _stageText() {
        const pc = typeof job.progress === "number" ? " · " + Math.round(job.progress * 100) + " %" : ""
        const eta = typeof job.eta_s === "number" ? qsTr(" · about %1 min left").arg(Math.max(1, Math.ceil(job.eta_s / 60))) : ""
        switch (stage) {
        case "building":         return qsTr("Building the map%1%2").arg(pc).arg(eta)
        case "cleaning":         return qsTr("Removing false points")
        case "exporting":        return qsTr("Making the map picture")
        case "needs_zones":      return qsTr("Mark glass, mirrors and steps down, or confirm there are none.")
        case "needs_test_drive": return qsTr("The rover software still asks for a test drive before Accept.")
        case "testing":          return qsTr("Checking the test drive%1").arg(pc)
        case "ready":            return qsTr("Look at the map, then accept it.")
        case "accepted":         return qsTr("✓ Accepted.")
        case "stopped":          return qsTr("Stopped. The recording is kept.")
        case "failed":           return qsTr("✗ Not finished: %1").arg(reasonText(job.reason) || "?")
        case "":                 return qsTr("No new map in work.")
        }
        return qsTr("Stage: %1").arg(stage)              // a stage this version does not know
    }
    // Never a block: the operator decides (Vinoth 2026-12-25).
    function warningText() {
        if (step < 4 || !warning.length) return ""
        if (warning === "not_tested") return qsTr("Not tested. A test drive is optional.")
        if (warning === "weak_recognition") return weakSpots.length > 0
            ? qsTr("⚠ In the test drives the rover often did not know its place at %1 spots. To see them: tick Weak spots above the map.").arg(weakSpots.length)
            : qsTr("⚠ In the test drives the rover often did not know its place.")
        return qsTr("⚠ %1").arg(warning)
    }
    // First free name: Map, Map_2, Map_3 ... (the rover never overwrites a map)
    function freeName(name) {
        const used = {}
        if (recorder) recorder.maps.forEach(function(m) { used[m.name] = true })
        used[name] = true
        const base = name.replace(/_[0-9]{1,2}$/, "")
        for (let n = 2; n < 100; ++n) { const x = base.substring(0, 40 - String(n).length - 1) + "_" + n; if (!used[x]) return x }
        return ""
    }
    function testLabel() { return ("reloc_" + mapName).substring(0, 37) + "_" + (tests.length + 1) }

    // ---- status ------------------------------------------------------------
    function refresh() {
        if (_pollReq !== null || _cmdReq !== null) return
        const gen = _gen, r = Pxlabs.companion.mapCreateStatus(true)
        _pollReq = r
        const got = function(err) {
            if (_pollReq !== r) return
            _pollReq = null
            if (gen !== _mc._gen) return                  // asked before a command: outdated
            const o = _json(r.output)
            if (_valid(o)) { _apply(o); return }
            if (++_misses >= 2) stale = true
            if (/usage|unknown command/i.test(r.output || "")) _say(qsTr("The rover software cannot make maps by itself yet."), true)
            else if (unsure || running) _say(qsTr("No answer from the rover. The job goes on there by itself."), true)
        }
        r.succeeded.connect(function() { got("") })
        r.failed.connect(got)
        r.completeChanged.connect(function() { if (r.complete) Qt.callLater(function() { if (_mc && _mc._pollReq === r) _mc._pollReq = null }) })
    }
    function _apply(o) {
        const before = stage, was = known
        job = o; known = true; stale = false; _misses = 0; _lastMs = Pxlabs.monoMs()
        if (unsure || (feedbackError && running)) _say("", false)
        unsure = false
        if (was && before !== stage && recorder && (before === "building" || before === "cleaning" || before === "exporting" || stage === "accepted")) recorder.listMaps()
    }

    // ---- commands (each only on the operator's press) ------------------------
    function _command(r, sending, done) {
        _gen++
        _cmdReq = r
        _say(sending, false)
        const end = function() {
            if (_cmdReq !== r) return
            _cmdReq = null
            const o = _json(r.output)
            if (_valid(o)) { _apply(o); if (o.ok === true || !o.reason || stage === "failed") _say(done, false) }
            else if (o && o.ok === false && (o.reason || o.error)) { if (o.reason === "zones_changed" && zones !== null) zones.reload(); _say(qsTr("✗ Refused: %1").arg(reasonText(o.reason) || String(o.error)), true) }
            else if (o && o.ok === true) _say(done, false)
            else { unsure = true; _say(qsTr("No clear answer from the rover: checking."), true) }
            refresh()
        }
        r.succeeded.connect(end)
        r.failed.connect(end)
        r.completeChanged.connect(function() { if (r.complete) Qt.callLater(end) })
    }
    function create(bagName, name) { if (canCommand && !running) _command(Pxlabs.companion.mapCreate(bagName, name), qsTr("Starting…"), qsTr("The rover makes the map now. You may close G-Control.")) }
    function retry()  { if (canRetry) create(bag, mapName) }
    function stop()   { if (known && !busy && running) _command(Pxlabs.companion.mapCreateStop(), qsTr("Stopping…"), qsTr("Stopped. The recording is kept.")) }
    function accept() {
        if (!canAccept) return
        const what = { sha256: sha }
        if (zones !== null) what.zones_id = zones.zonesId
        _command(Pxlabs.companion.mapAccept(mapName, JSON.stringify(what)), qsTr("Accepting…"), qsTr("✓ Map accepted."))
    }
    function acceptHint() {
        if (stage !== "ready" || !pictureOpen || zonesShown) return ""
        return zones.loading ? qsTr("Reading the blocked areas…") : zones.loaded && !zones.zonesId.length && !zones.dirty ? qsTr("The rover did not name the saved areas: load them again (Blocked tab).")
                             : zones.loaded ? qsTr("Save the blocked areas first (Blocked tab).")
                             : qsTr("Blocked areas not read yet: open the Blocked tab.")
    }
    function checkAgain() { if (canCheckAgain) _command(Pxlabs.companion.mapTest(brokenTest.bag, mapName), qsTr("Starting the check…"), qsTr("The rover checks the test drive.")) }
    function startTest() { if (canTest) recorder.start(testLabel(), "test", mapName) }

    // ---- pass value of the test drives (advanced) ----------------------------
    function loadRule() { if (_ruleReq === null) _askRule(Pxlabs.companion.mapPassRule(0), "") }
    function setRule(v) {
        if (_ruleReq !== null) return
        if (rule === null || !Number.isInteger(v) || v < rule.min || v > rule.max) { ruleText = qsTr("Not a valid value."); return }
        _askRule(Pxlabs.companion.mapPassRule(v), qsTr("✓ Saved on the rover."))
    }
    function _askRule(r, done) {
        _ruleReq = r
        ruleText = qsTr("Asking the rover…")
        const end = function() {
            if (_ruleReq !== r) return
            _ruleReq = null
            const o = _json(r.output)
            if (o && o.ok === true && [o.min_percent, o["default"], o.min, o.max].every(Number.isInteger)) { rule = o; ruleText = done }
            else if (o && o.ok === false) ruleText = qsTr("✗ Refused: %1").arg(reasonText(o.reason) || String(o.error || "?"))
            else { rule = null; ruleText = qsTr("No clear answer from the rover. Press Read.") }   // the value may have changed
        }
        r.succeeded.connect(end)
        r.failed.connect(end)
        r.completeChanged.connect(function() { if (r.complete) Qt.callLater(end) })
    }

    onWantedChanged: if (wanted) { if (known && Pxlabs.monoMs() - _lastMs > 30000) stale = true; refresh() }
    Connections {
        target: _mc.recorder
        // After Stop the rover starts the job (purpose map) or the check (purpose test) by itself.
        function onTestNotStarted(reason) { _mc._say(qsTr("✗ The test drive was not checked: %1").arg(_mc.reasonText(reason)), true) }
        function onRecStateChanged() { if (_mc.recorder.recState === "idle") _mc.refresh() }
    }
    Timer {
        interval: _mc.unsure || (_mc.running && _mc.wanted) ? 5000 : 15000
        repeat: true
        running: _mc.wanted || _mc.running || _mc.unsure
        onTriggered: {
            if (_mc.known && Pxlabs.monoMs() - _mc._lastMs > 45000) _mc.stale = true     // also when a question hangs
            _mc.refresh()
        }
    }
}
