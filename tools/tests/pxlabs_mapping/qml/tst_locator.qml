// Tests for PXLABSLocator ("Show position" button): the state is asked, never assumed.
import QtQuick
import QtTest
import QGroundControl.PXLABS

TestCase {
    id: tc
    name: "Locator"
    when: windowShown
    property var loc: null
    QtObject { id: fakeLive; property bool positionFresh: false; property var position: null
               property bool locFresh: false; property var loc: null }
    SignalSpy { id: openSpy; signalName: "openMap" }
    function phase(p, o) {
        const l = { phase: p, reason: "", waitingFor: [], trying: "", map: "", fits: [], auto: true }
        for (const k in (o || {})) l[k] = o[k]
        fakeLive.loc = l; fakeLive.locFresh = true
    }
    QtObject { id: fakeNav; property bool driving: false; property bool possibleMotion: false; property bool starting: false
               function reasonText(r) { return "nav:" + r } }

    readonly property string offLine:  '{"ok":true,"running":false,"map":null,"state":null,"reason":null}'
    readonly property string diedLine: '{"ok":false,"running":false,"map":"m1","started_utc":"x","state":null,"reason":"died: rtabmap, manager"}'
    function on(map) { return JSON.stringify({ ok: true, running: true, map: map, started_utc: "x", state: "finding", reason: "no_match" }) }
    function n(a) { return Pxlabs.count(a) }

    function init() {
        Pxlabs.reset()
        fakeLive.positionFresh = false; fakeLive.position = null
        fakeLive.locFresh = false; fakeLive.loc = null
        fakeNav.driving = false; fakeNav.possibleMotion = false
        const c = Qt.createComponent("PXLABSLocator.qml")
        verify(c.status === Component.Ready, c.errorString())
        loc = c.createObject(tc, { live: fakeLive, nav: fakeNav, mapName: "m1", retryMs: 30, maxTries: 2 })
        openSpy.target = loc; openSpy.clear()
    }
    function cleanup() { if (loc) loc.destroy(); loc = null }
    function open(reply) { loc.wanted = true; Pxlabs.last("loc-status").ok(reply) }

    function test_nothing_is_sent_until_a_view_is_open() { compare(Pxlabs.calls.length, 0); verify(!loc.canPress) }
    function test_after_rover_restart() {                       // the real reply of 2026-12-25 09:01
        open(diedLine)
        compare(loc.state_, "off")
        verify(loc.canPress)
        verify(loc.note.indexOf("stopped on the rover") >= 0)
        compare(n("loc-start"), 0)                              // never starts by itself
    }
    function test_start_then_real_state_is_asked() {
        open(offLine)
        loc.press(); loc.press()                                // double press
        compare(n("loc-start"), 1)
        compare(Pxlabs.last("loc-start").args[1], "m1")
        compare(loc.state_, "starting")
        verify(!loc.canPress)
        Pxlabs.last("loc-start").ok(on("m1"))
        compare(n("loc-status"), 2)
        Pxlabs.last("loc-status").ok(on("m1"))
        compare(loc.state_, "running")
        compare(loc.statusText({ state: "none", problem: "finding" }), "finding")
        verify(loc.statusText({ state: "matched", problem: "" }).indexOf("m1") >= 0)
        loc.press()
        compare(n("loc-stop"), 1)
    }
    function test_refusal_is_shown_and_stays() {
        open(offLine)
        loc.press()
        Pxlabs.last("loc-start").fail(1, '{"ok":false,"error":"refused","reason":"recording_running"}')
        Pxlabs.last("loc-status").ok(offLine)
        compare(loc.state_, "off")
        verify(loc.noteBad)
        verify(loc.note.indexOf("nav:recording_running") >= 0)
    }
    function test_lost_reply_is_never_off() {
        open(offLine)
        loc.press()
        Pxlabs.last("loc-start").fail(4, "")
        Pxlabs.last("loc-status").fail(4, "")
        compare(loc.state_, "unknown")
        verify(loc.note.indexOf("may still be running") >= 0)
        tryVerify(function() { return n("loc-status") === 3 }, 1000)    // asks again by itself
        Pxlabs.last("loc-status").ok(on("m1"))
        compare(loc.state_, "running")
        compare(n("loc-start"), 1)                                      // the start is never repeated
    }
    function test_repeats_are_limited_then_by_hand() {
        loc.wanted = true
        for (let i = 1; i <= 3; ++i) { tryVerify(function() { return n("loc-status") === i }, 1000); Pxlabs.last("loc-status").fail(4, "") }
        wait(300)
        compare(n("loc-status"), 3)
        verify(loc.canPress)
        loc.press()
        compare(n("loc-status"), 4)
    }
    function test_other_map_is_opened() {
        open(on("m2"))
        verify(loc.otherMap)
        verify(loc.buttonText.indexOf("m2") >= 0)
        loc.press()
        compare(openSpy.count, 1)
        compare(openSpy.signalArguments[0][0], "m2")
        compare(n("loc-start") + n("loc-stop"), 0)
    }
    function test_phase_lines_for_the_operator() {
        open(offLine)
        const t = function() { return loc.statusText({ state: "none", problem: "P" }) }
        phase("waiting_sensors", { waitingFor: ["wheels", "camera"] })
        verify(t().indexOf("Push the rover") >= 0 && t().indexOf("camera") >= 0)
        phase("waiting_sensors", { waitingFor: ["wheels"] }); verify(t().indexOf("also") < 0)
        phase("waiting_sensors", { waitingFor: ["clock"] });  verify(t().indexOf("clock") >= 0 && t().indexOf("Push") < 0)
        phase("waiting_sensors", { waitingFor: ["gizmo"] });  verify(t().indexOf("gizmo") >= 0)
        compare(loc.state_, "running")
        phase("searching", { trying: "house" });  verify(t().indexOf("house") >= 0)
        phase("no_map_match");                    verify(t().indexOf("turn or move") >= 0)
        phase("lost", { map: "m1", reason: "odometry_reset" }); verify(t().indexOf("lost") >= 0 && t().indexOf("wheel data") >= 0)
        phase("no_map_saved");                    compare(loc.state_, "off"); verify(t().indexOf("No accepted map") >= 0)
        phase("not_running", { reason: "recording" }); verify(t().indexOf("recording") >= 0)
        phase("not_running", { reason: "gave_up: rtabmap" }); verify(t().indexOf("rtabmap") >= 0)
        phase("brand_new");                       verify(t().indexOf("not confirmed") >= 0)
        phase("valid", { map: "m1" });            compare(t(), "P")          // the map check still decides
        verify(loc.statusText({ state: "matched", problem: "" }).indexOf("confirmed") >= 0)
        compare(n("loc-status"), 1)                                          // no polling needed
    }
    function test_live_state_wins_over_a_lost_reply() {
        loc.wanted = true                                                     // question open
        phase("not_running", { reason: "operator_stop" })
        verify(!loc.changing)
        Pxlabs.last("loc-status").fail(4, "")
        compare(loc.state_, "off")
        verify(loc.canPress)
        loc.press()
        verify(loc.changing)                                                  // locks AutoNav Start
    }
    function test_choose_map() {
        open(offLine)
        phase("choose_map", { fits: ["a", "b"] })
        compare(loc.choices.length, 2)
        loc.choose("zzz"); compare(n("loc-start"), 0)
        loc.choose("b")
        compare(Pxlabs.last("loc-start").args[1], "b")
        compare(loc.choices.length, 0)
        fakeNav.possibleMotion = true
        Pxlabs.last("loc-start").ok(on("b"))
        compare(loc.choices.length, 0)                                       // never while it may move
    }
    function test_confirmed_map_opens_by_itself_only_when_none_is_open() {
        open(offLine)
        phase("valid", { map: "m2" }); compare(openSpy.count, 0)             // m1 is open: not replaced
        verify(loc.otherMap)
        loc.mapName = ""
        phase("searching", { trying: "m2" }); phase("valid", { map: "m2" })
        loc.openRetryMs = 50
        tryVerify(function() { return openSpy.count >= 3 }, 1000)            // recorder not ready: tried again
        compare(openSpy.signalArguments[0][0], "m2")
        loc.mapName = "m2"                                                   // it opened
        const c = openSpy.count
        wait(200); compare(openSpy.count, c)
    }
    function test_locked_while_the_rover_may_move() {
        open(on("m1"))
        fakeNav.possibleMotion = true
        verify(!loc.canPress)
        loc.press()
        compare(n("loc-stop"), 0)
    }
    function test_no_map_open() { loc.mapName = ""; open(offLine); verify(!loc.canPress) }
    function test_dropped_question_is_asked_again() {
        loc.wanted = true
        Pxlabs.last("loc-status").cancelSilently()
        tryVerify(function() { return n("loc-status") === 2 }, 3000)
    }
    function test_position_line_lost_asks_the_rover() {
        fakeLive.position = { source: "map" }; fakeLive.positionFresh = true
        open(on("m1"))
        fakeLive.positionFresh = false
        tryVerify(function() { return n("loc-status") === 2 }, 4000)
        Pxlabs.last("loc-status").ok(diedLine)
        compare(loc.state_, "off")
    }
}
