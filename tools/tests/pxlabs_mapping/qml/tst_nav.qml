// Tests for PXLABSNav (AutoNav controller): keep-alive stream, preview -> send -> start, stop/cancel.
import QtQuick
import QtTest
import QGroundControl.PXLABS

TestCase {
    id: tc
    name: "Nav"
    when: windowShown
    property var nav: null

    function init() {
        Pxlabs.reset()
        const c = Qt.createComponent("PXLABSNav.qml")
        verify(c.status === Component.Ready, c.errorString())
        nav = c.createObject(tc, { _restartMs: 50, heartbeatMs: 50, livePositionEpoch: 1, shownMapSha: "aa" })
    }
    function cleanup() { if (nav) nav.destroy(); nav = null }

    function st(state, extra) {
        const o = { ok: true, state: state, reason: null, map: "m1", pos_source: "map", localised: true, pose: { x: 1, y: 2, yaw: 0 },
                    px4: { autonav: false, armed: false }, plan: null, plan_loaded: false, resumable: false, stop_seq: 3, age_s: 0 }
        for (const k in (extra || {})) o[k] = extra[k]
        return JSON.stringify(o)
    }
    function hbOf(line) { return String(line).split(":")[0] }
    function stream() { return Pxlabs.navStreams[Pxlabs.navStreams.length - 1] }
    // The rover echoes the newest beat id, then prints the status (nav-watch protocol).
    function feed(text, s) {
        s = s || stream()
        s.line(JSON.stringify({ hb: hbOf(s.sent[s.sent.length - 1]) }))
        s.line(text)
    }
    function connect(state, extra) {
        nav.wanted = true
        feed(st(state, extra))
    }
    function previewOk(key) {
        nav.previewGoto("m1", { x: 1, y: 2, place: "", name: "" })
        Pxlabs.last("nav-plan-preview").ok('{"ok":true,"frame":"map","length_m":3.2,"path":[[0,0],[1,2]],"reason":null}')
        verify(nav.previewOk(nav.gotoKey("m1", { x: 1, y: 2 })))
    }

    // ---- "Terra is on the floor" ----
    function br(state, reason, needs, id) { return { state: state, reason: reason || null, needs_floor: needs === true, plan_id: id || null } }
    function loaded(b, extra) { return Object.assign({ plan_loaded: true, plan: { kind: "goto", plan_id: "a", name: "P" }, bridge: b }, extra || {}) }
    function test_floor_old_rover_shows_nothing() {
        connect("loaded", { plan_loaded: true, plan: { kind: "goto", plan_id: "a" } })
        compare(nav.bridge, null); compare(nav.bridgeText, ""); compare(nav.floorPlan, "")
        nav.confirmFloor("a"); compare(Pxlabs.count("nav-floor"), 0)
    }
    function test_floor_word_is_for_the_plan_on_the_screen() {
        connect("loaded", loaded(br("off", "confirm_floor", true, "a")))
        compare(nav.floorPlan, "a"); compare(Pxlabs.count("nav-floor"), 0)                 // never by itself
        const why = nav.startBlockers().join("|"); verify(why.indexOf("on the floor") >= 0); verify(why.indexOf("Arm the rover") < 0)
        feed(st("loaded", loaded(br("off", "confirm_floor", true, "b"))))
        nav.confirmFloor("a"); compare(Pxlabs.count("nav-floor"), 0); verify(nav.feedbackError)
        nav.confirmFloor("b"); compare(JSON.parse(Pxlabs.last("nav-floor").args[1]), { plan_id: "b", on_floor: true })
        nav.confirmFloor("b"); compare(Pxlabs.count("nav-floor"), 1)                       // one at a time
        Pxlabs.last("nav-floor").ok('{"ok":true}'); verify(!nav.confirmingFloor); verify(!nav.bridgeReady)   // only the rover's state counts
        feed(st("loaded", loaded(br("getting_ready", "waiting_for_px4", false, "b")))); verify(nav.startBlockers().join("|").indexOf("do not arm yet") >= 0)
        feed(st("loaded", loaded(br("ready_to_arm", null, false, "b")))); verify(nav.bridgeReady); verify(nav.startBlockers().join("|").indexOf("Arm the rover") >= 0)
    }
    function test_floor_refused_lost_or_interrupted_is_not_confirmed() {
        connect("loaded", loaded(br("off", "confirm_floor", true, "a")))
        nav.confirmFloor("a"); Pxlabs.last("nav-floor").fail(1, '{"ok":false,"error":"refused","reason":"position_not_valid"}')
        verify(nav.feedbackError); verify(nav.feedback.indexOf("not confirmed") >= 0)
        nav.confirmFloor("a"); Pxlabs.last("nav-floor").fail(4, ""); verify(nav.feedback.indexOf("NOT confirmed") >= 0)
        nav.confirmFloor("a"); Pxlabs.last("nav-floor").cancelSilently(); tryVerify(function() { return !nav.confirmingFloor }, 1000); verify(nav.feedbackError)
        compare(Pxlabs.count("nav-floor"), 3)
    }
    function test_every_new_rover_word_has_a_text() {
        ["bridge_not_running", "gps_unknown", "wheel_speed_not_used", "floor_not_confirmed", "px4_unknown", "disarm_first", "unknown_space_open"].forEach(function(w) { verify(nav.reasonText(w) !== w, w) })
    }
    function test_floor_not_asked_while_armed_and_faults_are_red() {
        connect("loaded", loaded(br("off", "confirm_floor", true, "a"), { px4: { autonav: false, armed: true } }))
        compare(nav.floorPlan, ""); verify(nav.bridgeText.indexOf("Disarm first") >= 0)
        feed(st("loaded", loaded(br("off", "confirm_floor", true, "a")))); nav.armed = true; compare(nav.floorPlan, ""); nav.armed = false
        feed(st("idle", { bridge: br("off", "px4_silent") })); verify(nav.bridgeFault); verify(nav.bridgeText.indexOf("disarmed") >= 0)
        feed(st("idle", { bridge: br("off", "no_plan_loaded") })); verify(!nav.bridgeFault); compare(nav.bridgeText, "")
        feed(st("loaded", loaded(br("off", "gps_active")))); verify(nav.startBlockers().join("|").indexOf("Arm the rover") >= 0)
    }

    // ---- keep-alive stream ----
    function test_watch_runs_only_with_rover_and_beats() {
        compare(Pxlabs.navStreams.length, 0)
        nav.wanted = true
        compare(Pxlabs.navStreams.length, 1)
        wait(200)
        compare(stream().sent.length, 1)                 // ONE probe until a valid status arrives
        feed(st("idle"))
        tryVerify(function() { return stream().sent.length >= 3 }, 1000)
        nav.wanted = false
        verify(stream().stopped)
        verify(!nav.watchActive)
    }
    function test_watch_restarts_after_drop() {
        nav.wanted = true
        stream().end(4, "SSH error")
        verify(!nav.watchActive)
        tryCompare(Pxlabs.navStreams, "length", 2, 1000)
        verify(nav.watchActive)
    }
    function test_status_parse_and_stale() {
        nav.staleMs = 200
        connect("idle")
        verify(nav.fresh)
        compare(nav.navState, "idle")
        tryVerify(function() { return !nav.fresh }, 1000)   // no new line -> stale -> unknown
        compare(nav.navState, "unknown")
    }
    function test_manager_not_running() {
        nav.wanted = true
        feed('{"ok":false,"error":"nav manager not running (no spool)"}')
        verify(!nav.fresh)
        verify(nav.statusLine().indexOf("not running") >= 0)
        verify(nav.startBlockers().length > 0)
    }

    // ---- preview / send ----
    function test_preview_needed_before_send() {
        connect("idle")
        const k = nav.gotoKey("m1", { x: 1, y: 2 })
        verify(nav.sendBlockers(k, "goto").join(" ").indexOf("Preview") >= 0)
        previewOk()
        compare(nav.sendBlockers(k, "goto"), [])
        // another goal = another key: preview does not count
        verify(nav.sendBlockers(nav.gotoKey("m1", { x: 5, y: 2 }), "goto").length > 0)
    }
    function test_preview_no_path_reason() {
        connect("idle")
        nav.previewGoto("m1", { x: 1, y: 2, place: "", name: "" })
        Pxlabs.last("nav-plan-preview").ok('{"ok":true,"path":null,"reason":"GOAL_OCCUPIED"}')
        verify(!nav.previewOk(nav.gotoKey("m1", { x: 1, y: 2 })))
        verify(nav.feedback.indexOf("obstacle") >= 0)
    }
    function test_preview_body_place_vs_point() {
        connect("idle")
        nav.previewGoto("m1", { x: 1, y: 2, place: "p7", name: "Kitchen" })
        compare(JSON.parse(Pxlabs.last("nav-plan-preview").args[2]), { place: "p7" })
        nav.previewGoto("m1", { x: 1.5, y: -2, place: "", name: "" })
        compare(JSON.parse(Pxlabs.last("nav-plan-preview").args[2]), { goal: { x: 1.5, y: -2, yaw: null } })
    }
    function test_mission_preview_leg_by_leg() {
        connect("idle")
        const places = { a: { x: 0, y: 0 }, b: { x: 3, y: 0 }, c: { x: 3, y: 4 } }
        const m = { id: "m", name: "Tour", steps: [{ place: "a", wait_s: 0 }, { place: "b", wait_s: 5 }, { place: "c", wait_s: 0 }] }
        nav.previewMission("m1", m, function(id) { return places[id] })
        let r = Pxlabs.last("nav-plan-preview")
        compare(JSON.parse(r.args[2]), { place: "a" })                       // first leg from the rover
        r.ok('{"ok":true,"length_m":1,"path":[[0,0]]}')
        r = Pxlabs.last("nav-plan-preview")
        compare(JSON.parse(r.args[2]).start, { x: 0, y: 0, yaw: null })     // then from place a
        r.ok('{"ok":true,"length_m":3,"path":[[0,0],[3,0]]}')
        Pxlabs.last("nav-plan-preview").ok('{"ok":true,"length_m":4,"path":[[3,0],[3,4]]}')
        verify(nav.previewOk(nav.missionKey("m1", m)))
        compare(nav.preview.legs.length, 3)
        compare(nav.preview.length_m, 8)
    }
    function test_new_preview_discards_old_replies() {
        connect("idle")
        nav.previewGoto("m1", { x: 1, y: 2, place: "", name: "" })
        const old = Pxlabs.last("nav-plan-preview")
        nav.previewGoto("m1", { x: 9, y: 9, place: "", name: "" })
        old.ok('{"ok":true,"length_m":1,"path":[[0,0]]}')
        verify(!nav.previewOk(nav.gotoKey("m1", { x: 1, y: 2 })))
        verify(nav.previewing)
    }
    function test_send_disarmed_only_except_retarget() {
        connect("idle")
        previewOk()
        nav.armed = true
        const k = nav.gotoKey("m1", { x: 1, y: 2 })
        verify(nav.sendBlockers(k, "goto").join(" ").indexOf("DISARMED") >= 0)
        // re-target while a goto is running
        feed(st("running", { job: { kind: "goto", step: 0, steps: 1 }, plan_loaded: false }))
        compare(nav.sendBlockers(k, "goto"), [])
        // never re-target over a running mission
        feed(st("running", { job: { kind: "mission", step: 0, steps: 3 } }))
        verify(nav.sendBlockers(k, "goto").length > 0)
    }
    function test_send_goto_success_and_reject() {
        connect("idle")
        previewOk()
        nav.sendGoto("m1", { x: 1, y: 2, place: "", name: "" })
        const r = Pxlabs.last("nav-goto-load")
        compare(r.args[1], "m1")
        verify(nav.sending)
        r.ok('{"ok":true,"accepted":true,"steps":1,"status":' + st("loaded", { plan_loaded: true, plan: { kind: "goto" } }) + '}')
        verify(!nav.sending)
        compare(nav.navState, "loaded")
        compare(nav.sentKey, nav.gotoKey("m1", { x: 1, y: 2 }))
        nav.sendGoto("m1", { x: 1, y: 2, place: "", name: "" })
        Pxlabs.last("nav-goto-load").fail(1, '{"ok":false,"error":"rejected","reason":"GOAL_OCCUPIED"}')
        verify(nav.feedbackError)
    }
    function test_send_mission_body() {
        connect("idle")
        const m = { id: "m", name: "Tour", steps: [{ place: "a", wait_s: 0 }, { place: "b", wait_s: 5 }] }
        nav.previewMission("m1", m, function(id) { return { x: 0, y: 0 } })
        Pxlabs.last("nav-plan-preview").ok('{"ok":true,"length_m":1,"path":[[0,0]]}')
        Pxlabs.last("nav-plan-preview").ok('{"ok":true,"length_m":1,"path":[[0,0]]}')
        nav.sendMission("m1", m)
        compare(JSON.parse(Pxlabs.last("nav-mission-load").args[2]), { steps: [{ place: "a", wait_s: 0 }, { place: "b", wait_s: 5 }] })
    }

    // ---- start ----
    function test_start_only_when_rover_waits_for_start() {
        connect("loaded", { plan_loaded: true, plan: { kind: "goto", plan_id: "a" } })
        verify(nav.startBlockers().length > 0)
        nav.start(nav.startGuard())
        compare(Pxlabs.count("nav-start"), 0)                     // refused locally
        feed(st("waiting_start", { plan_loaded: true, plan: { kind: "goto", plan_id: "a" }, px4: { autonav: true, armed: true } }))
        compare(nav.startBlockers(), [])
        nav.start(nav.startGuard())
        compare(Pxlabs.count("nav-start"), 1)
        Pxlabs.last("nav-start").ok('{"ok":true,"retarget":false,"status":' + st("running", { job: { kind: "goto", step: 0, steps: 1 } }) + '}')
        verify(nav.driving)
    }
    function test_start_blocked_by_rover_refusal_hint() {
        connect("waiting_start", { plan_loaded: true, plan: { kind: "goto", start_refusal: "not_localised" } })
        verify(nav.startBlockers().join(" ").indexOf("not localised") >= 0)
    }
    function test_start_blocked_until_localised() {
        const ready = { plan_loaded: true, plan: { kind: "goto", plan_id: "a" }, px4: { autonav: true, armed: true } }
        connect("waiting_start", ready)
        const guard = nav.startGuard()
        compare(nav.startBlockers(), [])
        // A pose is still reported, but no accepted match: blocked, and a slide sends nothing.
        ready.localised = false
        feed(st("waiting_start", ready))
        verify(!nav.localised)
        verify(nav.startBlockers().join(" ").indexOf("not found on this map") >= 0)
        nav.start(guard)
        compare(Pxlabs.count("nav-start"), 0)
        // Old companion without the field: blocked as well.
        ready.localised = undefined
        feed(st("waiting_start", ready))
        verify(nav.startBlockers().join(" ").indexOf("update the companion") >= 0)
        nav.start(guard)
        compare(Pxlabs.count("nav-start"), 0)
        // Match back: Start is offered again.
        ready.localised = true
        feed(st("waiting_start", ready))
        compare(nav.startBlockers(), [])
    }
    function test_position_problem_says_why() {
        verify(nav.positionProblem("m1").length > 0)
        connect("idle")
        compare(nav.positionProblem("m1"), "")
        verify(nav.positionProblem("other").indexOf("m1") >= 0)
        const cases = { confirming: "confirming", no_match: "turn or move", position_jump: "jumped" }
        for (const k in cases) {
            feed(st("idle", { localised: false, loc_reason: k }))
            verify(nav.positionProblem("m1").indexOf(cases[k]) >= 0, k)
        }
        feed(st("idle", { pose: null }))
        verify(nav.positionProblem("m1").length > 0)
        // A setup fault blocks Start even when everything else is ready.
        feed(st("waiting_start", { plan_loaded: true, plan: { kind: "goto", plan_id: "a" }, setup_problem: "motion_permit_not_enforced" }))
        verify(nav.positionProblem("m1").indexOf("permit") >= 0)
        verify(nav.startBlockers().join(" ").indexOf("permit") >= 0)
        feed('{"ok":false,"error":"nav manager not running (no spool)"}')
        verify(nav.positionProblem("m1").indexOf("navigation not running") >= 0)
    }
    function test_blocked_area_refusals_have_text() {
        const codes = ["nogo_missing", "nogo_invalid", "nogo_wrong_map", "nogo_not_active", "in_nogo_zone", "goal_in_nogo_zone"]
        codes.forEach(function(c) { verify(nav.reasonText(c) !== c, c) })
        connect("waiting_start", { plan_loaded: true, plan: { kind: "goto", plan_id: "a" }, setup_problem: "nogo_not_active" })
        verify(nav.startBlockers().join(" ").indexOf("blocked areas not active") >= 0)
    }
    function test_position_reasons_have_text() {
        ["starting", "wrong_map_image", "map_image_changed", "not_synchronised", "nothing_selected", "wrong_reference", "no_report", "report_stale", "report_out_of_order", "no_pose",
         "no_odometry", "fix_too_old", "xy_error_too_high", "yaw_error_too_high"].forEach(function(c) { verify(nav.reasonText(c) !== c, c) })
    }
    function test_live_position_objection_blocks_start() {
        connect("waiting_start", { plan_loaded: true, plan: { kind: "goto", plan_id: "a" }, localised: true })
        nav.livePositionProblem = "only estimated"
        verify(nav.startBlockers().join(" ").indexOf("only estimated") >= 0)
        nav.livePositionProblem = ""
        verify(nav.startBlockers().join(" ").indexOf("only estimated") < 0)
    }
    function test_start_needs_the_shown_map_and_the_same_position_epoch() {
        connect("waiting_start", { plan_loaded: true, plan: { kind: "goto", plan_id: "a" } })
        nav.shownMap = "other"
        verify(nav.startBlockers().join(" ").indexOf("m1") >= 0)
        nav.shownMap = "m1"
        compare(nav.startBlockers(), [])
        nav.positionChanging = true;  verify(nav.startBlockers().length > 0)
        nav.positionChanging = false; compare(nav.startBlockers(), [])
        nav.livePositionEpoch = 4
        const g = nav.startGuard()
        nav.livePositionEpoch = 5                       // position interrupted during the slide
        nav.start(g)
        verify(!nav.starting)
        nav.shownMapSha = "aa"
        const g2 = nav.startGuard()
        nav.shownMapSha = "bb"                          // same name, new version during the slide
        nav.start(g2)
        verify(!nav.starting); compare(Pxlabs.count("nav-start"), 0)
        let asked = 0
        nav.recheckLive = function() { asked++; nav.livePositionProblem = "too old" }
        nav.start(nav.startGuard())
        compare(asked, 1); compare(Pxlabs.count("nav-start"), 0)
    }
    function test_start_needs_position_number_and_map_version() {
        connect("waiting_start", { plan_loaded: true, plan: { kind: "goto", plan_id: "a" } })
        compare(nav.startBlockers(), [])
        nav.livePositionEpoch = -1; verify(nav.startBlockers().length > 0)
        nav.livePositionEpoch = 1; nav.shownMapSha = ""; verify(nav.startBlockers().length > 0)
        nav.start(nav.startGuard()); compare(Pxlabs.count("nav-start"), 0)
    }
    function test_beat_names_the_newest_answer() {
        nav.wanted = true
        const s = stream(), first = hbOf(s.sent[0])
        compare(s.sent[0], first + ":")                              // first beat: nothing received yet
        s.line(st("idle", { hb: first }))
        nav._beat(); compare(s.sent[s.sent.length - 1], nav._beatId + ":" + first)
        s.line(st("idle", { hb: "999" })); nav._beat()               // a foreign id is never confirmed
        compare(s.sent[s.sent.length - 1].split(":")[1], first)
        nav.wanted = false; nav.wanted = true
        compare(stream().sent[0].split(":")[1], "")                  // new connection
    }
    function test_status_age_and_clock() {
        nav.wanted = true
        const s = stream(), t = Date.now() / 1000
        s.line(st("idle", { hb: hbOf(s.sent[0]), age_s: 2.9, stamp_utc: t - 2.9 }))
        verify(nav.fresh); verify(Math.abs(nav.clockOffsetMax) < 1000)
        // an old status, or one without an age, neither renews the keep-alive nor is acknowledged
        const before = nav._lastLineMs, ack = nav._ackId
        nav._beat(); s.line(st("idle", { hb: String(nav._beatId), age_s: 4 }))
        nav._beat(); s.line(st("idle", { hb: String(nav._beatId), age_s: null }))
        nav._beat(); s.line(JSON.stringify({ ok: false, error: "x", hb: String(nav._beatId) }))
        compare(nav._lastLineMs, before); compare(nav._ackId, ack); verify(!nav.fresh)
    }
    function test_stop_stays_when_another_vehicle_is_chosen() {
        connect("running", {}); verify(nav.showStop)
        nav.wanted = false; verify(nav.showStop); verify(nav.motionUnknown)
        nav.stop(); Pxlabs.last("nav-stop").fail(4, "OUTCOME UNKNOWN"); verify(nav.stopFailed); verify(nav.showStop)
        nav.stop(); Pxlabs.last("nav-stop").ok('{"ok":true,"stopped":true}'); verify(!nav.showStop)      // the rover confirmed
    }
    function test_status_order_and_split_echo() {
        connect("loaded", {})
        const s = Pxlabs.navStreams[Pxlabs.navStreams.length - 1]
        nav._beat(); const a = nav._beatId
        nav._beat(); const b = nav._beatId
        s.line(JSON.stringify({ hb: String(b), ok: true, age_s: 0, state: "running" }))
        s.line(JSON.stringify({ hb: String(a), ok: true, age_s: 0, state: "stopped" }))        // overtaken
        compare(nav.status.state, "running")
        nav._beat()
        s.line(JSON.stringify({ hb: String(nav._beatId) }))
        s.line("not json")
        s.line(JSON.stringify({ ok: true, age_s: 0, state: "stopped" }))                       // the echo is used up
        compare(nav.status.state, "running")
    }
    function test_start_unknown_outcome_warns() {
        connect("waiting_start", { plan_loaded: true, plan: { kind: "goto", plan_id: "a" } })
        nav.start(nav.startGuard())
        Pxlabs.last("nav-start").fail(4, "SSH error\nOUTCOME UNKNOWN: the companion did not answer.")
        verify(nav.outcomeUnknown)
        verify(nav.feedback.indexOf("MAY be driving") >= 0)
    }
    function test_continue_text_after_stop() {
        connect("waiting_start", { plan_loaded: true, resumable: true, plan: { kind: "mission", plan_id: "m" },
                                   job: { kind: "mission", plan_id: "m", step: 1, steps: 3, resume: "replan_to_goal" } })
        compare(nav.startBlockers(), [])
        nav.start(nav.startGuard())
        Pxlabs.last("nav-start").ok('{"ok":true,"resumed":true,"step":1}')
        verify(nav.feedback.indexOf("step 2") >= 0)
    }
    function test_stopped_needs_arm_and_autonav() {
        connect("stopped", { plan_loaded: true, resumable: true, plan: { kind: "goto" } })
        const why = nav.startBlockers().join(" ")
        verify(why.indexOf("Arm") >= 0 && why.indexOf("AutoNav") >= 0)
    }

    // ---- stop / cancel ----
    function test_stop_always_sent_even_without_status() {
        nav.wanted = true                       // no status line yet
        nav.stop()
        compare(Pxlabs.count("nav-stop"), 1)
        Pxlabs.last("nav-stop").ok('{"ok":true,"stopped":false,"reason":"no_active_job"}')
        verify(nav.feedback.indexOf("no active job") >= 0)
    }
    function test_stop_keeps_plan_cancel_drops() {
        connect("running", { job: { kind: "goto", step: 0, steps: 1 } })
        nav.stop()
        Pxlabs.last("nav-stop").ok('{"ok":true,"stopped":true,"step":0,"status":' + st("stopped", { resumable: true, plan_loaded: true, reason: "operator_stop" }) + '}')
        compare(nav.navState, "stopped")
        verify(nav.feedback.indexOf("Plan kept") >= 0)
        nav.sentKey = "x"
        nav.cancel()
        Pxlabs.last("nav-cancel").ok('{"ok":true,"was_active":true,"status":' + st("aborted", { reason: "cancelled" }) + '}')
        compare(nav.sentKey, "")
        compare(nav.navState, "aborted")
    }
    function test_stop_failure_points_to_rc() {
        connect("running")
        nav.stop()
        Pxlabs.last("nav-stop").fail(4, "OUTCOME UNKNOWN")
        verify(nav.feedbackError)
        verify(nav.feedback.indexOf("kill switch") >= 0)
    }
    function test_reason_and_state_texts() {
        compare(nav.reasonText("nav2_failed:105"), "Nav2 failed (105)")
        compare(nav.reasonText("operator_stop"), "Stop pressed")
        compare(nav.reasonText("brand_new_reason"), "brand_new_reason")
        compare(nav.stateText("running"), "DRIVING")
    }
    // ---- Codex R14 fixes ----
    function test_heartbeat_stops_when_stream_silent_and_reconnects() {
        nav.aliveMs = 200; nav.connectGraceMs = 300
        nav.wanted = true
        const first = stream()
        feed(st("idle"), first)
        tryVerify(function() { return first.sent.length >= 2 }, 1000)
        // stream goes silent: beats must stop and the stream is replaced
        tryVerify(function() { return first.stopped }, 2000)
        const n = first.sent.length
        wait(150)
        compare(first.sent.length, n)
        tryCompare(Pxlabs.navStreams, "length", 2, 1000)
    }
    function test_reply_snapshot_does_not_refresh() {
        nav.staleMs = 300
        connect("idle")
        previewOk()
        tryVerify(function() { return !nav.fresh }, 1000)
        nav.sendGoto("m1", { x: 1, y: 2, place: "", name: "" })   // blocked: no fresh status
        compare(Pxlabs.count("nav-goto-load"), 0)
    }
    function test_motion_unknown_after_driving_goes_stale() {
        nav.staleMs = 200
        connect("running", { job: { kind: "goto", step: 0, steps: 1 } })
        verify(nav.driving)
        tryVerify(function() { return nav.motionUnknown }, 1000)
        verify(nav.statusLine().indexOf("may still be moving") >= 0)
        feed(st("stopped", { resumable: true }))
        verify(!nav.motionUnknown)
    }
    function test_send_needs_manual_when_known() {
        connect("idle")
        previewOk()
        const k = nav.gotoKey("m1", { x: 1, y: 2 })
        nav.flightMode = "Hold"
        verify(nav.sendBlockers(k, "goto").join(" ").indexOf("Manual") >= 0)
        nav.flightMode = "Manual"
        compare(nav.sendBlockers(k, "goto"), [])
    }
    function test_start_blocked_while_sending() {
        connect("waiting_start", { plan_loaded: true, plan: { kind: "goto", plan_id: "a" } })
        previewOk()
        nav.armed = true
        feed(st("running", { job: { kind: "goto", plan_id: "a", step: 0, steps: 1 }, plan: { kind: "goto", plan_id: "b" }, plan_loaded: true }))
        nav.sendGoto("m1", { x: 1, y: 2, place: "", name: "" })   // re-target while running
        verify(nav.sending)
        verify(nav.startBlockers().join(" ").indexOf("Sending") >= 0)
    }
    function test_new_plan_over_kept_job() {
        connect("waiting_start", { plan_loaded: true, resumable: true, plan: { kind: "goto", plan_id: "b", name: "Door" },
                                   job: { kind: "goto", plan_id: "a", name: "Kitchen", step: 0, steps: 1 } })
        verify(nav.newPlanOverJob)
        compare(nav.roverPlanName, "Door")
    }
    function test_killed_preview_ends() {
        connect("idle")
        nav.previewGoto("m1", { x: 1, y: 2, place: "", name: "" })
        verify(nav.previewing)
        Pxlabs.last("nav-plan-preview").cancelSilently()
        tryVerify(function() { return !nav.previewing }, 500)
        verify(nav.feedback.indexOf("interrupted") >= 0)
    }
    function test_superseded_halt_reply_ignored() {
        connect("running")
        nav.stop()
        const first = Pxlabs.last("nav-stop")
        nav.cancel()
        const second = Pxlabs.last("nav-cancel")
        second.fail(4, "OUTCOME UNKNOWN")
        const fb = nav.feedback
        first.ok('{"ok":true,"stopped":true,"step":0}')
        compare(nav.feedback, fb)                 // older stop reply does not overwrite the newer failure
    }
    function test_stop_during_start_marks_unknown() {
        connect("waiting_start", { plan_loaded: true, plan: { kind: "goto", plan_id: "a" } })
        nav.start(nav.startGuard())
        nav.stop()
        verify(nav.outcomeUnknown)
        feed(st("stopped"))
        verify(!nav.outcomeUnknown)
    }
    function test_start_sends_guard() {
        connect("waiting_start", { plan_loaded: true, stop_seq: 7, plan: { kind: "goto", plan_id: "pl-9" } })
        nav.start(nav.startGuard())
        compare(JSON.parse(Pxlabs.last("nav-start").args[1]), { plan_id: "pl-9", stop_seq: 7, epoch: 1, sha256: "aa" })
    }
    function test_no_guard_no_start() {
        connect("waiting_start", { plan_loaded: true, stop_seq: undefined, plan: { kind: "goto", plan_id: "a" } })
        verify(nav.startBlockers().join(" ").indexOf("start guard") >= 0)
        connect("idle", { plan_loaded: false, plan: null }); verify(nav.startBlockers().join(" ").indexOf("start guard") < 0)   // nothing loaded: only that is said
        connect("waiting_start", { plan_loaded: true, plan: { kind: "goto" } })     // no plan_id
        verify(nav.startGuard() === null)
    }
    function test_guard_changed_during_slide() {
        connect("waiting_start", { plan_loaded: true, plan: { kind: "goto", plan_id: "a" } })
        const snap = nav.startGuard()
        feed(st("waiting_start", { plan_loaded: true, stop_seq: 4, plan: { kind: "goto", plan_id: "a" } }))   // a stop happened
        nav.start(snap)
        compare(Pxlabs.count("nav-start"), 0)
        verify(nav.feedback.indexOf("changed during the slide") >= 0)
        const snap2 = nav.startGuard()
        feed(st("waiting_start", { plan_loaded: true, stop_seq: 4, plan: { kind: "goto", plan_id: "b" } }))   // other plan
        nav.start(snap2)
        compare(Pxlabs.count("nav-start"), 0)
    }
    function test_possible_motion_latch() {
        nav.staleMs = 200
        connect("waiting_start", { plan_loaded: true, plan: { kind: "goto", plan_id: "a" } })
        nav.start(nav.startGuard())
        verify(nav.possibleMotion)                       // latched at dispatch
        tryVerify(function() { return nav.motionUnknown }, 1000)   // status lost before any report
        feed(st("stopped"))
        verify(nav.possibleMotion)                       // Start still unanswered: stays latched
        Pxlabs.last("nav-start").ok('{"ok":true}')
        wait(120)                                        // next beat goes out after the reply
        feed(st("stopped"))
        verify(!nav.possibleMotion)
    }
    function test_retarget_needs_new_plan_id() {
        connect("running", { plan_loaded: true, plan: { kind: "goto", plan_id: "a" }, job: { kind: "goto", plan_id: "a", step: 0, steps: 1 } })
        verify(nav.startBlockers().length > 0)            // same plan: no "NEW goal" start
        feed(st("running", { plan_loaded: true, plan: { kind: "goto", plan_id: "b" }, job: { kind: "goto", plan_id: "a", step: 0, steps: 1 } }))
        compare(nav.startBlockers(), [])
    }
    function test_status_needs_echo_of_recent_beat() {
        nav.wanted = true
        stream().line(st("idle"))                         // no echo: ignored
        verify(!nav.fresh)
        stream().line('{"hb":"999"}')                     // unknown beat id: ignored
        stream().line(st("idle"))
        verify(!nav.fresh)
        feed(st("idle"))
        verify(nav.fresh)
    }
    function test_delayed_status_is_not_fresh() {
        nav.aliveMs = 300
        connect("idle")
        const old = stream().sent[stream().sent.length - 1]
        wait(400)                                         // its beat is now older than aliveMs
        stream().line(JSON.stringify({ hb: old }))
        const before = nav.statusMs
        stream().line(st("running"))
        compare(nav.statusMs, before)                     // delayed sample ignored
        verify(!nav.driving)
    }
    function test_stop_shown_from_dispatch_and_presample_does_not_clear() {
        connect("waiting_start", { plan_loaded: true, plan: { kind: "goto", plan_id: "a" } })
        verify(!nav.showStop)
        nav.start(nav.startGuard())
        verify(nav.showStop)
        feed(st("waiting_start", { plan_loaded: true, plan: { kind: "goto", plan_id: "a" } }))   // sample before the reply
        verify(nav.possibleMotion)
        Pxlabs.last("nav-start").ok('{"ok":true,"retarget":false}')
        wait(120)
        feed(st("stopped"))                               // a poll after the reply: clears
        verify(!nav.possibleMotion)
    }
    function test_crash_after_start_is_unknown_and_keeps_stop() {
        connect("waiting_start", { plan_loaded: true, plan: { kind: "goto", plan_id: "a" } })
        nav.start(nav.startGuard())
        Pxlabs.last("nav-start").killed()
        verify(nav.outcomeUnknown)
        verify(nav.possibleMotion)
        verify(nav.showStop)
    }
    function test_refusal_keeps_earlier_motion_latch() {
        nav.staleMs = 200
        connect("running", { plan_loaded: true, plan: { kind: "goto", plan_id: "b" }, job: { kind: "goto", plan_id: "a", step: 0, steps: 1 } })
        verify(nav.possibleMotion)
        nav.start(nav.startGuard())                      // re-target
        tryVerify(function() { return !nav.fresh }, 1000)
        Pxlabs.last("nav-start").fail(1, '{"ok":false,"error":"refused","reason":"stale_start"}')
        verify(!nav.outcomeUnknown)                      // definite refusal
        verify(nav.possibleMotion)                       // first trip may still drive
        verify(nav.showStop)
    }
    function test_unparsed_failure_is_unknown() {
        connect("waiting_start", { plan_loaded: true, plan: { kind: "goto", plan_id: "a" } })
        nav.start(nav.startGuard())
        Pxlabs.last("nav-start").fail(1, "Traceback: something broke")
        verify(nav.outcomeUnknown)
    }
    function test_unresolved_start_settled_only_by_later_stop() {
        connect("waiting_start", { plan_loaded: true, stop_seq: 5, plan: { kind: "goto", plan_id: "a" } })
        nav.start(nav.startGuard())
        Pxlabs.last("nav-start").killed()
        compare(nav.unresolvedStopSeq, 5)
        wait(120)
        feed(st("waiting_start", { plan_loaded: true, stop_seq: 5, plan: { kind: "goto", plan_id: "a" } }))
        verify(nav.showStop)                             // unchanged sample does not settle it
        verify(nav.statusLine().indexOf("outcome unknown") >= 0)
        verify(nav.startBlockers().join(" ").indexOf("press STOP first") >= 0)   // no second Start with the same guard
        nav.stop()
        compare(Pxlabs.count("nav-stop"), 1)
        feed(st("waiting_start", { plan_loaded: true, stop_seq: 6, plan: { kind: "goto", plan_id: "a" } }))
        compare(nav.unresolvedStopSeq, null)             // counter changed: the late Start would be refused
        verify(!nav.possibleMotion)
    }
    function test_stop_seq_is_opaque_any_change_settles() {
        connect("waiting_start", { plan_loaded: true, stop_seq: 900, plan: { kind: "goto", plan_id: "a" } })
        nav.start(nav.startGuard())
        Pxlabs.last("nav-start").killed()
        wait(120)
        feed(st("waiting_start", { plan_loaded: true, stop_seq: 12, plan: { kind: "goto", plan_id: "a" } }))   // restart: smaller value
        compare(nav.unresolvedStopSeq, null)
    }
    function test_native_watch_line_with_hb_field() {
        nav.wanted = true
        const s0 = stream()
        const o = JSON.parse(st("idle")); o.hb = hbOf(s0.sent[s0.sent.length - 1])
        s0.line(JSON.stringify(o))
        verify(nav.fresh)
    }
    function test_sent_plan_id_from_load_reply() {
        connect("idle")
        previewOk()
        nav.sendGoto("m1", { x: 1, y: 2, place: "", name: "" })
        Pxlabs.last("nav-goto-load").ok('{"ok":true,"accepted":true,"plan_id":"p1-bba059b2","steps":1}')
        compare(nav.sentPlanId, "p1-bba059b2")
    }
}
