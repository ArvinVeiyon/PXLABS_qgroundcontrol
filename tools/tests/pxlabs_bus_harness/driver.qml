// Scenario driver for the bus harness (Codex R5 items 2 and 3).
// MappingRecorder.qml = the real src/FlyView/PXLABSMappingRecorder.qml with only
// the unused "import QGroundControl" line removed (run.sh makes the copy).
import QtQuick
import QGroundControl.PXLABS

Item {
    id: root

    readonly property string idleJ:  '{"ok":true,"recording":false,"died":false,"dir":null,"last_dir":"/d/prev","size_gb":null,"minutes":null,"free_gb":30.0,"topics":null,"dead":null,"expected_hz":{"/scan":31}}'
    readonly property string recJ:   '{"ok":true,"recording":true,"died":false,"dir":"/d/x","size_gb":0.5,"minutes":1.0,"free_gb":30.0,"topics":null,"dead":null,"expected_hz":{"/scan":31}}'
    readonly property string startJ: '{"ok":true,"recording":true,"dir":"/d/x","free_gb":30.0,"topics":{"/scan":30.0},"dead":[],"expected_hz":{"/scan":31}}'
    readonly property string stopJ:  '{"ok":true,"recording":false,"was_recording":true,"dir":"/d/x","size_gb":0.6,"duration_s":30}'
    readonly property string mapJ:   '{"ok":true,"name":"m","local_png":"C:/x/m.png","local_yaml":"C:/x/m.yaml","sha256":"ab","width":10,"height":10,"resolution":0.05,"origin":[0,0,0]}'
    readonly property string bIdleJ: '{"ok":true,"building":false,"died":false,"stage":null,"progress":null,"nodes":null}'

    function base(over) {
        const s = {
            "map-record-status":        { delay: 0.3, out: idleJ },
            "map-record-status --fast": { delay: 0.2, out: idleJ },
            "map-record-start":         { delay: 3.0, out: startJ },
            "map-record-stop":          { delay: 2.0, out: stopJ },
            "map-list":                 { delay: 0.3, out: '{"ok":true,"maps":[]}' },
            "map-build-status":         { delay: 0.2, out: bIdleJ },
            "map-get":                  { delay: 1.0, out: mapJ },
            "*":                        { delay: 2.0, out: "ok" }
        }
        for (const k in (over || {})) s[k] = over[k]
        H.setScenario(JSON.stringify(s))
    }
    function state(tag) {
        H.log("STATE " + tag + " " + JSON.stringify({
            recState: rec.recState, maybeRecording: rec.maybeRecording, canStart: rec.canStart,
            canStop: rec.canStop, stopping: rec.stopping, starting: rec.starting,
            mapLoading: rec.mapLoading, feedback: rec.feedback }))
    }
    function mark(m) { H.log("MARK " + m) }

    MappingRecorder { id: rec; _discoveryMs: 0 }

    // ---- step runner: [delayMs, fn] executed in order ----
    property var steps: []
    property int stepIx: 0
    Timer { id: stepT; repeat: false; onTriggered: root.runStep() }
    function runStep() {
        if (stepIx >= steps.length) { mark("DONE"); H.quit(0); return }
        const s = steps[stepIx++]
        try { s[1]() } catch (e) { mark("EXCEPTION " + e) }
        const next = stepIx < steps.length ? steps[stepIx][0] : 500
        stepT.interval = Math.max(1, next); stepT.start()
    }
    function toIdle() {   // fresh confirmed idle
        return [[100, function() { base(); rec.refresh(true) }], [1500, function() { state("idle") }]]
    }

    Component.onCompleted: {
        let s = []
        // S1: running Start -> queued camera -> Stop. Expect start, stop, camera; one stop.
        s = s.concat(toIdle(), [
            [10,   function() { mark("S1 begin"); base({ "map-record-status --fast": { delay: 0.2, out: recJ }, "map-record-status": { delay: 0.3, out: recJ } }) }],
            [10,   function() { mark("S1 submit start"); rec.start("s1") }],
            [500,  function() { mark("S1 submit camera"); Pxlabs.companion.switchCamera("front") }],
            [500,  function() { mark("S1 submit stop"); rec.stop(); base() }],
            [9000, function() { state("S1 end"); mark("S1 end") }]])
        // S2: interactive List running -> queued Start -> Stop. Expect list (not killed), start, stop.
        s = s.concat(toIdle(), [
            [10,   function() { mark("S2 begin"); base({ "map-list": { delay: 4.0, out: '{"ok":true,"maps":[]}' } }); }],
            [10,   function() { mark("S2 submit list"); rec.listMaps(false) }],
            [300,  function() { mark("S2 submit start"); rec.start("s2") }],
            [300,  function() { mark("S2 submit stop"); rec.stop() }],
            [11000, function() { state("S2 end"); mark("S2 end") }]])
        // S3: Stop pre-empts a running full status read (no Start). Expect status killed, stop launched at once.
        s = s.concat([
            [100,  function() { mark("S3 begin"); base({ "map-record-status": { delay: 0.3, out: recJ }, "map-record-status --fast": { delay: 0.2, out: recJ } }); rec.refresh(true) }],
            // the recorder's own 2 s poll now hangs 8 s; Stop arrives while it runs
            [1500, function() { state("S3 recording"); base({ "map-record-status": { delay: 8.0, out: recJ }, "map-record-status --fast": { delay: 8.0, out: recJ } }); mark("S3 slow status armed") }],
            [3000, function() { mark("S3 submit stop"); rec.stop() }],
            [5000, function() { state("S3 end"); mark("S3 end"); base() }]])
        // S4a: Start reply lost (exit 4) -> unknown + Stop available; status recording -> recording.
        s = s.concat(toIdle(), [
            [10,   function() { mark("S4a begin"); // link down: the Start reply AND the follow-up status checks are lost
            base({ "map-record-start": { delay: 2.0, exit: 4, out: "" }, "map-record-status": { delay: 1.0, exit: 4, out: "" }, "map-record-status --fast": { delay: 1.0, exit: 4, out: "" } }); rec.start("s4") }],
            [3500, function() { state("S4a after lost start") }],
            [10,   function() { base({ "map-record-status --fast": { delay: 0.2, out: recJ }, "map-record-status": { delay: 0.3, out: recJ } }); rec.refresh(true, true) }],
            [1500, function() { state("S4a after status"); mark("S4a end") }]])
        // S4b: Stop reply lost (exit 4) -> unknown + Stop offered again; status idle -> idle.
        s = s.concat([
            [10,   function() { mark("S4b begin"); base({ "map-record-stop": { delay: 2.0, exit: 4, out: "" }, "map-record-status": { delay: 1.0, exit: 4, out: "" }, "map-record-status --fast": { delay: 1.0, exit: 4, out: "" } }); rec.stop() }],
            [3500, function() { state("S4b after lost stop") }],
            [10,   function() { base(); rec.refresh(true, true) }],
            [1500, function() { state("S4b after status"); mark("S4b end") }]])
        // S4c: Start reply lost but the link is back: the immediate re-check settles the state.
        s = s.concat(toIdle(), [
            [10,   function() { mark("S4c begin"); base({ "map-record-start": { delay: 2.0, exit: 4, out: "" }, "map-record-status --fast": { delay: 0.2, out: recJ }, "map-record-status": { delay: 0.3, out: recJ } }); rec.start("s4c") }],
            [3500, function() { state("S4c after lost start"); mark("S4c end"); base() }],
            [10,   function() { rec.stop() }],
            [3000, function() { state("S4c stopped") }]])
        // S5: Stop during a map export (another client started recording). Expect stop runs while map-get still runs.
        s = s.concat(toIdle(), [
            [10,   function() { mark("S5 begin"); base({ "map-get": { delay: 20.0, out: mapJ } }); mark("S5 submit view"); rec.viewMap("m") }],
            [1000, function() { base({ "map-get": { delay: 20.0, out: mapJ }, "map-record-status --fast": { delay: 0.2, out: recJ }, "map-record-status": { delay: 0.3, out: recJ } }); rec.refresh(true, true) }],
            [1500, function() { state("S5 recording seen"); mark("S5 submit stop"); rec.stop() }],
            [4000, function() { state("S5 after stop") }],
            [16000, function() { state("S5 end"); mark("S5 end") }]])
        // S6: forced export timeout (watchdog 4 s, export hangs 60 s) -> stopped, controls recover.
        s = s.concat(toIdle(), [
            [10,   function() { mark("S6 begin"); rec._getMaxMs = 4000; base({ "map-get": { delay: 20.0, out: mapJ } }); rec.viewMap("m") }],
            [1000, function() { state("S6 exporting") }],
            [5000, function() { state("S6 after watchdog"); rec.refresh(true) }],
            [1500, function() { state("S6 recovered"); rec._getMaxMs = 300000 }],
            [16000, function() { mark("S6 end") }]])   // past the 20 s helper delay
        // S7: bus watchdog: build-status hangs (watchdog 25 s); a queued camera command runs after the kill.
        s = s.concat([
            [100,  function() { mark("S7 begin"); base({ "map-build-status": { delay: 35.0, out: bIdleJ } }); mark("S7 submit build-status"); rec.refreshBuild(true) }],
            [1000, function() { mark("S7 submit camera"); Pxlabs.companion.switchCamera("front") }],
            [38000, function() { mark("S7 end") }]])   // past the 35 s helper delay
        steps = s
        runStep()
    }
}
