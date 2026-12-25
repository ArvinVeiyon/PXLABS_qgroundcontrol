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
    function drawRover(ctx, k, ok, noMargin) {        // noMargin: PXLABSSafety draws the line
        const f = footprint || defaultFootprint
        const L = -f.left * k, R = f.right * k, T = -f.front * k, B = f.rear * k
        const col = ok ? "#7CFFB0" : "#607080"
        if (f.pad > 0 && !noMargin) {                              // safety margin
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
    // Fresh scan as points in the rover frame (u forward, v left), for the safety line.
    function scanPoints() {
        return fresh ? scan.map(function(b) { const q = project(b, 0, true); return { u: q.n, v: -q.e } }) : []
    }
    property real   rangeMax:  25
    property var    path:      []            // [{x, y}] odom positions, thinned
    property bool   rec:       false
    property double lastMs:    0             // time of the last line with a valid scan
    property double poseMs:    0             // time of the last valid pose
    // Rover position from the companion (DRAFT contract 2026-12-25, one line for map match and GPS):
    // "position":{source:map|gps|none, state:finding|valid|estimated|invalid, map, reference_id, epoch,
    //             x, y, yaw, fix_age_s, xy_error_m, drive_valid, reason}. Works without AutoNav.
    property var    position:   null
    property double positionMs: 0
    readonly property bool positionFresh: active && position !== null && _recent(positionMs)
    // Monotonic time: a change of the PC clock can neither renew nor age the data.
    function _recent(ms) { const age = _now - ms; return ms > 0 && age >= 0 && age < 2000 }

    // Where the rover is on the map (name, sha256) being shown: {state, pose, live, problem}.
    // state: matched | estimated | none. The pose is null unless it belongs to exactly that map.
    // Only a fresh position line counts. The AutoNav status has no map version (sha256), so it can never
    // confirm a position here (Codex 2026-12-25).
    function onMap(mapName, mapSha, nav) {
        const no = function(why) { return { state: "none", pose: null, live: false, problem: why } }
        if (!positionFresh)
            return no(!active ? qsTr("no live data from the rover")
                      : delayed ? qsTr("live data arrives late: waiting for fresh data")
                      : lastLineMs <= 0 ? qsTr("connecting to the rover")
                      : lines > 0 && _recent(lastLineMs) ? qsTr("live position is off on the rover")
                      : qsTr("no live data from the rover"))
        const p = position
        const reason = p.reason.length ? (nav ? nav.reasonText(p.reason) : p.reason) : ""
        if (p.reason === "not_synchronised") return no(qsTr("connecting to the rover"))   // first 2-3 s of a stream
        if (p.source === "gps") return no(qsTr("rover uses GPS now, not a saved map"))
        if (p.source !== "map") return no(reason || qsTr("position finding is off on the rover"))
        if (p.map !== mapName || !mapName) return no(qsTr("rover uses the map %1").arg(p.map || "?"))
        if (!p.ref.length || !mapSha) return no(qsTr("cannot confirm the map version: open the map again"))
        if (p.ref !== mapSha) return no(qsTr("rover uses another version of this map: open the map again"))
        if (p.state === "invalid") return no(reason || qsTr("position lost"))
        if (p.state !== "valid" && p.state !== "estimated") return no(reason || qsTr("finding position: wait, or drive a little in Manual"))
        if (!p.pose) return no(qsTr("no position in the live data"))
        return { state: p.state === "valid" ? "matched" : "estimated", pose: p.pose, live: true, problem: "" }
    }
    // Why AutoNav may not start on the map being shown; "" = confirmed. No evidence = blocked (Codex 2026-12-25).
    function driveProblem(mapName, mapSha, nav) {
        const m = onMap(mapName, mapSha, nav)
        if (m.state === "estimated") return qsTr("Position is only estimated: drive a little in Manual")
        if (m.state !== "matched") return qsTr("Rover position not confirmed: %1").arg(m.problem)
        // The service state comes from another file on the rover: both must agree (Codex 2026-12-25).
        // Missing evidence blocks, it never passes (Codex review 3).
        if (!locFresh) return qsTr("Rover position not confirmed: no state from the position service")
        if (loc.phase !== "valid" || loc.map !== mapName) return qsTr("Rover position not confirmed yet (%1)").arg(loc.phase)
        if (loc.sha !== mapSha) return qsTr("Rover position not confirmed: the position service does not name this map version")
        if (position.epoch < 0) return qsTr("Rover position not confirmed: the rover sends no position number")
        // Without a compared clock the first (possibly late) line would look new.
        if (isNaN(clockOffsetMax)) return qsTr("Age of the live position not known yet")
        return position.driveValid ? "" : qsTr("Rover does not allow AutoNav with this position yet")
    }
    readonly property int positionEpoch: positionFresh ? position.epoch : -1

    function _parsePosition(o) {
        const num = function(v) { return typeof v === "number" && isFinite(v) }
        if (!o || typeof o !== "object" || typeof o.source !== "string" || typeof o.state !== "string") return null
        const drawn = o.state === "valid" || o.state === "estimated"
        return { source: o.source, state: o.state, map: typeof o.map === "string" ? o.map : "",
                 ref: typeof o.reference_id === "string" ? o.reference_id : "",
                 epoch: Number.isInteger(o.epoch) && o.epoch >= 0 ? o.epoch : -1,
                 pose: drawn && num(o.x) && num(o.y) && num(o.yaw) ? { x: o.x, y: o.y, yaw: o.yaw } : null,
                 fixAge: num(o.fix_age_s) ? o.fix_age_s : -1, xyError: num(o.xy_error_m) ? o.xy_error_m : -1,
                 driveValid: o.drive_valid === true && o.state === "valid",
                 reason: typeof o.reason === "string" ? o.reason : "" }
    }
    // State of the rover's live position service, in every line (companion 2026-12-25): {phase, reason,
    // waiting_for[], trying, map, fits[], auto}. null = old companion, or no fresh line.
    property var    loc:       null
    property double locMs:     0
    readonly property bool locFresh: active && loc !== null && _recent(locMs)
    function _parseLoc(o) {
        if (!o || typeof o !== "object" || typeof o.phase !== "string" || !o.phase.length) return null
        const str = function(v) { return typeof v === "string" ? v : "" }
        const list = function(v) { return Array.isArray(v) ? v.filter(function(x) { return typeof x === "string" && x.length > 0 }) : [] }
        const num = function(v) { return typeof v === "number" && isFinite(v) }
        const g = o.guess
        const guess = g && typeof g === "object" && str(g.map).length && num(g.x) && num(g.y) && num(g.yaw)
                      ? { map: g.map, x: g.x, y: g.y, yaw: g.yaw } : null
        return { guess: guess, phase: o.phase, reason: str(o.reason), waitingFor: list(o.waiting_for), trying: str(o.trying),
                 map: str(o.map), sha: str(o.sha256), fits: list(o.fits), auto: o.auto === true,
                 startFrom: str(o.start_from) }
    }
    property string error:     ""
    property int    lines:     0
    readonly property bool fresh:     active && _recent(lastMs)   // scan
    readonly property bool poseFresh: active && _recent(poseMs)
    onFreshChanged: updated()          // repaint when data goes stale (Codex R2-4)
    onPoseFreshChanged: updated()
    onPositionFreshChanged: updated()

    signal updated()

    property var    _stream:   null
    property double _now:      Pxlabs.monoMs()
    property int    _restartMs: 3000
    // Late data: the rover's own time stamp must keep up with the PC clock. The two clocks are not compared
    // directly: the smallest difference seen in this stream is the reference (Codex 2026-12-25).
    property double clockOffsetMax: NaN          // from the driving status: shows also a first line that is already late
    property real   maxLagMs:   1500
    property int    silentMs:   8000         // no line for this long: connect again
    property int    firstLineMs: 25000       // the first line needs SSH login + ROS start
    property bool   delayed:    false
    property double lastLineMs: 0            // time of the last line of this stream
    property double _openMs:    0
    property double _lateMs:    0            // since when lines are late
    property double _minOffset: NaN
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
        if (o.ok === false) {               // never leave the previous picture standing
            error = o.error ? String(o.error) : qsTr("live stream error")
            _clear()
            updated()
            return
        }
        const now = Pxlabs.monoMs()
        lastLineMs = now
        _now = now
        lines++
        if (typeof o.t === "number" && isFinite(o.t)) {
            const offset = now - o.t * 1000
            if (isNaN(_minOffset) || offset < _minOffset) _minOffset = offset
            const base = isNaN(clockOffsetMax) ? _minOffset : Math.min(_minOffset, clockOffsetMax)
            delayed = offset - base > maxLagMs
        } else delayed = true               // age unknown: do not show it as live
        if (delayed) {
            if (_lateMs <= 0) _lateMs = now
            _clear()
            updated()
            return
        }
        _lateMs = 0
        error = ""
        rec = o.rec === true
        if (o.pose && typeof o.pose.x === "number" && typeof o.pose.y === "number" && typeof o.pose.yaw === "number") {
            pose = { x: o.pose.x, y: o.pose.y, yaw: o.pose.yaw }
            poseMs = now
            const p = path
            const last = p.length ? p[p.length - 1] : null
            if (!last || Math.hypot(pose.x - last.x, pose.y - last.y) >= _pathMinStep) {
                p.push({ x: pose.x, y: pose.y })
                if (p.length > _pathMax) p.splice(0, p.length - _pathMax)
                path = p
            }
        } else {
            pose = null
            poseMs = 0
        }
        // The same state again keeps the old object, so nothing is redrawn 5 times a second.
        const lo = _parseLoc(o.loc)
        if (JSON.stringify(lo) !== JSON.stringify(loc)) loc = lo
        locMs = lo !== null ? now : 0
        position = _parsePosition(o.position)
        positionMs = position !== null ? now : 0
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
            lastMs = now
            if (s.mount && typeof s.mount.x === "number" && typeof s.mount.y === "number" && typeof s.mount.yaw === "number")
                mount = { x: s.mount.x, y: s.mount.y, yaw: s.mount.yaw }
            const fp = s.footprint
            if (fp && ["front", "rear", "left", "right"].every(function(n) { return typeof fp[n] === "number" && fp[n] > 0 && fp[n] < 2 }))
                footprint = { front: fp.front, rear: fp.rear, left: fp.left, right: fp.right,
                              pad: typeof fp.pad === "number" && fp.pad >= 0 && fp.pad < 0.5 ? fp.pad : defaultFootprint.pad }
        } else {
            scan = []
            lastMs = 0
        }
        updated()
    }

    function _clear() {
        pose = null
        scan = []
        position = null
        loc = null
        locMs = 0
        lastMs = 0
        poseMs = 0
        positionMs = 0
    }
    // Before an operator action: judge the age of the data now, not at the last timer tick.
    function recheck() { _now = Pxlabs.monoMs() }
    // A stream that hangs, or stays late, is opened again. Display only: nothing on the rover restarts.
    function _check() {
        _now = Pxlabs.monoMs()
        if (_stream === null) return
        if (_now < _openMs || _now < lastLineMs) { _openMs = _now; lastLineMs = 0; _clear(); updated() }   // PC clock set back
        const silent = lastLineMs > 0 ? _now - lastLineMs > silentMs : _now - _openMs > firstLineMs
        if (!silent && !(_lateMs > 0 && _now - _lateMs > silentMs)) return
        _stop()
        error = qsTr("Live data stopped: connecting again.")
        if (wanted) restartTimer.restart()
    }

    function _start() {
        mount = defaultMount             // a new stream starts from the default mount (Codex R9)
        footprint = defaultFootprint
        if (_stream !== null || !wanted) return
        const st = Pxlabs.companion.mapLive()
        _stream = st
        _openMs = Pxlabs.monoMs()
        lastLineMs = 0
        _lateMs = 0
        _minOffset = NaN
        delayed = false
        path = []                       // the wheel odometry may have started again: never join two trails
        // A stopped stream can still deliver queued lines: only the current one counts.
        st.line.connect(function(text) { if (_live._stream === st) _live._onLine(text) })
        st.finished.connect(function(code, err) {
            if (_live._stream !== st) return
            _live._stream = null
            _live._clear()
            _live.rec = false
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
        _clear()
        rec = false
        updated()
    }

    onWantedChanged: wanted ? _start() : _stop()
    Component.onDestruction: _stop()

    Timer { id: restartTimer; interval: _live._restartMs; onTriggered: _live._start() }
    Timer { interval: 500; repeat: true; running: _live.active; onTriggered: _live._check() }
}
