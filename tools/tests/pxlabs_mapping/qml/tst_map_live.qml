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
        live = c.createObject(tc, { _restartMs: 50 })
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

    // ---- map_pose (proposed contract 2026-12-24) -------------------------------
    function test_map_pose_parsed_and_cleared() {
        live.wanted = true
        Pxlabs.streams[Pxlabs.streams.length - 1].line(JSON.stringify({ t: 1, pose: null, scan: null, rec: false,
            map_pose: { map: "house_map_v5", x: 1.5, y: -2, yaw: 0.3 } }))
        compare(live.mapPose.map, "house_map_v5"); compare(live.mapPose.x, 1.5)
        Pxlabs.streams[Pxlabs.streams.length - 1].line(JSON.stringify({ t: 2, pose: null, scan: null, rec: false }))
        compare(live.mapPose, null)
    }
    function test_map_pose_bad_ignored() {
        live.wanted = true
        Pxlabs.streams[Pxlabs.streams.length - 1].line(JSON.stringify({ t: 1, pose: null, scan: null, rec: false,
            map_pose: { map: "", x: 1, y: 2, yaw: 0 } }))
        compare(live.mapPose, null)
        Pxlabs.streams[Pxlabs.streams.length - 1].line(JSON.stringify({ t: 1, pose: null, scan: null, rec: false,
            map_pose: { map: "m", x: "1", y: 2, yaw: 0 } }))
        compare(live.mapPose, null)
    }
}
