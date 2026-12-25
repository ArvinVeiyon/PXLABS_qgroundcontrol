// Tests for PXLABSMapCreate: the job runs on the rover; its stage is asked, never assumed.
import QtQuick
import QtTest
import QGroundControl.PXLABS

TestCase {
    id: tc
    name: "MapCreate"
    when: windowShown
    property var mc: null
    QtObject {
        id: rec
        property string recState: "unknown"
        property bool canStart: true
        property var mapView: null
        property var maps: [{ name: "House" }, { name: "House_2" }]
        property var started: []
        property int listed: 0
        signal testNotStarted(string reason)
        function start(l, p, m) { started = started.concat([[l, p, m]]) }
        function listMaps() { listed++ }
    }
    function st(stage, o) {
        return JSON.stringify(Object.assign({ ok: stage !== "failed", running: ["building", "cleaning", "exporting", "testing"].indexOf(stage) >= 0, map: "New",
            bag: "bag1", stage: stage, reason: null, progress: null, eta_s: null, sha256: "aa", cleaned: null, tests: [] }, o || {}))
    }
    function n(a) { return Pxlabs.count(a) }
    function init() {
        Pxlabs.reset()
        rec.recState = "unknown"; rec.canStart = true; rec.mapView = null; rec.started = []; rec.listed = 0
        const c = Qt.createComponent("PXLABSMapCreate.qml")
        verify(c.status === Component.Ready, c.errorString())
        mc = c.createObject(tc, { recorder: rec })
    }
    function cleanup() { if (mc) mc.destroy(); mc = null }
    function open(s) { mc.wanted = true; Pxlabs.last("create-status").ok(s) }

    function test_asked_when_opened_and_nothing_sent() {
        compare(Pxlabs.calls.length, 0)
        open(st(null, { map: null, bag: null, sha256: null })); verify(mc.known); compare(mc.step, 0); verify(!mc.running)
        compare(Pxlabs.calls.filter(function(r) { return r.args[0] !== "create-status" }).length, 0)
    }
    function test_no_command_before_an_answer() {
        mc.create("b", "m"); mc.stop(); mc.accept(); mc.retry(); mc.startTest()
        compare(Pxlabs.calls.length, 0); compare(rec.started.length, 0)
    }
    function test_progress_and_end() {
        open(st("building", { progress: 0.42, eta_s: 200 }))
        verify(mc.running); verify(mc.stageText().indexOf("42 %") >= 0); verify(mc.stageText().indexOf("4 min") >= 0)
        mc.refresh(); Pxlabs.last("create-status").ok(st("needs_zones"))
        compare(mc.step, 3); verify(!mc.running); compare(rec.listed, 1)
    }
    function test_failed_job_is_a_status_and_can_be_tried_again() {
        mc.wanted = true; Pxlabs.last("create-status").fail(1, st("failed", { reason: "disk_full" }))
        verify(mc.known); verify(mc.stageText().indexOf("disk is full") >= 0); verify(mc.canRetry)
        mc.retry(); compare(Pxlabs.last("create").args, ["create", "bag1", "New"]); verify(!mc.canRetry)
        Pxlabs.last("create").ok(st("building")); verify(mc.running)
    }
    function test_lost_reply_is_never_a_result() {
        open(st("stopped")); mc.retry()
        Pxlabs.last("create").fail(4, "SSH error\nOUTCOME UNKNOWN")
        verify(mc.unsure); verify(!mc.canRetry); compare(mc.stage, "stopped")
        Pxlabs.last("create-status").ok(st("building")); verify(!mc.unsure); verify(mc.running)
    }
    function test_refusal_keeps_the_state() {
        open(st("stopped")); mc.retry()
        Pxlabs.last("create").fail(1, '{"ok":false,"error":"refused","reason":"map_exists"}')
        compare(mc.stage, "stopped"); verify(mc.feedbackError); verify(mc.feedback.indexOf("already used") >= 0)
    }
    function test_old_status_answer_after_a_command_is_ignored() {
        open(st("stopped")); mc.refresh(); const old = Pxlabs.last("create-status")
        mc.retry(); Pxlabs.last("create").ok(st("building"))
        old.ok(st("stopped")); compare(mc.stage, "building")
    }
    function test_one_drive_is_enough() {
        rec.mapView = { name: "New", sha256: "aa" }
        open(st("ready", { warning: "not_tested", weak_spots: [] }))
        compare(mc.step, 4); verify(mc.canAccept); verify(mc.canTest); verify(mc.warningText().indexOf("optional") >= 0)
        mc.startTest(); compare(rec.started, [["reloc_New_1", "test", "New"]])
        rec.canStart = false; mc.startTest(); compare(rec.started.length, 1)
        mc.refresh(); Pxlabs.last("create-status").ok(st("ready", { map: "a23456789012345678901234567890123456789x" }))
        verify(mc.testLabel().length <= 40)
    }
    function test_weak_spots_warn_but_never_block() {
        rec.mapView = { name: "New", sha256: "aa" }
        open(st("ready", { warning: "weak_recognition", weak_spots: [{ x: 1, y: 2, missed: 3, seen: 4 }, { x: null, y: 1 }, null],
                           tests: [{ bag: "t", passed: false, reason: "position_lost" }] }))
        compare(mc.weakSpots.length, 1); verify(mc.warningText().indexOf("1 spots") >= 0); verify(mc.canAccept); verify(!mc.canCheckAgain)
    }
    function test_check_again_after_a_broken_check() {
        open(st("ready", { tests: [{ bag: "t1", passed: true }, { bag: "t2", passed: false, reason: "check_died" }] }))
        mc.checkAgain(); mc.checkAgain(); compare(n("map-test"), 1); compare(Pxlabs.last("map-test").args, ["map-test", "t2", "New"])
        Pxlabs.last("map-test").ok(st("testing")); verify(mc.running); verify(!mc.canTest)
    }
    function test_check_not_started_is_said() {
        open(st("ready")); rec.testNotStarted("no_lidar"); verify(mc.feedbackError); verify(mc.feedback.indexOf("no lidar") >= 0)
    }
    function test_pass_rule() {
        mc.setRule(70); compare(n("pass-rule"), 0)
        mc.loadRule(); Pxlabs.last("pass-rule").ok('{"ok":true,"min_percent":80,"default":80,"min":50,"max":100}'); compare(mc.rule.min_percent, 80)
        mc.setRule(40); mc.setRule(101); mc.setRule(NaN); compare(n("pass-rule"), 1)
        mc.setRule(70); compare(Pxlabs.last("pass-rule").args, ["pass-rule", 70]); compare(mc.rule.min_percent, 80)
        Pxlabs.last("pass-rule").ok('{"ok":true,"min_percent":70,"default":80,"min":50,"max":100}'); compare(mc.rule.min_percent, 70)
        mc.setRule(60); Pxlabs.last("pass-rule").fail(4, "SSH error"); compare(mc.rule, null)
    }
    function test_accept_only_the_picture_on_the_screen() {
        open(st("ready")); mc.accept(); compare(n("accept"), 0)
        rec.mapView = { name: "New", sha256: "old" }; verify(!mc.canAccept)
        rec.mapView = { name: "Other", sha256: "aa" }; verify(!mc.canAccept)
        rec.mapView = { name: "New", sha256: "aa" }; verify(mc.canAccept)
        mc.accept(); mc.accept(); compare(n("accept"), 1)
        compare(JSON.parse(Pxlabs.last("accept").args[2]), { sha256: "aa" })
        Pxlabs.last("accept").ok(st("accepted")); compare(mc.step, 5); verify(!mc.canAccept)
    }
    function test_asked_again_when_a_recording_ends() {
        open(st(null)); const k = n("create-status")
        rec.recState = "recording"; compare(n("create-status"), k)
        rec.recState = "idle"; compare(n("create-status"), k + 1)
    }
    function test_old_answer_gives_no_button() {
        rec.mapView = { name: "New", sha256: "aa" }; open(st("ready")); verify(mc.canAccept)
        mc.refresh(); Pxlabs.last("create-status").fail(4, "SSH error"); verify(mc.canAccept)
        mc.refresh(); Pxlabs.last("create-status").fail(4, "SSH error"); verify(mc.stale); verify(!mc.canAccept); mc.accept(); compare(n("accept"), 0)
        mc.refresh(); Pxlabs.last("create-status").ok(st("ready")); verify(mc.canAccept)
    }
    QtObject {
        id: zn
        property string mapName: "New"; property string mapSha: "aa"; property string zonesId: ""
        property bool loaded: false; property bool loading: false; property bool dirty: false; property bool shaMismatch: false
        property var draft: null; property int reads: 0
        function reload() { reads++; loading = true }
    }
    function test_accept_names_the_areas_on_the_screen() {
        rec.mapView = { name: "New", sha256: "aa" }; zn.loaded = false; zn.loading = false; zn.reads = 0; mc.zones = zn
        open(st("ready")); tryCompare(zn, "reads", 1); verify(!mc.canAccept); verify(mc.acceptHint().length > 0)
        zn.loading = false; zn.loaded = true; verify(!mc.canAccept); zn.zonesId = "z1"; verify(mc.canAccept); compare(mc.acceptHint(), "")
        zn.dirty = true; verify(!mc.canAccept); zn.dirty = false
        zn.mapSha = "bb"; verify(!mc.canAccept); zn.mapSha = "aa"
        mc.accept(); compare(JSON.parse(Pxlabs.last("accept").args[2]), { sha256: "aa", zones_id: "z1" })
        Pxlabs.last("accept").fail(1, '{"ok":false,"error":"refused","reason":"zones_changed"}')
        compare(zn.reads, 2); verify(mc.feedbackError)
    }
    function test_free_name() {
        compare(mc.freeName("House"), "House_3"); compare(mc.freeName("Shed"), "Shed_2")
        verify(mc.freeName("a234567890123456789012345678901234567890").length <= 40)
    }
    function test_unknown_stage_is_shown() { open(st("polishing")); verify(mc.stageText().indexOf("polishing") >= 0) }
}
