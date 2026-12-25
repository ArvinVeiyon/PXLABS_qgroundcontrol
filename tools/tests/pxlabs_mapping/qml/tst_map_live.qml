// Tests for PXLABSMapLive (companion R2 NDJSON parsing and lifecycle).
import QtQuick
import QtTest
import QGroundControl.PXLABS

TestCase {
    id: tc
    name: "MapLive"
    when: windowShown
    property var live: null

    function init() {
        Pxlabs.reset()
        const c = Qt.createComponent("PXLABSMapLive.qml")
        verify(c.status === Component.Ready, c.errorString())
        live = c.createObject(tc, { _restartMs: 50, clockOffsetMax: 1e15 })     // a clock was compared; it sets no limit here
    }
    function cleanup() { if (live) live.destroy(); live = null }

    // 4 beams (uint16 LE mm): 1000, 0, 2000, 30000 -> 0 and > range_max dropped
    function b64(vals) {
        const A = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
        const by = []
        for (let i = 0; i < vals.length; ++i) by.push(vals[i] & 255, vals[i] >> 8)
        let out = ""
        for (let i = 0; i < by.length; i += 3) {
            const n = (by[i] << 16) | ((by[i + 1] || 0) << 8) | (by[i + 2] || 0)
            out += A[(n >> 18) & 63] + A[(n >> 12) & 63]
            out += i + 1 < by.length ? A[(n >> 6) & 63] : "="
            out += i + 2 < by.length ? A[n & 63] : "="
        }
        return out
    }
    function test_decoder_matches_real_line() {
        // first 8 beams of a real companion line: "AAAAAAAA1gDWANYA1wDZANoA"
        compare(live._decode("AAAAAAAA1gDWANYA1wDZANoA", 9), [0, 0, 0, 214, 214, 214, 215, 217, 218])   // checked with Python struct
    }
    function lineWith(pose, n) {
        return JSON.stringify({ t: 1, pose: pose, rec: true,
            scan: { angle_min: 0, angle_inc: Math.PI / 2, range_max: 25, n: n, r_mm_b64: b64([1000, 0, 2000, 30000]) } })
    }

    function test_starts_and_stops_with_wanted() {
        live.wanted = true
        compare(Pxlabs.streams.length, 1)
        verify(live.active)
        live.wanted = false
        verify(Pxlabs.streams[0].stopped)
        verify(!live.active)
    }
    function test_parses_scan_and_pose() {
        live.wanted = true
        Pxlabs.streams[0].line(lineWith({ x: 1, y: 2, yaw: 0.5, frame: "odom" }, 4))
        compare(live.scan.length, 2)
        compare(live.scan[0].r, 1.0)
        compare(live.scan[1].r, 2.0)
        fuzzyCompare(live.scan[1].a, Math.PI, 1e-6)
        compare(live.pose.x, 1)
        verify(live.fresh)
        verify(live.rec)
    }
    function test_n_mismatch_rejected() {      // was test_n_limits_beams; R4-5 makes it invalid
        live.wanted = true
        Pxlabs.streams[0].line(lineWith(null, 1))
        compare(live.scan.length, 0)
        verify(!live.fresh)
        compare(live.pose, null)
    }
    function test_path_thinned() {
        live.wanted = true
        const st = Pxlabs.streams[0]
        st.line(lineWith({ x: 0, y: 0, yaw: 0 }, 4))
        st.line(lineWith({ x: 0.01, y: 0, yaw: 0 }, 4))
        st.line(lineWith({ x: 0.2, y: 0, yaw: 0 }, 4))
        compare(live.path.length, 2)
    }
    function test_bad_line_ignored_error_line_shown() {
        live.wanted = true
        const st = Pxlabs.streams[0]
        st.line("not json")
        compare(live.lines, 0)
        st.line('{"ok":false,"error":"ROZ-NAV2 unreachable"}')
        compare(live.error, "ROZ-NAV2 unreachable")
    }
    function test_restarts_after_drop_while_wanted() {
        live.wanted = true
        Pxlabs.streams[0].end(3, "Stream ended (exit 3).")
        verify(!live.active)
        tryVerify(function() { return Pxlabs.streams.length === 2 }, 1000)
        verify(live.active)
    }
    function test_no_restart_after_not_wanted() {
        live.wanted = true
        live.wanted = false
        wait(150)
        compare(Pxlabs.streams.length, 1)
    }

    function test_R2_4_null_frames_do_not_refresh() {
        live.wanted = true
        Pxlabs.streams[0].line('{"t":1,"pose":null,"scan":null,"rec":false}')
        compare(live.lastMs, 0)
        verify(!live.fresh)
    }
    function test_R2_4_scan_without_pose() {
        live.wanted = true
        Pxlabs.streams[0].line(lineWith(null, 4))
        verify(live.fresh)
        verify(!live.poseFresh)
    }
    function test_R2_4_drop_clears_picture() {
        live.wanted = true
        Pxlabs.streams[0].line(lineWith({ x: 0, y: 0, yaw: 0 }, 4))
        Pxlabs.streams[0].end(4, "lost")
        compare(live.scan.length, 0)
        compare(live.pose, null)
    }

    function test_R3_6_truncated_scan_not_fresh() {
        live.wanted = true
        Pxlabs.streams[0].line(JSON.stringify({ t: 1, pose: null, rec: false,
            scan: { angle_min: 0, angle_inc: 0.1, range_max: 25, n: 252, r_mm_b64: b64([1000, 2000]) } }))
        compare(live.lastMs, 0)
        verify(!live.fresh)
        Pxlabs.streams[0].line(JSON.stringify({ t: 1, pose: null, rec: false,
            scan: { angle_min: 0, angle_inc: 0.1, range_max: 25, n: 3, r_mm_b64: "" } }))
        compare(live.lastMs, 0)
    }

    function test_R4_5_oversized_scan_not_fresh() {
        live.wanted = true
        Pxlabs.streams[0].line(JSON.stringify({ t: 1, pose: null, rec: false,
            scan: { angle_min: 0, angle_inc: 0.1, range_max: 25, n: 1, r_mm_b64: b64([1000, 2000]) } }))
        compare(live.lastMs, 0)
    }

    // ---- lidar mount (bench 2026-12-23, Codex R9) ----------------------------
    function near(a, b) { return Math.abs(a - b) < 1e-6 }
    function test_mount_default_is_rozn2_lidar() {
        compare(live.mount.x, 0.331); compare(live.mount.y, 0.048); compare(live.mount.yaw, -Math.PI / 2)
    }
    // An obstacle 1 m straight ahead of the LIDAR is seen at lidar angle +90 deg (yaw -90 mount).
    function test_front_beam_drawn_ahead_in_mini_window() {
        const q = live.project({ a: Math.PI / 2, r: 1 }, 0, true)
        verify(near(q.n, 1.331), "n " + q.n)          // up = ahead of the arrow
        verify(near(q.e, -0.048), "e " + q.e)         // lidar 4.8 cm left of centre -> screen left
    }
    function test_front_beam_ahead_of_arrow_odom_yaw0() {
        const q = live.project({ a: Math.PI / 2, r: 1 }, 0, false)   // arrow points right
        verify(near(q.e, 1.331) && near(q.n, 0.048), JSON.stringify(q))
    }
    function test_front_beam_ahead_of_arrow_odom_yaw90() {
        const q = live.project({ a: Math.PI / 2, r: 1 }, Math.PI / 2, false)   // arrow points up
        verify(near(q.n, 1.331) && near(q.e, -0.048), JSON.stringify(q))
    }
    function test_left_beam_drawn_left() {
        const q = live.project({ a: Math.PI, r: 1 }, 0, true)   // lidar +180 deg = rover left
        verify(q.e < -0.9 && near(q.n, 0.331), JSON.stringify(q))
    }
    function test_stream_mount_override_then_reconnect_resets() {
        live.wanted = true
        Pxlabs.streams[0].line(JSON.stringify({ t: 1, pose: null, rec: false,
            scan: { angle_min: 0, angle_inc: 0.1, range_max: 25, n: 2, r_mm_b64: b64([1000, 2000]),
                    mount: { x: 0.1, y: 0.2, yaw: 0 } } }))
        compare(live.mount.x, 0.1); compare(live.mount.y, 0.2); compare(live.mount.yaw, 0)
        live.wanted = false
        live.wanted = true                         // new stream without mount metadata
        compare(live.mount.yaw, -Math.PI / 2)
        compare(live.mount.x, 0.331)
    }

    // ---- footprint (Terra measured 2026-12-24) ---------------------------------
    function test_footprint_default_is_terra_size() {
        compare(live.footprint.front + live.footprint.rear, 0.719)
        compare(live.footprint.left + live.footprint.right, 0.405)
    }
    function test_stream_footprint_override_bad_ignored_reset() {
        live.wanted = true
        const st = Pxlabs.streams[Pxlabs.streams.length - 1]
        st.line(JSON.stringify({ t: 1, pose: null, rec: false,
            scan: { angle_min: 0, angle_inc: 0.1, range_max: 25, n: 1, r_mm_b64: b64([1000]),
                    footprint: { front: 0.45, rear: 0.27, left: 0.2, right: 0.2, pad: 0.03 } } }))
        compare(live.footprint.front, 0.45); compare(live.footprint.pad, 0.03)
        st.line(JSON.stringify({ t: 2, pose: null, rec: false,
            scan: { angle_min: 0, angle_inc: 0.1, range_max: 25, n: 1, r_mm_b64: b64([1000]),
                    footprint: { front: -1, rear: 0.27, left: 0.2, right: 0.2 } } }))
        compare(live.footprint.front, 0.45)          // invalid: previous kept
        live.wanted = false
        live.wanted = true
        compare(live.footprint.front, 0.3595)        // new stream: default again
    }

    // ---- position line (draft contract 2026-12-25) -------------------------------
    function pos(o, t) {
        const p = { source: "map", state: "valid", map: "house", reference_id: "aa", epoch: 1, x: 1.5, y: -2, yaw: 0.3,
                    fix_age_s: 0.5, xy_error_m: 0.05, drive_valid: true, reason: null }
        for (const k in o) p[k] = o[k]
        live.wanted = true
        Pxlabs.streams[Pxlabs.streams.length - 1].line(JSON.stringify({ t: t || 1, pose: null, scan: null, rec: false, position: p,
            loc: { phase: "valid", map: "house", sha256: "aa" } }))
    }
    function test_position_shown_only_on_the_exact_map() {
        pos({})
        compare(live.onMap("house", "aa", null).state, "matched")
        compare(live.onMap("house", "aa", null).pose.x, 1.5)
        compare(live.onMap("other", "aa", null).pose, null)      // another map
        compare(live.onMap("house", "bb", null).pose, null)      // same name, other version
        compare(live.onMap("house", "", null).pose, null)        // version unknown
        pos({ reference_id: null })
        compare(live.onMap("house", "aa", null).pose, null)
        pos({})
        compare(live.driveProblem("house", "aa", null), "")
        live.clockOffsetMax = NaN; verify(live.driveProblem("house", "aa", null).length > 0); live.clockOffsetMax = 1e15   // age unknown
        verify(live.driveProblem("house", "bb", null).length > 0)
        pos({ map: "" })
        compare(live.onMap("house", "aa", null).pose, null)      // no map name
    }
    function test_position_states() {
        ["finding", "invalid", "something_new"].forEach(function(st) {
            pos({ state: st })                                       // coordinates present, must not be drawn
            compare(live.onMap("house", "aa", null).pose, null, st)
            verify(live.onMap("house", "aa", null).problem.length > 0)
            verify(live.driveProblem("house", "aa", null).length > 0, st)
        })
        pos({ state: "estimated" })                                  // drive_valid true is not believed
        compare(live.onMap("house", "aa", null).state, "estimated")
        verify(live.driveProblem("house", "aa", null).length > 0)
        pos({ source: "gps" }); compare(live.onMap("house", "aa", null).pose, null)
        pos({ x: "1" });        compare(live.onMap("house", "aa", null).pose, null)
        pos({ source: "gps" }); verify(live.driveProblem("house", "aa", null).length > 0)
        pos({ source: "none", drive_valid: false }); verify(live.driveProblem("house", "aa", null).length > 0)
        pos({ drive_valid: false }); verify(live.driveProblem("house", "aa", null).length > 0)
    }
    function test_nav_status_never_confirms_a_position() {
        const nav = { status: { pose: { x: 9, y: 9, yaw: 0 } }, reasonText: function(r) { return r },
                      positionProblem: function(m) { return "" } }
        compare(live.onMap("house", "aa", nav).pose, null)           // no stream
        pos({ reference_id: "bb" })
        compare(live.onMap("house", "aa", nav).pose, null)           // wrong version
        Pxlabs.streams[Pxlabs.streams.length - 1].line(JSON.stringify({ t: 1, pose: null, scan: null, rec: false }))
        compare(live.position, null)
        compare(live.onMap("house", "aa", nav).pose, null)           // line without position: still nothing
        verify(live.driveProblem("house", "aa", nav).length > 0)
    }
    function test_error_line_clears_the_picture() {
        pos({})
        verify(live.positionFresh)
        Pxlabs.streams[Pxlabs.streams.length - 1].line('{"ok":false,"error":"boom"}')
        verify(!live.positionFresh)
        compare(live.scan.length, 0)
        compare(live.error, "boom")
    }
    function test_lines_of_a_stopped_stream_are_ignored() {
        pos({})
        const old = Pxlabs.streams[Pxlabs.streams.length - 1]
        live.wanted = false
        old.line(JSON.stringify({ t: 1, pose: { x: 5, y: 5, yaw: 0 }, scan: null, rec: true }))
        compare(live.pose, null)
        live.wanted = true
        old.line(JSON.stringify({ t: 1, pose: { x: 5, y: 5, yaw: 0 }, scan: null, rec: true }))
        compare(live.pose, null)
        verify(!live.rec)
    }
    function test_queued_old_lines_are_not_live() {
        live.wanted = true
        const s = Pxlabs.streams[Pxlabs.streams.length - 1]
        const p = { source: "map", state: "valid", map: "house", reference_id: "aa", epoch: 1, x: 1, y: 1, yaw: 0, drive_valid: true }
        const send = function(t) { s.line(JSON.stringify({ t: t, pose: null, scan: null, rec: false, position: p })) }
        send(1000)
        verify(live.positionFresh)
        send(990)                                                    // 10 s old
        verify(live.delayed)
        verify(!live.positionFresh)
        compare(live.onMap("house", "aa", null).pose, null)
        send(1000)                                                   // caught up
        verify(live.positionFresh)
    }
    function test_first_line_already_late() {
        live.clockOffsetMax = Date.now() - 1000 * 1000               // rover clock 1000 s = now
        pos({}, 990); verify(live.delayed && !live.positionFresh)
        pos({}, 1000); verify(live.positionFresh)
    }
    function test_connecting_is_not_an_alarm() {
        pos({ state: "invalid", reason: "not_synchronised" })
        verify(live.onMap("house", "aa", null).problem.indexOf("connecting") >= 0)
    }
    function test_silent_or_late_stream_is_opened_again() {
        live._restartMs = 50
        pos({})
        const n = Pxlabs.streams.length, old = Pxlabs.streams[n - 1]
        live._check()
        compare(Pxlabs.streams.length, n)
        live.silentMs = 20
        wait(60)
        live._check()
        verify(old.stopped)
        verify(!live.positionFresh)
        tryVerify(function() { return Pxlabs.streams.length === n + 1 }, 1000)
    }
    function test_start_needs_both_rover_states_to_agree() {
        pos({}); compare(live.driveProblem("house", "aa", null), "")
        pos({ epoch: undefined }); verify(live.driveProblem("house", "aa", null).length > 0)
        pos({ epoch: 1.5 });       verify(live.driveProblem("house", "aa", null).length > 0)
        pos({}); live.locMs = 0;   verify(live.driveProblem("house", "aa", null).length > 0)      // no service state
        pos({})
        const l = function(o) { const b = { phase: "valid", reason: "", waitingFor: [], trying: "", map: "house", sha: "aa", fits: [], auto: true }
                                for (const k in o) b[k] = o[k]; live.loc = b; return live.driveProblem("house", "aa", null) }
        compare(l({}), "")
        verify(l({ phase: "lost" }).length > 0)
        verify(l({ map: "other" }).length > 0)
        verify(l({ sha: "bb" }).length > 0)
        verify(l({ sha: "" }).length > 0)
    }
    function test_guess_is_read_or_ignored() {
        const g = { map: "house", x: 1, y: -2, yaw: 0.5 }
        compare(live._parseLoc({ phase: "searching", guess: g }).guess, g)
        for (const bad of [null, undefined, 3, {}, { map: "house", x: 1, y: 2 }, { map: "", x: 1, y: 2, yaw: 0 }, { map: "h", x: "1", y: 2, yaw: 0 }])
            compare(live._parseLoc({ phase: "searching", guess: bad }).guess, null)
    }
    function test_service_state_line() {
        live.wanted = true
        const s = Pxlabs.streams[Pxlabs.streams.length - 1]
        const send = function(l) { s.line(JSON.stringify({ t: 1, pose: null, scan: null, rec: false, position: null, loc: l })) }
        send({ phase: "waiting_sensors", reason: null, waiting_for: ["wheels", 3], trying: null, map: null, sha256: null, fits: [], auto: true })
        verify(live.locFresh)
        compare(live.loc.waitingFor, ["wheels"])
        compare(live.loc.map, "")
        send({ phase: 7 });  verify(!live.locFresh)
        send(undefined);     verify(!live.locFresh)                   // old companion
    }
    function test_pc_clock_set_back() {
        pos({})
        live.positionMs = Date.now() + 60000
        verify(!live.positionFresh)
    }
    function test_position_goes_stale() {
        pos({})
        verify(live.positionFresh)
        live.positionMs = Date.now() - 5000
        verify(!live.positionFresh)
        compare(live.onMap("house", "aa", null).pose, null)
    }
}
