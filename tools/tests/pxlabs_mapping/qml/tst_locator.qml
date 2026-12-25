// Tests for PXLABSLocator ("Show position" button): the state is asked, never assumed.
import QtQuick
import QtTest
import QGroundControl.PXLABS

TestCase {
    id: tc
    name: "Locator"
    when: windowShown
    property var loc: null
    QtObject { id: fakeLive; property bool positionFresh: false; property var position: null }
    QtObject { id: fakeNav; property bool driving: false; property bool possibleMotion: false; property bool starting: false
               function reasonText(r) { return "nav:" + r } }

    readonly property string offLine:  '{"ok":true,"running":false,"map":null,"state":null,"reason":null}'
    readonly property string diedLine: '{"ok":false,"running":false,"map":"m1","started_utc":"x","state":null,"reason":"died: rtabmap, manager"}'
    function on(map) { return JSON.stringify({ ok: true, running: true, map: map, started_utc: "x", state: "finding", reason: "no_match" }) }
    function n(a) { return Pxlabs.count(a) }

    function init() {
        Pxlabs.reset()
        fakeLive.positionFresh = false; fakeLive.position = null
        fakeNav.driving = false; fakeNav.possibleMotion = false
        const c = Qt.createComponent("PXLABSLocator.qml")
        verify(c.status === Component.Ready, c.errorString())
        loc = c.createObject(tc, { live: fakeLive, nav: fakeNav, mapName: "m1", retryMs: 30, maxTries: 2 })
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
    function test_other_map_is_stopped_not_replaced() {
        open(on("m2"))
        verify(loc.otherMap)
        verify(loc.buttonText.indexOf("m2") >= 0)
        loc.press()
        compare(n("loc-start"), 0)
        compare(n("loc-stop"), 1)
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
