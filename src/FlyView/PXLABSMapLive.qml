/****************************************************************************
 *
 * PXLABS G-Control: live lidar + odom stream (companion R2, display only)
 *
 * Runs `pxlabs_cli companion map-live` in its own process (PXLABSStream, not
 * the command queue) while `wanted` is true; restarts it after a drop.
 * Line: {"t","pose":{x,y,yaw,frame:"odom"}|null,
 *        "scan":{angle_min,angle_inc,range_max,n,r_mm_b64}|null,"rec":bool}
 * Scan = /scan_lidar (D500, lidar_link ~ base_link, CCW from 0), downsampled by
 * the minimum of each beam pair; 0 = no return. Pose = wheel odometry (drifts;
 * NOT the map pose). Never publishes anything.
 *
 ****************************************************************************/

import QtQuick

import QGroundControl
import QGroundControl.PXLABS

Item {
    id: _live
    visible: false

    property bool   wanted:    false
    readonly property bool active: _stream !== null
    property var    pose:      null          // {x, y, yaw} in odom, or null when stale
    property var    scan:      []            // [{a, r}] beam angle (rad, LIDAR frame) and range (m)
    // Lidar mount on the rover (base_link -> lidar_link), so points can be drawn in the
    // rover frame. Default = ROZ-NAV2 TF read 2026-12-23: x 0.331, y 0.048 m, yaw -90 deg.
    // A "mount":{x,y,yaw} object in the stream's scan (if the companion adds one) overrides it.
    readonly property var defaultMount: ({ x: 0.331, y: 0.048, yaw: -Math.PI / 2 })
    property var    mount:     defaultMount

    // Rover footprint around base_link, metres. Terra measured 2026-12-24 (Vinoth): 719 x 405 mm incl.
    // bumper, 356 mm tall (687 mm mast up). base_link assumed at the body centre until the companion
    // reports the real offset: a "footprint":{front,rear,left,right[,pad]} in the scan overrides it.
    // pad = safety margin drawn as a dashed outline (decision pending: 30 or 50 mm).
    readonly property var defaultFootprint: ({ front: 0.3595, rear: 0.3595, left: 0.2025, right: 0.2025, pad: 0.05 })
    property var    footprint: defaultFootprint

    // Draws the rover to scale on a canvas already translated to base_link and rotated so the
    // rover's front points to screen up. k = screen px per metre; ok = pose valid (colour).
    function drawRover(ctx, k, ok) {
        const f = footprint || defaultFootprint
        const L = -f.left * k, R = f.right * k, T = -f.front * k, B = f.rear * k
        const col = ok ? "#7CFFB0" : "#607080"
        if (f.pad > 0) {                              // safety margin
            const p = f.pad * k
            ctx.strokeStyle = ok ? "rgba(124,255,176,0.45)" : "rgba(96,112,128,0.45)"
            ctx.lineWidth = 1
            ctx.setLineDash([4, 3])
            ctx.strokeRect(L - p, T - p, (R - L) + 2 * p, (B - T) + 2 * p)
            ctx.setLineDash([])
        }
        ctx.fillStyle = ok ? "rgba(124,255,176,0.18)" : "rgba(96,112,128,0.18)"
        ctx.fillRect(L, T, R - L, B - T)              // body, true size
        ctx.strokeStyle = col
        ctx.lineWidth = 1.5
        ctx.strokeRect(L, T, R - L, B - T)
        ctx.lineWidth = 3                              // bumper end = front
        ctx.beginPath(); ctx.moveTo(L, T); ctx.lineTo(R, T); ctx.stroke()
        // heading arrow, never smaller than 7 px so the rover stays visible when zoomed out
        const s = Math.max(7, Math.min(f.front, f.left) * k * 0.8)
        ctx.fillStyle = col
        ctx.beginPath()
        ctx.moveTo(0, -s); ctx.lineTo(s * 0.6, s * 0.7); ctx.lineTo(-s * 0.6, s * 0.7)
        ctx.closePath(); ctx.fill()
    }

    // One beam -> metres on screen around the rover: {e: right, n: up}.
    // robotFrame: heading up (mini window). Else odom frame, rotated by the pose yaw (Indoor view).
    function project(beam, yaw, robotFrame) {
        const m = mount || { x: 0, y: 0, yaw: 0 }
        const bx = m.x + beam.r * Math.cos(m.yaw + beam.a)   // rover frame: +x forward, +y left
        const by = m.y + beam.r * Math.sin(m.yaw + beam.a)
        if (robotFrame) return { e: -by, n: bx }
        const c = Math.cos(yaw), s = Math.sin(yaw)
        return { e: bx * c - by * s, n: bx * s + by * c }
    }
    property real   rangeMax:  25
    property var    path:      []            // [{x, y}] odom positions, thinned
    property bool   rec:       false
    property double lastMs:    0             // time of the last line with a valid scan
    property double poseMs:    0             // time of the last valid pose
    // Rover pose on a SAVED map (map frame), only when the companion is localised on that map.
    // Proposed contract addition 2026-12-24: "map_pose":{"map":name,"x","y","yaw"}. Absent = not localised.
    property var    mapPose:   null          // {map, x, y, yaw}
    property double mapPoseMs: 0
    readonly property bool mapPoseFresh: active && mapPose !== null && mapPoseMs > 0 && (_now - mapPoseMs) < 2000
    property string error:     ""
    property int    lines:     0
    readonly property bool fresh:     active && lastMs > 0 && (_now - lastMs) < 2000   // scan
    readonly property bool poseFresh: active && poseMs > 0 && (_now - poseMs) < 2000
    onFreshChanged: updated()          // repaint when data goes stale (Codex R2-4)
    onPoseFreshChanged: updated()
    onMapPoseFreshChanged: updated()

    signal updated()

    property var    _stream:   null
    property double _now:      Date.now()
    property int    _restartMs: 3000
    readonly property int _pathMax:  20000
    readonly property real _pathMinStep: 0.05

    function clearPath() { path = []; updated() }

    // char code -> 6-bit value, -1 = not base64. A table and charCodeAt() allocate nothing per character.
    readonly property var _b64rev: {
        const chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
        const t = []
        for (let c = 0; c < 128; ++c) t.push(-1)
        for (let i = 0; i < 64; ++i) t[chars.charCodeAt(i)] = i
        return t
    }
    // base64 -> bytes -> uint16 little-endian ranges (mm); at most n values.
    function _decode(b64, n) {
        const bytes = [], rev = _b64rev
        let acc = 0, bits = 0
        for (let i = 0; i < b64.length; ++i) {
            const code = b64.charCodeAt(i)
            const v = code < 128 ? rev[code] : -1
            if (v < 0) continue                  // '=' padding or whitespace
            acc = (acc << 6) | v
            bits += 6
            if (bits >= 8) { bits -= 8; bytes.push((acc >> bits) & 255) }
        }
        // Exactly 2 × n bytes, else invalid (Codex R3-6 / R4-5): caller sees a wrong length.
        if (bytes.length !== 2 * n) return []
        const out = []
        for (let j = 0; j < n; ++j) out.push(bytes[2 * j] | (bytes[2 * j + 1] << 8))
        return out
    }

    function _onLine(text) {
        let o
        try { o = JSON.parse(text) } catch (e) { return }
        if (!o || typeof o !== "object") return
        if (o.ok === false) { error = o.error ? String(o.error) : qsTr("live stream error"); return }
        lines++
        error = ""
        rec = o.rec === true
        if (o.pose && typeof o.pose.x === "number" && typeof o.pose.y === "number" && typeof o.pose.yaw === "number") {
            pose = { x: o.pose.x, y: o.pose.y, yaw: o.pose.yaw }
            poseMs = Date.now()
            const p = path
            const last = p.length ? p[p.length - 1] : null
            if (!last || Math.hypot(pose.x - last.x, pose.y - last.y) >= _pathMinStep) {
                p.push({ x: pose.x, y: pose.y })
                if (p.length > _pathMax) p.splice(0, p.length - _pathMax)
                path = p
            }
        } else {
            pose = null
        }
        const mp = o.map_pose
        if (mp && typeof mp.map === "string" && mp.map.length && typeof mp.x === "number" &&
                typeof mp.y === "number" && typeof mp.yaw === "number") {
            mapPose = { map: mp.map, x: mp.x, y: mp.y, yaw: mp.yaw }
            mapPoseMs = Date.now()
        } else {
            mapPose = null
        }
        const s = o.scan
        const mm = (s && typeof s.n === "number" && s.n > 0 && typeof s.angle_inc === "number" &&
                    typeof s.r_mm_b64 === "string") ? _decode(s.r_mm_b64, s.n) : null
        // A truncated scan (fewer ranges than n) is invalid and does not renew freshness (Codex R3-6).
        if (mm !== null && mm.length === s.n) {
            const pts = []
            const a0 = typeof s.angle_min === "number" ? s.angle_min : 0
            const rMax = typeof s.range_max === "number" ? s.range_max : 25, inc = s.angle_inc
            rangeMax = rMax
            for (let i = 0; i < mm.length; ++i) {
                if (mm[i] <= 0) continue
                const r = mm[i] / 1000
                if (r > rMax) continue
                pts.push({ a: a0 + i * inc, r: r })
            }
            scan = pts
            lastMs = Date.now()
            if (s.mount && typeof s.mount.x === "number" && typeof s.mount.y === "number" && typeof s.mount.yaw === "number")
                mount = { x: s.mount.x, y: s.mount.y, yaw: s.mount.yaw }
            const fp = s.footprint
            if (fp && ["front", "rear", "left", "right"].every(function(n) { return typeof fp[n] === "number" && fp[n] > 0 && fp[n] < 2 }))
                footprint = { front: fp.front, rear: fp.rear, left: fp.left, right: fp.right,
                              pad: typeof fp.pad === "number" && fp.pad >= 0 && fp.pad < 0.5 ? fp.pad : defaultFootprint.pad }
        } else {
            scan = []
        }
        updated()
    }

    function _start() {
        mount = defaultMount             // a new stream starts from the default mount (Codex R9)
        footprint = defaultFootprint
        if (_stream !== null || !wanted) return
        const st = Pxlabs.companion.mapLive()
        _stream = st
        st.line.connect(_live._onLine)
        st.finished.connect(function(code, err) {
            if (_live._stream !== st) return
            _live._stream = null
            _live.scan = []
            _live.pose = null
            _live.mapPose = null
            _live.updated()
            if (err && err.length) _live.error = err
            if (_live.wanted) restartTimer.restart()
        })
    }
    function _stop() {
        restartTimer.stop()
        if (_stream !== null) {
            const st = _stream
            _stream = null
            st.stop()
        }
        pose = null
        scan = []
        lastMs = 0
        poseMs = 0
        mapPose = null
        mapPoseMs = 0
        updated()
    }

    onWantedChanged: wanted ? _start() : _stop()
    Component.onDestruction: _stop()

    Timer { id: restartTimer; interval: _live._restartMs; onTriggered: _live._start() }
    Timer { interval: 500; repeat: true; running: _live.active; onTriggered: _live._now = Date.now() }
}
