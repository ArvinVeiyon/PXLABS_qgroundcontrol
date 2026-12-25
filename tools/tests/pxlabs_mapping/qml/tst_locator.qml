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
               property bool locFresh: false; property var loc: null; property bool fresh: true }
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
        fakeLive.locFresh = false; fakeLive.loc = null; fakeLive.fresh = true
        fakeNav.driving = false; fakeNav.possibleMotion = false
        const c = Qt.createComponent("PXLABSLocator.qml")
        verify(c.status === Component.Ready, c.errorString())
        loc = c.createObject(tc, { live: fakeLive, nav: fakeNav, mapName: "m1", retryMs: 30, maxTries: 2 })
        openSpy.target = loc; openSpy.clear()
    }
    function cleanup() { if (loc) loc.destroy(); loc = null }
    function open(reply) { loc.wanted = true; Pxlabs.last("loc-status").ok(reply) }

    function test_another_guess_or_no_lidar_sends_nothing() {
        open(offLine)
        phase("searching", { guess: { map: "m1", x: 1, y: 2, yaw: 0 } })
        const seen = loc.guess
        phase("searching", { guess: { map: "m1", x: 5, y: 2, yaw: 0 } })
        loc.confirmGuess(seen); loc.confirmGuess(null)
        compare(n("loc-here"), 0); verify(loc.note.indexOf("changed") >= 0)
        fakeLive.fresh = false; loc.confirmGuess(loc.guess); compare(n("loc-here"), 0)
        loc.startPlacing(); loc.placePress(1, 1, 0.1); loc.placeDrag(2, 1, 0.1)
        verify(!loc.canSendPlace); loc.sendPlace(); compare(n("loc-here"), 0)
        fakeLive.fresh = true; verify(loc.canSendPlace)
        loc.mapSha = "other version"; verify(!loc.placing)
    }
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
        compare(loc.runningMap, "m2"); verify(loc.buttonText.indexOf("rover") >= 0)
        loc.press()
        compare(openSpy.count, 1)
        compare(openSpy.signalArguments[0][0], "m2")
        compare(n("loc-start") + n("loc-stop"), 0)
    }
    function test_change_the_rover_to_the_open_map() {
        open(on("m2")); const name = loc.mapName
        verify(loc.canUseMap); verify(loc.useMapQuestion.indexOf("m2") >= 0 && loc.useMapQuestion.indexOf(name) >= 0)
        loc.useMap(); compare(n("loc-start"), 1); compare(Pxlabs.last("loc-start").args[1], name); compare(openSpy.count, 0)
        verify(!loc.canUseMap); loc.useMap(); compare(n("loc-start"), 1)          // one command only
        Pxlabs.last("loc-start").ok('{"ok":true,"map":"' + name + '"}'); Pxlabs.last("loc-status").ok(on(name))
        verify(!loc.otherMap); verify(!loc.canUseMap); compare(loc.runningMap, name)
    }
    function test_change_the_map_while_the_rover_still_searches() {              // seen 2026-12-25 21:41 after a power-on
        open(on(null)); phase("searching", { trying: "m2" })
        verify(!loc.otherMap); verify(loc.offerUseMap); verify(loc.canUseMap); compare(loc.roverMap, "m2")
        verify(loc.useMapQuestion.indexOf("m2") >= 0)
        loc.useMap(); compare(Pxlabs.last("loc-start").args[1], "m1"); verify(!loc.canUseMap)
        Pxlabs.last("loc-start").ok(on("m1")); Pxlabs.last("loc-status").ok(on(null))
        phase("searching", { trying: "m1" }); verify(!loc.offerUseMap)
    }
    function test_place_not_recognised_is_said() {
        open(on(null)); phase("searching", { trying: "m2", startFrom: "" })
        loc.startPlacing(); loc.placePress(1, 1, 0.1); loc.placeDrag(2, 1, 0.1); loc.sendPlace()
        Pxlabs.last("loc-here").ok('{"ok":true}'); Pxlabs.last("loc-status").ok(on(null))
        phase("searching", { trying: "m2", startFrom: "" })                      // old line: not started yet
        verify(loc.statusText(null).indexOf("not recognise") < 0)
        phase("not_running", { reason: "busy", startFrom: "operator" })
        phase("searching", { trying: "m1", startFrom: "operator" }); verify(loc.statusText(null).indexOf("not recognise") < 0)
        phase("waiting_sensors", { trying: "m1", waitingFor: ["lidar"], startFrom: "operator" })
        phase("searching", { trying: "m1", startFrom: "operator" })
        phase("searching", { trying: "m2", startFrom: "" }); verify(loc.statusText(null).indexOf("not recognise") >= 0, loc.statusText(null))
        phase("valid", { map: "m1" }); verify(loc.statusText(null).indexOf("not recognise") < 0)
    }
    function test_place_recognised_says_nothing() {
        open(on(null)); phase("searching", { trying: "m1", startFrom: "operator" })
        phase("valid", { map: "m1", startFrom: "operator" }); phase("searching", { trying: "m2", startFrom: "" })
        verify(loc.statusText(null).indexOf("not recognise") < 0)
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
    readonly property var g1: ({ map: "m1", x: 1.5, y: -2, yaw: 0.5 })
    function test_guess_is_confirmed_unchanged() {
        open(on(null)); phase("no_map_match", { guess: g1 })
        compare(loc.guess, g1)
        compare(n("loc-here"), 0)                                             // never by itself
        loc.confirmGuess(loc.guess); loc.confirmGuess(loc.guess)
        compare(n("loc-here"), 1)
        compare(Pxlabs.last("loc-here").args, ["loc-here", "m1", 1.5, -2, 0.5])
        verify(loc.changing)
        Pxlabs.last("loc-here").ok('{"ok":true}')
        phase("valid", { map: "m1", guess: g1 }); compare(loc.guess, null)    // found: no grey marker
    }
    function test_guess_of_another_map_is_not_shown_here() {
        open(on(null)); phase("no_map_match", { guess: { map: "m2", x: 0, y: 0, yaw: 0 } })
        compare(loc.guess, null); loc.confirmGuess(loc.guess); compare(n("loc-here"), 0)
        phase("waiting_sensors", { guess: g1 }); compare(loc.guess, g1); verify(!loc.canPlace)
        fakeLive.locFresh = false; compare(loc.guess, null)
    }
    function test_guess_opens_its_map_when_none_is_open() {
        loc.mapName = ""; open(on(null))
        phase("no_map_match", { guess: { map: "m2", x: 0, y: 0, yaw: 0 } })
        tryVerify(function() { return openSpy.count > 0 }, 500)
        compare(openSpy.signalArguments[0][0], "m2")
    }
    function test_operator_sets_the_place() {
        open(on(null)); phase("no_map_match")
        verify(loc.canPlace); loc.startPlacing()
        loc.placePress(2, 3, 0.1); verify(!loc.canSendPlace)                  // no direction yet
        loc.placeDrag(2.01, 3, 0.1); compare(loc.placed.yaw, null)            // a shaky click gives none
        loc.placeDrag(2, 4, 0.1); fuzzyCompare(loc.placed.yaw, Math.PI / 2, 1e-6)
        compare(loc.placed.x, 2)
        loc.placePress(2.05, 3, 0.1); loc.placeDrag(5, 5, 0.1)                // on the rover: move
        compare(loc.placed.x, 5); fuzzyCompare(loc.placed.yaw, Math.PI / 2, 1e-6)
        loc.placePress(4, 5, 0.1); fuzzyCompare(Math.abs(loc.placed.yaw), Math.PI, 1e-6)   // beside it: turn
        compare(loc.placed.x, 5)
        loc.sendPlace()
        const a = Pxlabs.last("loc-here").args; compare(a[2], 5); compare(a[3], 5)
        verify(!loc.placing)
    }
    function test_placing_ends_when_it_no_longer_makes_sense() {
        const begin = function() { phase("no_map_match"); loc.startPlacing(); verify(loc.placing) }
        open(on(null)); begin()
        fakeLive.locFresh = false; verify(loc.placing); verify(!loc.canSendPlace)   // short dropout: keep the drawing
        fakeLive.locFresh = true
        phase("valid", { map: "m1" }); verify(!loc.placing)
        begin(); loc.mapName = "m2"; verify(!loc.placing)
        fakeNav.driving = true; phase("no_map_match"); loc.startPlacing(); verify(!loc.placing)
    }
    function test_place_refused_or_not_supported() {
        open(on(null)); phase("no_map_match", { guess: g1 })
        loc.confirmGuess(loc.guess); Pxlabs.last("loc-here").fail(2, '{"ok":false,"error":"unknown command \'loc-here\'"}')
        Pxlabs.last("loc-status").ok(on(null))
        verify(loc.statusText(null).indexOf("cannot take the place") >= 0, loc.statusText(null))
        loc.confirmGuess(loc.guess); Pxlabs.last("loc-here").fail(1, '{"ok":false,"error":"x","reason":"busy"}')
        Pxlabs.last("loc-status").ok(on(null))
        verify(loc.statusText(null).indexOf("not accepted") >= 0)
        phase("searching"); verify(loc.statusText(null).indexOf("not accepted") >= 0)
        phase("valid", { map: "m1" }); verify(loc.statusText(null).indexOf("not accepted") < 0)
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
