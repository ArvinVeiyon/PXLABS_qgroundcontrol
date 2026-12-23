/****************************************************************************
 *
 * PXLABS G-Control: draws the live lidar scan, driven path and rover.
 *
 * robotFrame = false (Indoor view): odom frame, x right / y up, view follows
 *   the rover; path in blue, scan points in the world, rover triangle.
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

        // world (odom) -> screen, view centred on the rover
        function wx(x) { return cx + (x - ox) * k }
        function wy(y) { return cy - (y - oy) * k }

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
                const x0 = cx - ((ox * k) % step) - Math.ceil(cx / step) * step
                const y0 = cy + ((oy * k) % step) - Math.ceil(cy / step) * step
                ctx.beginPath()
                for (let x = x0; x < width; x += step) { ctx.moveTo(x, 0); ctx.lineTo(x, height) }
                for (let y = y0; y < height; y += step) { ctx.moveTo(0, y); ctx.lineTo(width, y) }
                ctx.stroke()
            }
        }

        // path (Indoor only)
        const path = live.path
        if (!robotFrame && path.length > 1) {
            ctx.strokeStyle = "#3A8DFF"
            ctx.lineWidth = 2
            ctx.beginPath()
            ctx.moveTo(wx(path[0].x), wy(path[0].y))
            for (let i = 1; i < path.length; ++i) ctx.lineTo(wx(path[i].x), wy(path[i].y))
            ctx.stroke()
        }

        // scan points: robot frame always; odom frame only with a fresh pose
        const scan = (robotFrame || (pose && live.poseFresh)) && live.fresh ? live.scan : []
        ctx.fillStyle = "#FF6A4A"
        const yaw = pose ? pose.yaw : 0
        const d = Math.max(2, k * 0.04)
        for (let i = 0; i < scan.length; ++i) {
            const p = scan[i]
            let sx, sy
            if (robotFrame) {
                // heading up: forward (+x) = up, left (+y) = screen left
                sx = cx - p.r * Math.sin(p.a) * k
                sy = cy - p.r * Math.cos(p.a) * k
            } else {
                sx = cx + p.r * Math.cos(yaw + p.a) * k
                sy = cy - p.r * Math.sin(yaw + p.a) * k
            }
            if (sx < -d || sy < -d || sx > width + d || sy > height + d) continue
            ctx.fillRect(sx - d / 2, sy - d / 2, d, d)
        }

        // rover triangle
        ctx.save()
        ctx.translate(cx, cy)
        ctx.rotate(robotFrame ? 0 : -yaw + Math.PI / 2)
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
