// AutoNav scenarios for the bus harness: the REAL PXLABSCommandBus / PXLABSStream, fake CLI.
// N1 Stop while a Start is in flight -> immediate out-of-band stop + queued stop after the start.
// N2 Stop with a load in flight and a Start queued -> queued Start dropped (never launched).
// N3 Stop while a plan preview runs -> preview killed, stop launched at once.
// N4 Stop with nothing running -> launched at once.
// N5 nav-watch: heartbeats reach the CLI via stdin; stop() ends the process.
import QtQuick
import QGroundControl.PXLABS

Item {
    id: root
    function base(over) {
        const s = { "nav-status": { delay: 0.3, out: '{"ok":true,"state":"idle"}' },
                    "nav-stop":   { delay: 0.5, out: '{"ok":true,"stopped":true,"step":0}' },
                    "nav-cancel": { delay: 0.5, out: '{"ok":true,"was_active":true}' },
                    "*":          { delay: 0.3, out: '{"ok":true}' } }
        for (const k in (over || {})) s[k] = over[k]
        H.setScenario(JSON.stringify(s))
    }
    function mark(m) { H.log("MARK " + m) }
    function track(tag, req) {
        req.succeeded.connect(function(c) { H.log("REQ " + tag + " ok") })
        req.failed.connect(function(e) { H.log("REQ " + tag + " failed " + e) })
        return req
    }
    property var watch: null
    property int lines: 0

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
    property int beatN: 0
    Timer { id: beat; interval: 500; repeat: true; onTriggered: if (root.watch) root.watch.send(String(++root.beatN)) }

    Component.onCompleted: {
        let s = []
        s = s.concat([
            [100,  function() { mark("N1 begin"); base({ "nav-start": { delay: 2.0, out: '{"ok":true,"retarget":false}' } }) }],
            [10,   function() { mark("N1 submit start"); track("N1 start", Pxlabs.companion.navStart()) }],
            [300,  function() { mark("N1 submit stop"); track("N1 stop", Pxlabs.companion.navStop()) }],
            [4000, function() { mark("N1 end") }]])
        s = s.concat([
            [100,  function() { mark("N2 begin"); base({ "nav-goto-load": { delay: 2.0, out: '{"ok":true,"accepted":true}' } }) }],
            [10,   function() { mark("N2 submit load"); track("N2 load", Pxlabs.companion.navGotoLoad("m1", '{"place":"p1"}')) }],
            [100,  function() { mark("N2 submit start"); track("N2 start", Pxlabs.companion.navStart()) }],
            [200,  function() { mark("N2 submit stop"); track("N2 stop", Pxlabs.companion.navStop()) }],
            [4000, function() { mark("N2 end") }]])
        s = s.concat([
            [100,  function() { mark("N3 begin"); base({ "nav-plan-preview": { delay: 5.0, out: '{"ok":true,"path":[[0,0]]}' } }) }],
            [10,   function() { mark("N3 submit preview"); track("N3 preview", Pxlabs.companion.navPlanPreview("m1", '{"place":"p1"}')) }],
            [500,  function() { mark("N3 submit stop"); track("N3 stop", Pxlabs.companion.navStop()) }],
            [6000, function() { mark("N3 end") }]])
        s = s.concat([
            [100,  function() { mark("N4 begin"); base() }],
            [10,   function() { mark("N4 submit stop"); track("N4 stop", Pxlabs.companion.navStop()) }],
            [2000, function() { mark("N4 end") }]])
        s = s.concat([
            [100,  function() { mark("N5 begin"); base()
                                root.watch = Pxlabs.companion.navWatch()
                                root.watch.send("100")          // before the process runs: must be queued, not lost
                                root.watch.line.connect(function(t) { root.lines++ })
                                root.watch.finished.connect(function(c, e) { H.log("WATCH finished " + c + " " + e) })
                                beat.start() }],
            [3200, function() { mark("N5 stop watch"); H.log("WATCH lines " + root.lines); beat.stop(); root.watch.stop() }],
            [2000, function() { mark("N5 end") }]])
        steps = s
        runStep()
    }
}
