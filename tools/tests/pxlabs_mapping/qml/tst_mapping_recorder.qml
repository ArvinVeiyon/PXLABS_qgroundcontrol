// Fake-bus tests for PXLABSMappingRecorder (Codex RC7 Stage A findings 1-4, 6).
// Run: tools/tests/pxlabs_mapping/run_qml_tests.sh
import QtQuick
import QtTest
import QGroundControl.PXLABS

TestCase {
    id: tc
    name: "MappingRecorder"
    when: windowShown

    property var rec: null

    readonly property string idleJson:  '{"ok":true,"recording":false,"died":false,"dir":null,"last_dir":"/d/old","size_gb":null,"minutes":null,"free_gb":36.8,"topics":{},"dead":[],"expected_hz":{"/scan":31}}'
    readonly property string recJson:   '{"ok":true,"recording":true,"died":false,"dir":"/d/new","size_gb":3.2,"minutes":3.4,"free_gb":33.6,"topics":{"/scan":31.0},"dead":[],"expected_hz":{"/scan":31}}'
    readonly property string startJson: '{"ok":true,"recording":true,"dir":"/d/new","free_gb":36.8,"topics":{"/scan":31.0},"dead":[],"expected_hz":{"/scan":31}}'
    readonly property string diedJson:  '{"ok":false,"recording":false,"died":true,"dir":"/d/new","size_gb":2.0,"minutes":2.1,"free_gb":30,"topics":{},"dead":[],"expected_hz":{}}'

    function init() {
        Pxlabs.reset()
        const c = Qt.createComponent("PXLABSMappingRecorder.qml")
        verify(c.status === Component.Ready, c.errorString())
        rec = c.createObject(tc, { _discoveryMs: 0, _staleMs: 400, _pollRecMs: 100, _pollUnkMs: 150, _fullEveryMs: 100000 })
        verify(rec !== null)
    }
    function cleanup() { if (rec) rec.destroy(); rec = null }

    function toIdle()      { rec.refresh(true); Pxlabs.last("status").ok(idleJson); compare(rec.recState, "idle") }
    function toRecording() { toIdle(); rec.start("lab_1"); Pxlabs.last("start").ok(startJson); compare(rec.recState, "recording") }

    // ---- initial state ----------------------------------------------------
    function test_starts_unknown_start_disabled() {
        compare(rec.recState, "unknown")
        verify(!rec.canStart)
        verify(!rec.showChip)        // unknown with no evidence: no chip
    }
    function test_valid_idle_enables_start() {
        toIdle()
        verify(rec.canStart)
        verify(!rec.canStop)
    }

    // ---- finding 1: lost Start confirmation ------------------------------
    function test_start_reply_lost_goes_unknown_stop_available() {
        toIdle()
        rec.start("lab_1")
        Pxlabs.last("start").killed()            // SSH dropped / watchdog kill
        compare(rec.recState, "unknown")
        verify(rec.maybeRecording)
        verify(!rec.canStart)
        verify(rec.canStop)
        verify(rec.showChip)
        tryVerify(function() { const r = Pxlabs.last("status"); return r !== null && !r.complete }, 1000, "status re-check issued")
    }
    function test_start_exit4_ssh_unknown() {
        toIdle()
        rec.start("lab_1")
        Pxlabs.last("start").fail(4, "SSH error: timed out")
        compare(rec.recState, "unknown")
        verify(rec.canStop)
        verify(rec.feedback.indexOf("Companion not reachable") >= 0, rec.feedback)
    }
    function test_start_exit1_already_recording() {
        toIdle()
        rec.start("lab_1")
        Pxlabs.last("start").fail(1, '{"ok":false,"error":"already recording"}')
        compare(rec.recState, "unknown")
        verify(rec.feedback.indexOf("already recording") >= 0)
        tryVerify(function() { const r = Pxlabs.last("status"); return r && !r.complete }, 1000)
        Pxlabs.last("status").ok(recJson)
        compare(rec.recState, "recording")
    }
    function test_start_exit2_usage_stays_safe() {
        toIdle()
        rec.start("lab_1")
        Pxlabs.last("start").fail(2, "ERROR: map label must be 1-40 chars")
        verify(!rec.maybeRecording)
        verify(!rec.showChip)
    }
    function test_start_exit3_navunreachable_unknown() {
        toIdle()
        rec.start("lab_1")
        Pxlabs.last("start").fail(3, '{"ok":false,"error":"ROZ-NAV2 unreachable"}')
        compare(rec.recState, "unknown")
        verify(rec.feedback.indexOf("ROZ-NAV2") >= 0, rec.feedback)
    }
    function test_start_ok_without_dir_is_unclear() {
        toIdle()
        rec.start("lab_1")
        Pxlabs.last("start").ok('{"ok":true,"recording":true}')
        compare(rec.recState, "unknown")
    }

    // ---- finding 1: Stop ----------------------------------------------------
    function test_stop_lost_reply_keeps_stop_available() {
        toRecording()
        rec.stop()
        Pxlabs.last("stop").killed()
        compare(rec.recState, "unknown")
        verify(rec.canStop)
        verify(rec.showChip)
    }
    function test_stop_ok_only_is_not_saved() {
        toRecording()
        rec.stop()
        Pxlabs.last("stop").ok('{"ok":true}')
        compare(rec.recState, "unknown")
        verify(rec.feedback.indexOf("Saved") < 0, rec.feedback)
    }
    function test_stop_valid_saved() {
        toRecording()
        rec.stop()
        Pxlabs.last("stop").ok('{"ok":true,"recording":false,"was_recording":true,"dir":"/d/new","size_gb":12.8,"duration_s":790.2}')
        compare(rec.recState, "idle")
        verify(rec.feedback.indexOf("✓ Saved 12.8 GB, 13.2 min") === 0, rec.feedback)
        verify(!rec.showChip)
    }
    function test_stop_was_recording_missing_details() {
        toRecording()
        rec.stop()
        Pxlabs.last("stop").ok('{"ok":true,"recording":false,"was_recording":true}')
        compare(rec.recState, "idle")
        verify(rec.feedback.indexOf("✓ Saved") < 0, rec.feedback)
        verify(rec.feedbackError)
    }
    function test_stop_deduplicated() {
        toRecording()
        rec.stop()
        rec.stop()
        rec.stop()
        compare(Pxlabs.count("stop"), 1)
    }
    function test_stop_allowed_from_unknown() {
        rec.maybeRecording = true
        verify(rec.canStop)
        rec.stop()
        Pxlabs.last("stop").ok('{"ok":true,"recording":false,"was_recording":false,"died":false,"last_dir":"/d/x"}')
        compare(rec.recState, "idle")
    }

    // ---- finding 4: invalid replies / died ----------------------------------
    function test_status_empty_object_not_idle() {
        rec.refresh(true)
        Pxlabs.last("status").ok("{}")
        compare(rec.recState, "unknown")
        verify(rec.feedbackError)
    }
    function test_status_died_exit0() {
        toRecording()
        rec.refresh(false)
        Pxlabs.last("status").ok(diedJson)
        verify(rec.died)
        compare(rec.recState, "idle")
        verify(rec.instruction.indexOf("DIED") >= 0)
        verify(!rec.showChip)
    }
    function test_status_died_nonzero_exit() {
        toRecording()
        rec.refresh(false)
        Pxlabs.last("status").fail(1, diedJson)
        verify(rec.died)
        compare(rec.sizeGb, 2.0)
    }
    function test_stop_died_nonzero_exit() {
        toRecording()
        rec.stop()
        Pxlabs.last("stop").fail(1, '{"ok":false,"recording":false,"was_recording":false,"died":true,"last_dir":"/d/new"}')
        verify(rec.died)
        compare(rec.recState, "idle")
    }
    function test_list_invalid_keeps_previous_marked_stale() {
        rec.listMaps()
        Pxlabs.last("list").ok('{"ok":true,"maps":[{"name":"m1","reloc_check":null}]}')
        compare(rec.maps.length, 1)
        verify(!rec.mapsStale)
        rec.listMaps()
        Pxlabs.last("list").ok('garbage')
        compare(rec.maps.length, 1)
        verify(rec.mapsStale)
        rec.listMaps()
        Pxlabs.last("list").fail(3, "")
        compare(rec.maps.length, 1)
        verify(rec.mapsStale)
    }
    function test_list_not_duplicated() {
        rec.listMaps(); rec.listMaps()
        compare(Pxlabs.count("list"), 1)
    }

    // ---- finding 2: freshness, monitoring independent of UI -----------------
    function test_stale_recording_becomes_unknown_and_clears_rates() {
        toRecording()
        verify(Object.keys(rec.topics).length > 0)
        // No poll answers: evidence expires.
        tryVerify(function() { return rec.recState === "unknown" }, 2000)
        compare(Object.keys(rec.topics).length, 0)
        verify(rec.showChip)
        verify(rec.instruction.indexOf("may still be running") >= 0, rec.instruction)
    }
    function test_instruction_follows_state() {
        toRecording()
        verify(rec.instruction.indexOf("Recording") >= 0)
        rec.refresh(true)
        Pxlabs.last("status").ok(idleJson)
        verify(rec.instruction.indexOf("Recording") < 0, rec.instruction)
    }

    // ---- finding 3: single flight polling -----------------------------------
    function test_single_poll_in_flight() {
        toRecording()
        const before = Pxlabs.count("status")
        wait(450)                                     // several poll ticks
        compare(Pxlabs.count("status"), before + 1)   // one outstanding poll only
    }
    function test_silent_cancel_releases_poll() {
        toRecording()
        tryVerify(function() { const r = Pxlabs.last("status"); return r && !r.complete && r.background }, 1000)
        const n = Pxlabs.count("status")
        Pxlabs.last("status").cancelSilently()
        tryVerify(function() { return Pxlabs.count("status") > n }, 1000)
    }
    function test_poll_failure_while_recording_reports() {
        toRecording()
        tryVerify(function() { const r = Pxlabs.last("status"); return r && !r.complete }, 1000)
        Pxlabs.last("status").fail(4, "")
        verify(rec.feedback.indexOf("Companion not reachable") >= 0, rec.feedback)
    }

    // ---- companion R1 (--fast) and the R6.3 Stop fix -----------------------
    readonly property string fastRecJson: '{"ok":true,"recording":true,"died":false,"dir":"/d/new","size_gb":3.5,"minutes":3.6,"free_gb":33.3,"topics":null,"dead":null,"expected_hz":{"/scan":31}}'
    function test_background_polls_use_fast() {
        toRecording()
        tryVerify(function() { const r = Pxlabs.last("status"); return r && !r.complete }, 1000)
        compare(Pxlabs.last("status").args[1], "fast")
    }
    function test_fast_reply_keeps_recent_rates() {
        toRecording()
        rec.refresh(false, true)
        Pxlabs.last("status").ok(fastRecJson)
        compare(rec.recState, "recording")
        compare(rec.sizeGb, 3.5)
        verify(rec.topics["/scan"] === 31.0, "measured rates kept")
    }
    function test_fast_reply_drops_old_rates() {
        toRecording()
        rec._topicsMaxAgeMs = 0
        wait(5)
        rec.refresh(false, true)
        Pxlabs.last("status").ok(fastRecJson)
        compare(Object.keys(rec.topics).length, 0)
    }
    function test_full_status_every_period() {
        rec._fullEveryMs = 0
        toRecording()
        tryVerify(function() { const r = Pxlabs.last("status"); return r && !r.complete }, 1000)
        compare(Pxlabs.last("status").args[1], "full")
    }
    function test_stop_still_running_exit1_goes_back_to_recording() {
        toRecording()
        rec.stop()
        Pxlabs.last("stop").fail(1, '{"ok":false,"error":"recorder still running after stop"}')
        compare(rec.recState, "unknown")
        verify(rec.canStop)
        verify(rec.feedback.indexOf("still running") >= 0, rec.feedback)
        tryVerify(function() { const r = Pxlabs.last("status"); return r && !r.complete }, 1000)
        Pxlabs.last("status").ok(fastRecJson)
        compare(rec.recState, "recording")
    }
    function test_crash_exit1_empty_stdout_is_error() {
        rec.refresh(true)
        Pxlabs.last("status").fail(1, "")
        compare(rec.recState, "unknown")
        verify(rec.feedbackError)
    }

    // ---- Fly View mini window -------------------------------------------
    function test_hud_opens_on_start() {
        toIdle()
        verify(!rec.hudOpen)
        rec.start("lab_1")
        verify(rec.hudOpen)
    }
    function test_hud_opens_on_discovered_recording() {
        rec.refresh(false, true)
        Pxlabs.last("status").ok(recJson)
        verify(rec.hudOpen)
    }
    function test_hud_closed_by_user_stays_closed_after_stale() {
        toRecording()
        rec.hudOpen = false
        tryVerify(function() { return rec.recState === "unknown" }, 2000)
        tryVerify(function() { const r = Pxlabs.last("status"); return r && !r.complete }, 1000)
        Pxlabs.last("status").ok(recJson)
        compare(rec.recState, "recording")
        verify(!rec.hudOpen)
    }

    // ---- map build (R3) -------------------------------------------------
    function test_build_start_and_progress_and_done_refreshes_list() {
        toIdle()
        rec.startBuild("20261223_102407_map_x", "map_x")
        Pxlabs.last("build-start").ok('{"ok":true,"building":true,"map_name":"map_x","bag":"20261223_102407_map_x","bag_duration_s":74,"eta_s":284}')
        verify(rec.building)
        verify(rec.feedback.indexOf("about 5 min") >= 0, rec.feedback)
        tryVerify(function() { const r = Pxlabs.last("build-status"); return r && !r.complete }, 1000)
        Pxlabs.last("build-status").ok('{"ok":true,"building":true,"died":false,"stage":"playing","progress":0.5,"eta_s":120,"map_name":"map_x"}')
        compare(rec.build.progress, 0.5)
        rec.refreshBuild(true)
        tryVerify(function() { const r = Pxlabs.last("build-status"); return r && !r.complete }, 1000)
        Pxlabs.last("build-status").ok('{"ok":true,"building":false,"died":false,"stage":"done","progress":1,"eta_s":0,"map_name":"map_x","nodes":312,"result":"ok"}')
        verify(!rec.building)
        compare(rec.build.nodes, 312)
        compare(Pxlabs.count("list"), 1)
    }
    function test_build_refused_while_not_idle() {
        rec.startBuild("b", "m")                 // unknown state: refused locally
        compare(Pxlabs.count("build-start"), 0)
        toRecording()
        rec.startBuild("b", "m")
        compare(Pxlabs.count("build-start"), 0)
    }
    function test_build_refusal_exit1_message() {
        toIdle()
        rec.startBuild("b", "m")
        Pxlabs.last("build-start").fail(1, '{"ok":false,"error":"bag has no camera images"}')
        verify(rec.feedback.indexOf("camera images") >= 0, rec.feedback)
        verify(!rec.building)
    }
    function test_build_died_reported_on_failure_exit() {
        rec.refreshBuild(true)
        Pxlabs.last("build-status").fail(1, '{"ok":false,"building":false,"died":true,"stage":"died","map_name":"m"}')
        compare(rec.build.stage, "died")
        verify(!rec.building)
    }
    function test_build_status_invalid_ignored() {
        rec.refreshBuild(true)
        Pxlabs.last("build-status").ok('{"ok":true}')
        verify(!rec.buildKnown)
        verify(rec.feedbackError)
    }

    // ---- map viewer (R4) ------------------------------------------------
    function test_view_map_valid() {
        toIdle()
        rec.viewMap("house_map_v4")
        verify(rec.mapLoading)
        Pxlabs.getStreams[0].reply('{"ok":true,"sha256":"ab","width":83,"height":116,"resolution":0.05,"origin":[-1.76,-2.63,0],"local_png":"C:\\\\Users\\\\x\\\\maps\\\\ab\\\\house_map_v4.png"}', 0)
        verify(!rec.mapLoading)
        compare(rec.mapView.url, "file:///C:/Users/x/maps/ab/house_map_v4.png")
        compare(rec.mapView.width, 83)
    }
    function test_view_map_invalid_keeps_previous() {
        toIdle()
        rec.viewMap("a")
        Pxlabs.getStreams[0].reply('{"ok":true,"sha256":"ab","width":10,"height":10,"resolution":0.05,"origin":[0,0,0],"local_png":"/x/a.png"}', 0)
        rec.viewMap("b")
        Pxlabs.getStreams[1].reply('{"ok":true}', 0)
        compare(rec.mapView.name, "a")
        verify(rec.feedbackError)
    }
    function test_list_all_flag() {
        rec.listMaps(true)
        compare(Pxlabs.last("list").args[1], "all")
        Pxlabs.last("list").ok('{"ok":true,"maps":[{"name":"m","nodes":0,"registered":false}]}')
        rec.listMaps()
        compare(Pxlabs.last("list").args[1], "all")   // stays on until switched off
    }

    // ---- Codex round 2 regressions -----------------------------------------
    function test_R2_1_start_pending_blocks_view_build_allows_stop() {
        toIdle()
        rec.start("lab_1")
        compare(rec.recState, "unknown")
        verify(rec.canStop)
        verify(!rec.canStart)
        verify(!rec.canMapOps)
        rec.viewMap("m"); rec.startBuild("b", "m")
        compare(Pxlabs.getStreams.length, 0)
        compare(Pxlabs.count("build-start"), 0)
    }
    function test_R2_1_fresh_launch_blocks_view() {
        rec.viewMap("m")
        compare(Pxlabs.getStreams.length, 0)
    }
    function test_R2_1_start_blocked_during_export_and_build() {
        toIdle()
        rec.viewMap("m")
        verify(!rec.canStart)
        Pxlabs.getStreams[0].end(4, "lost")
        toIdle()
        rec.startBuild("b", "m")
        verify(!rec.canStart)
    }
    function test_R2_2_negative_status_after_lost_start_keeps_stop() {
        toIdle()
        rec.start("lab_1")
        Pxlabs.last("start").killed()
        tryVerify(function() { const r = Pxlabs.last("status"); return r && !r.complete }, 1000)
        Pxlabs.last("status").ok('{"ok":false,"recording":false,"died":false}')
        compare(rec.recState, "unknown")
        verify(rec.maybeRecording)
        verify(rec.canStop)
        verify(!rec.canStart)
    }
    function test_R2_2_start_success_with_died_is_death() {
        toIdle()
        rec.start("lab_1")
        Pxlabs.last("start").ok('{"ok":true,"recording":true,"died":true,"dir":"/d/x","size_gb":0.1}')
        verify(rec.died)
        compare(rec.recState, "idle")
    }
    function test_R2_3_idle_expires_for_start() {
        toIdle()
        verify(rec.canStart)
        tryVerify(function() { return !rec.canStart }, 2000)   // _staleMs = 400 in tests
        tryVerify(function() { return rec.recState === "unknown" }, 2000)
        verify(rec.canStop)                 // Codex R3-4: Stop available on expiry
        verify(!rec.showChip)               // but no REC chip without evidence
    }
    function test_R2_3_unknown_discovery_retries_after_failure() {
        rec.refresh(false, true)
        Pxlabs.last("status").fail(4, "")
        const n = Pxlabs.count("status")
        tryVerify(function() { return Pxlabs.count("status") > n }, 2000)
    }
    function test_R2_3_recovery_clears_comms_error() {
        rec.refresh(true)
        Pxlabs.last("status").fail(4, "")
        verify(rec.feedback.indexOf("Companion not reachable") >= 0)
        rec.refresh(true)
        Pxlabs.last("status").ok(idleJson)
        compare(rec.feedback, "")
    }
    function test_R2_3_old_death_does_not_mask_unknown() {
        rec.refresh(true)
        Pxlabs.last("status").ok(diedJson)
        verify(rec.died)
        rec.maybeRecording = true
        rec._toUnknown()
        verify(rec.instruction.indexOf("Status unknown") >= 0, rec.instruction)
    }
    function test_R2_4_null_rates_are_not_all_ok() {
        toIdle()
        rec.start("lab_1")
        Pxlabs.last("start").ok('{"ok":true,"recording":true,"dir":"/d","topics":{"/scan":null,"/odom":50},"dead":[],"expected_hz":{"/scan":31,"/odom":50}}')
        verify(!rec.sensorsAllOk)
        compare(rec.topicState("/scan"), "unmeasured")
        compare(rec.topicState("/odom"), "ok")
    }
    function test_R2_4_rates_expire_on_timer() {
        toRecording()
        rec._topicsMaxAgeMs = 50
        tryVerify(function() { return Object.keys(rec.topics).length === 0 }, 2000)
    }
    function test_R2_5_stop_build_empty_reply_is_unclear() {
        toIdle()
        rec.startBuild("b", "m")
        Pxlabs.last("build-start").ok('{"ok":true,"building":true,"map_name":"m"}')
        rec.stopBuild()
        Pxlabs.last("build-stop").ok("{}")
        verify(rec.feedback.indexOf("unclear") >= 0, rec.feedback)
    }
    function test_R2_5_lost_build_start_keeps_maybe_and_stop() {
        toIdle()
        rec.startBuild("b", "m")
        Pxlabs.last("build-start").killed()
        tryVerify(function() { const r = Pxlabs.last("build-status"); return r && !r.complete }, 1000)
        Pxlabs.last("build-status").fail(4, "")
        verify(rec.buildMaybe)
        verify(!rec.canStart)
        rec.stopBuild()
        compare(Pxlabs.count("build-stop"), 1)
    }
    function test_R2_5_build_refused_exit1_clears_maybe() {
        toIdle()
        rec.startBuild("b", "m")
        Pxlabs.last("build-start").fail(1, '{"ok":false,"error":"no such bag"}')
        verify(!rec.buildMaybe)
    }

    // ---- Codex round 3 regressions -----------------------------------------
    function test_R4_1_stop_during_start_is_submitted_at_once() {
        toIdle()
        rec.start("lab_1")
        rec.stop()
        compare(Pxlabs.count("stop"), 1)            // queued now; the bus orders it after Start
        verify(!rec.canStop)
        Pxlabs.last("start").ok(startJson)           // Start reply arrives first
        Pxlabs.last("stop").ok('{"ok":true,"recording":false,"was_recording":true,"dir":"/d/new","size_gb":1.0,"duration_s":60}')
        compare(rec.recState, "idle")
        compare(Pxlabs.count("stop"), 1)
    }
    function test_R3_2_status_issued_before_start_is_ignored() {
        toIdle()
        rec.refresh(true)
        const old = Pxlabs.last("status")
        rec._pollReq = null
        rec.start("lab_1")
        old.ok(idleJson)
        compare(rec.recState, "unknown")
        verify(rec.maybeRecording)
        verify(rec.canStop)
    }
    function test_R3_3_stop_died_with_save_fields_is_not_saved() {
        toRecording()
        rec.stop()
        Pxlabs.last("stop").ok('{"ok":true,"recording":false,"was_recording":true,"died":true,"dir":"/d/new","size_gb":2.0,"duration_s":120}')
        verify(rec.died)
        verify(rec.feedback.indexOf("Saved") < 0, rec.feedback)
        verify(rec.instruction.indexOf("Saved") < 0, rec.instruction)
        verify(rec.instruction.indexOf("Partial data may exist in /d/new") >= 0, rec.instruction)
        verify(rec.feedbackError)
    }
    function test_R3_5_build_status_before_start_is_ignored() {
        toIdle()
        rec.refreshBuild(true)
        const old = Pxlabs.last("build-status")
        rec._buildPollReq = null
        rec.startBuild("b", "m")
        old.ok('{"ok":true,"building":false,"died":false,"stage":null}')
        verify(rec.buildMaybe)
    }

    // ---- Codex round 4 regressions -----------------------------------------
    function test_R4_2_stuck_export_is_stopped_and_controls_recover() {
        toIdle()
        rec._getMaxMs = 300
        rec.viewMap("m")
        verify(rec.mapLoading)
        verify(!rec.canStart)
        tryVerify(function() { return !rec.mapLoading }, 3000)
        verify(Pxlabs.getStreams[0].stopped)
        verify(rec.feedback.indexOf("too long") >= 0, rec.feedback)
        Pxlabs.getStreams[0].reply('{"ok":true,"sha256":"ab","width":10,"height":10,"resolution":0.05,"origin":[0,0,0],"local_png":"/x/a.png"}', 0)
        compare(rec.mapView, null)                   // late reply from the killed export ignored
    }
    function test_R4_3_failed_negative_build_status_keeps_maybe() {
        toIdle()
        rec.startBuild("b", "m")
        Pxlabs.last("build-start").killed()
        tryVerify(function() { const r = Pxlabs.last("build-status"); return r && !r.complete }, 1000)
        Pxlabs.last("build-status").fail(1, '{"ok":false,"building":false,"died":false,"stage":null}')
        verify(rec.buildMaybe)
    }
    function test_R4_3_exit0_negative_build_status_keeps_maybe() {
        toIdle()
        rec.startBuild("b", "m")
        Pxlabs.last("build-start").killed()
        tryVerify(function() { const r = Pxlabs.last("build-status"); return r && !r.complete }, 1000)
        Pxlabs.last("build-status").ok('{"ok":false,"building":false,"died":false,"stage":null}')
        verify(rec.buildMaybe)
    }
    function test_R4_4_death_without_metadata_clears_old_values() {
        toRecording()
        rec.sizeGb = 3.3
        rec.refresh(true)
        Pxlabs.last("status").ok('{"ok":true,"recording":false,"died":true}')
        compare(rec.sizeGb, -1)
        compare(rec.dir, "")
        verify(rec.instruction.indexOf("3.3") < 0, rec.instruction)
    }

    // ---- Codex round 5 regressions -----------------------------------------
    function test_R5_1_recording_expires_while_stop_pending_then_success() {
        toRecording()
        rec.stop()
        verify(rec.stopping)
        tryVerify(function() { return rec.recState === "unknown" }, 2000)   // _staleMs = 400
        verify(rec.maybeRecording)
        verify(!rec.canStop)                        // pending Stop still deduplicates
        rec.stop()
        compare(Pxlabs.count("stop"), 1)
        Pxlabs.last("stop").ok('{"ok":true,"recording":false,"was_recording":true,"dir":"/d/new","size_gb":1.0,"duration_s":60}')
        compare(rec.recState, "idle")
    }
    function test_R5_1_recording_expires_while_stop_pending_then_timeout() {
        toRecording()
        rec.stop()
        tryVerify(function() { return rec.recState === "unknown" }, 2000)
        Pxlabs.last("stop").killed()
        compare(rec.recState, "unknown")
        verify(rec.maybeRecording)
        verify(rec.canStop)                         // Stop offered again after the timeout
    }
    function test_R5_2_poll_death_replaces_start_feedback() {
        toRecording()
        verify(!rec.feedbackError)
        rec.refresh(true)
        Pxlabs.last("status").ok('{"ok":true,"recording":false,"died":true,"dir":"/d/new"}')
        verify(rec.feedbackError)
        verify(rec.feedback.indexOf("died") >= 0, rec.feedback)
        verify(rec.feedback.indexOf("started") < 0, rec.feedback)
    }

    function test_bench_stop_reply_is_fresh_idle() {
        toRecording()
        rec._staleMs = 20000                            // real value for this test
        rec.lastGoodMs = Date.now() - 60000            // last status long ago (poll pre-empted by Stop)
        rec.stop()
        Pxlabs.last("stop").ok('{"ok":true,"recording":false,"was_recording":true,"dir":"/d/new","size_gb":0.3,"duration_s":24}')
        compare(rec.recState, "idle")
        wait(1300)                                      // one freshness tick
        compare(rec.recState, "idle")
        verify(rec.idleFresh)
    }

    function test_bench_show_all_during_running_list() {
        rec.listMaps()
        const first = Pxlabs.last("list")
        rec.listMaps(true)                              // ticked while the first List runs
        verify(rec.mapsAll)
        first.ok('{"ok":true,"maps":[]}')
        tryVerify(function() { return Pxlabs.count("list") === 2 }, 1000)
        compare(Pxlabs.last("list").args[1], "all")     // second List asks for all maps
    }

    function test_harness_lost_start_error_cleared_by_valid_status() {
        toIdle()
        rec.start("lab_1")
        Pxlabs.last("start").fail(4, "")
        verify(rec.feedback.indexOf("not reachable") >= 0, rec.feedback)
        tryVerify(function() { const r = Pxlabs.last("status"); return r && !r.complete }, 1000)
        Pxlabs.last("status").ok(recJson)
        compare(rec.recState, "recording")
        compare(rec.feedback, "")
    }
    function test_harness_refusal_message_kept() {
        toIdle()
        rec.start("lab_1")
        Pxlabs.last("start").fail(1, '{"ok":false,"error":"already recording"}')
        tryVerify(function() { const r = Pxlabs.last("status"); return r && !r.complete }, 1000)
        Pxlabs.last("status").ok(recJson)
        verify(rec.feedback.indexOf("already recording") >= 0, rec.feedback)
    }

    function test_R8_stop_refusal_after_lost_start_is_kept() {
        toIdle()
        rec.start("lab_1")
        Pxlabs.last("start").fail(4, "")
        rec.stop()
        Pxlabs.last("stop").fail(1, '{"ok":false,"error":"not recording"}')
        tryVerify(function() { const r = Pxlabs.last("status"); return r && !r.complete }, 1000)
        Pxlabs.last("status").ok(idleJson)
        verify(rec.feedback.indexOf("not recording") >= 0, rec.feedback)
    }
}
