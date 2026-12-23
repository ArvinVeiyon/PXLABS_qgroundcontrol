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
    property var    scan:      []            // [{a, r}] beam angle (rad, base frame) and range (m)
    property real   rangeMax:  25
    property var    path:      []            // [{x, y}] odom positions, thinned
    property bool   rec:       false
    property double lastMs:    0             // time of the last line with a valid scan
    property double poseMs:    0             // time of the last valid pose
    property string error:     ""
    property int    lines:     0
    readonly property bool fresh:     active && lastMs > 0 && (_now - lastMs) < 2000   // scan
    readonly property bool poseFresh: active && poseMs > 0 && (_now - poseMs) < 2000
    onFreshChanged: updated()          // repaint when data goes stale (Codex R2-4)
    onPoseFreshChanged: updated()

    signal updated()

    property var    _stream:   null
    property double _now:      Date.now()
    property int    _restartMs: 3000
    readonly property int _pathMax:  20000
    readonly property real _pathMinStep: 0.05

    function clearPath() { path = []; updated() }

    readonly property string _b64chars: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    // base64 -> bytes -> uint16 little-endian ranges (mm); at most n values.
    function _decode(b64, n) {
        const bytes = []
        let acc = 0, bits = 0
        for (let i = 0; i < b64.length; ++i) {
            const v = _b64chars.indexOf(b64.charAt(i))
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
        const s = o.scan
        const mm = (s && typeof s.n === "number" && s.n > 0 && typeof s.angle_inc === "number" &&
                    typeof s.r_mm_b64 === "string") ? _decode(s.r_mm_b64, s.n) : null
        // A truncated scan (fewer ranges than n) is invalid and does not renew freshness (Codex R3-6).
        if (mm !== null && mm.length === s.n) {
            const pts = []
            const a0 = typeof s.angle_min === "number" ? s.angle_min : 0
            rangeMax = typeof s.range_max === "number" ? s.range_max : 25
            for (let i = 0; i < mm.length; ++i) {
                if (mm[i] <= 0) continue
                const r = mm[i] / 1000
                if (r > rangeMax) continue
                pts.push({ a: a0 + i * s.angle_inc, r: r })
            }
            scan = pts
            lastMs = Date.now()
        } else {
            scan = []
        }
        updated()
    }

    function _start() {
        if (_stream !== null || !wanted) return
        const st = Pxlabs.companion.mapLive()
        _stream = st
        st.line.connect(_live._onLine)
        st.finished.connect(function(code, err) {
            if (_live._stream !== st) return
            _live._stream = null
            _live.scan = []
            _live.pose = null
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
        updated()
    }

    onWantedChanged: wanted ? _start() : _stop()
    Component.onDestruction: _stop()

    Timer { id: restartTimer; interval: _live._restartMs; onTriggered: _live._start() }
    Timer { interval: 500; repeat: true; running: _live.active; onTriggered: _live._now = Date.now() }
}
