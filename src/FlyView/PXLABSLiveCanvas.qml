/****************************************************************************
 *
 * PXLABS G-Control: draws the live lidar scan, driven path and rover.
 *
 * robotFrame = false (Indoor view): odom frame, view follows the rover; path in
 *   blue, scan points in the world, rover triangle. headingUp (default) turns the
 *   world so the rover always points up; off = odom x right / y up.
 * robotFrame = true (Fly View mini window): rover at the centre, heading up;
 *   scan only.
 * Odometry drifts: this is a live picture, not the saved map.
 *
 ****************************************************************************/

import QtQuick

import QGroundControl

Canvas {
    id: _cv

    property var  live:       null
    property bool robotFrame: false
    property bool headingUp:  true          // Indoor view: rover arrow always points up (Vinoth 2026-12-24)
    property real pxPerM:     robotFrame ? Math.min(width, height) / 12 : 40
    property real gridStepM:  1.0

    renderStrategy: Canvas.Threaded

    Connections {
        target: _cv.live
        function onUpdated() { _cv.requestPaint() }
    }
    onWidthChanged:  requestPaint()
    onHeightChanged: requestPaint()
    onPxPerMChanged: requestPaint()
    onHeadingUpChanged: requestPaint()

    onPaint: {
        const ctx = getContext("2d")
        ctx.reset()
        ctx.fillStyle = "#0B0F16"
        ctx.fillRect(0, 0, width, height)
        if (!live) return
        const k = pxPerM
        const cx = width / 2, cy = height / 2
        const pose = live.pose
        const ox = pose ? pose.x : 0, oy = pose ? pose.y : 0

        const yaw = pose ? pose.yaw : 0
        // Odom view: turn the world by theta so the heading points up (0 = fixed odom view).
        const theta = (!robotFrame && headingUp) ? (Math.PI / 2 - yaw) : 0
        // world (odom) -> local layer coords around the rover (layer is rotated by theta)
        function lx(x) { return (x - ox) * k }
        function ly(y) { return -(y - oy) * k }

        // grid
        ctx.strokeStyle = "#16202E"
        ctx.lineWidth = 1
        const step = gridStepM * k
        if (step >= 8) {
            if (robotFrame) {
                ctx.beginPath()
                for (let r = step; r < Math.max(width, height); r += step) {
                    ctx.moveTo(cx + r, cy)
                    ctx.arc(cx, cy, r, 0, 2 * Math.PI)
                }
                ctx.stroke()
            } else {
                const half = Math.hypot(width, height) / 2      // covers the screen at any rotation
                const halfM = half / k, g = gridStepM
                ctx.save()
                ctx.translate(cx, cy)
                ctx.rotate(-theta)
                ctx.beginPath()
                for (let gx = Math.ceil((ox - halfM) / g) * g; gx <= ox + halfM; gx += g) {
                    ctx.moveTo(lx(gx), -half); ctx.lineTo(lx(gx), half)
                }
                for (let gy = Math.ceil((oy - halfM) / g) * g; gy <= oy + halfM; gy += g) {
                    ctx.moveTo(-half, ly(gy)); ctx.lineTo(half, ly(gy))
                }
                ctx.stroke()
                ctx.restore()
            }
        }

        // path (Indoor only)
        const path = live.path
        if (!robotFrame && path.length > 1) {
            ctx.save()
            ctx.translate(cx, cy)
            ctx.rotate(-theta)
            ctx.strokeStyle = "#3A8DFF"
            ctx.lineWidth = 2
            ctx.beginPath()
            ctx.moveTo(lx(path[0].x), ly(path[0].y))
            for (let i = 1; i < path.length; ++i) ctx.lineTo(lx(path[i].x), ly(path[i].y))
            ctx.stroke()
            ctx.restore()
        }

        // scan points: robot frame always; odom frame only with a fresh pose
        const scan = (robotFrame || (pose && live.poseFresh)) && live.fresh ? live.scan : []
        ctx.fillStyle = "#FF6A4A"
        const d = Math.max(2, k * 0.04)
        const ct = Math.cos(theta), st = Math.sin(theta)
        // Beam (lidar frame) -> rover frame via the lidar mount -> screen (PXLABSMapLive.project).
        // Bench 2026-12-23: the D500 is yawed -90 deg on the rover; raw angles drew the front
        // 90 deg anticlockwise of the arrow.
        for (let i = 0; i < scan.length; ++i) {
            const q = live.project(scan[i], yaw, robotFrame)
            const e = q.e * ct - q.n * st, n = q.e * st + q.n * ct   // view rotation (heading up)
            const sx = cx + e * k
            const sy = cy - n * k
            if (sx < -d || sy < -d || sx > width + d || sy > height + d) continue
            ctx.fillRect(sx - d / 2, sy - d / 2, d, d)
        }

        // rover triangle
        ctx.save()
        ctx.translate(cx, cy)
        ctx.rotate(robotFrame ? 0 : -yaw + Math.PI / 2 - theta)   // heading up -> 0 (points up)
        const s = Math.max(7, k * 0.25)
        ctx.fillStyle = pose && live.poseFresh ? "#7CFFB0" : "#607080"
        ctx.beginPath()
        ctx.moveTo(0, -s)
        ctx.lineTo(s * 0.6, s * 0.7)
        ctx.lineTo(-s * 0.6, s * 0.7)
        ctx.closePath()
        ctx.fill()
        ctx.restore()

        // scale bar
        ctx.fillStyle = "#8090A8"
        ctx.strokeStyle = "#8090A8"
        ctx.lineWidth = 2
        ctx.beginPath()
        ctx.moveTo(8, height - 10); ctx.lineTo(8 + k, height - 10)
        ctx.stroke()
        ctx.font = "10px sans-serif"
        ctx.fillText("1 m", 8, height - 14)
    }
}
