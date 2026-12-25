/****************************************************************************
 *
 * PXLABS G-Control: safety line round the rover, and "too narrow here" at a place.
 *
 * The line has the shape of the rover's planning outline plus the safety distance the route planner keeps
 * (Terra: outline 0.345 / 0.385 / 0.225 m round base_link, distance 0.10 m; "safety_m" in nav-status overrides it).
 * Each side: green = clear, yellow = less than 10 cm outside the line, red = something is inside it.
 * Looked at: walls of the RAW saved map (never the clean picture), blocked areas, and the live lidar points.
 * INFORMATION ONLY: the rover decides by itself. The lidar sees one height only, so green is no promise.
 *
 ****************************************************************************/

import QtQuick

Item {
    id: _s

    property var  mapView: null              // {name, url, width, height, resolution, origin, sha256}
    property var  zones:   null              // PXLABSZones
    property var  nav:     null              // PXLABSNav: "safety_m" when the rover reports it
    readonly property var  outline: ({ front: 0.345, rear: 0.385, side: 0.225 })
    readonly property real _told: nav && nav.fresh && nav.status && typeof nav.status.safety_m === "number" ? nav.status.safety_m : -1
    readonly property bool fromRover: _told >= 0.01 && _told <= 0.5
    readonly property real pad: fromRover ? _told : 0.10
    readonly property real near: 0.10        // yellow band outside the line

    // ---- raw map: 0 free, 1 wall, 2 not mapped. "ready" only for exactly the map shown.
    property var    _grid: null
    property string _gridKey: ""
    readonly property string _key: mapView ? mapView.url + "|" + (mapView.sha256 || "") : ""
    readonly property bool   ready: _grid !== null && _gridKey === _key && _key !== ""
    property int maxPixels: 1000000
    property string _loaded: ""
    on_KeyChanged: _reload()
    Component.onCompleted: _reload()
    function _reload() {
        _grid = null; _gridKey = ""
        if (_key === "") return
        if (_loaded !== "") cv.unloadImage(_loaded)
        _loaded = mapView.url
        cv.loadImage(_loaded)
        cv.requestPaint()
    }
    Canvas {                                 // only reads the picture; stays transparent
        id: cv
        width:  _s.mapView ? Math.min(_s.mapView.width, 4000) : 1
        height: _s.mapView ? Math.min(_s.mapView.height, 4000) : 1
        renderStrategy: Canvas.Immediate
        onImageLoaded: requestPaint()
        onPaint: {
            const ctx = getContext("2d"), mv = _s.mapView
            if (!mv || _s.ready || !isImageLoaded(_s._loaded) || mv.width * mv.height > _s.maxPixels) return
            ctx.reset()
            ctx.drawImage(_s._loaded, 0, 0, mv.width, mv.height)
            const d = ctx.getImageData(0, 0, mv.width, mv.height).data, N = mv.width * mv.height, g = new Uint8Array(N)
            for (let i = 0, p = 0; i < N; ++i, p += 4) g[i] = d[p] < 100 ? 1 : d[p] > 230 ? 0 : 2
            ctx.clearRect(0, 0, mv.width, mv.height)
            _s._grid = g
            _s._gridKey = _s._key
        }
    }

    readonly property var _polys: zones && mapView && zones.mapName === mapView.name ? zones.zones.map(function(z) { return z.polygon }) : []
    // "Obstacle removed", as saved on the rover: walls of the map in it do not count; blocked areas and the lidar still do.
    readonly property var _gone: zones && mapView && zones.mapName === mapView.name && zones.cleared && zones.loaded && !zones.dirty && !zones.shaMismatch
                                 ? zones.cleared.map(function(z) { return z.polygon }) : []
    function _inZone(x, y) { return _inside(_polys, x, y) }
    function _inside(polys, x, y) {
        for (let k = 0; k < polys.length; ++k) {
            const q = polys[k]
            let c = false
            for (let i = 0, j = q.length - 1; i < q.length; j = i++)
                if ((q[i][1] > y) !== (q[j][1] > y) && x < (q[j][0] - q[i][0]) * (y - q[i][1]) / (q[j][1] - q[i][1]) + q[i][0]) c = !c
            if (c) return true
        }
        return false
    }
    // Centres of blocked cells within R metres, map metres.
    function _cells(x, y, R, unknownToo) {
        const mv = mapView, r = mv.resolution, out = []
        const ci = Math.floor((x - mv.origin[0]) / r), cj = Math.floor((y - mv.origin[1]) / r), n = Math.ceil(R / r)
        for (let j = cj - n; j <= cj + n; ++j)
            for (let i = ci - n; i <= ci + n; ++i) {
                const inside = i >= 0 && j >= 0 && i < mv.width && j < mv.height
                const v = inside ? _grid[(mv.height - 1 - j) * mv.width + i] : 2
                const X = mv.origin[0] + (i + 0.5) * r, Y = mv.origin[1] + (j + 0.5) * r
                if ((v === 1 && !(_gone.length && _inside(_gone, X, Y))) || (unknownToo && v === 2) || (_polys.length && _inZone(X, Y))) out.push([X, Y])
            }
        return out
    }
    // Distance of a point (rover frame: u forward, v left) from the outline, 0 = inside or on it.
    function _dist(u, v) {
        const o = outline
        return Math.hypot(Math.max(u - o.front, -o.rear - u, 0), Math.max(Math.abs(v) - o.side, 0))
    }
    // Which side(s) of the outline a point belongs to.
    function _side(u, v) {
        const o = outline, a = [[u - o.front, "front"], [-o.rear - u, "rear"], [v - o.side, "left"], [-v - o.side, "right"]]
        a.sort(function(p, q) { return q[0] - p[0] })
        return a[1][0] > 0 ? [a[0][1], a[1][1]] : [a[0][1]]      // past a corner: belongs to two sides
    }

    // Rover at pose {x, y, yaw}; scan = lidar beams projected by the caller to {u, v} rover frame, or [].
    // -> {level, sides: {front, rear, left, right}, hits: [[x, y]], where} ; level: clear | near | inside | unknown
    function check(pose, scan) {
        const res = { level: "unknown", sides: { front: "unknown", rear: "unknown", left: "unknown", right: "unknown" }, hits: [], where: "" }
        if (!ready || !pose) return res
        const c = Math.cos(pose.yaw), s = Math.sin(pose.yaw), half = mapView.resolution / 2, order = { clear: 0, near: 1, inside: 2 }
        const sides = { front: "clear", rear: "clear", left: "clear", right: "clear" }
        let su = 0, sv = 0, level = "clear"
        const corners = []
        const see = function(u, v, d, X, Y) {
            const l = d <= pad ? "inside" : d <= pad + near ? "near" : "clear"
            if (l === "clear") return
            const k = _side(u, v)
            if (k.length === 2) corners.push([k, l])
            else if (order[l] > order[sides[k[0]]]) sides[k[0]] = l
            if (order[l] > order[level]) level = l
            if (l === "inside") { res.hits.push([X, Y]); su += u; sv += v }
        }
        _cells(pose.x, pose.y, 0.45 + pad + near + mapView.resolution, false).forEach(function(p) {
            const dx = p[0] - pose.x, dy = p[1] - pose.y, u = c * dx + s * dy, v = -s * dx + c * dy
            see(u, v, Math.max(0, _dist(u, v) - half), p[0], p[1])
        })
        ;(scan || []).forEach(function(q) {
            const d = _dist(q.u, q.v)
            if (d > 0) see(q.u, q.v, d, pose.x + c * q.u - s * q.v, pose.y + s * q.u + c * q.v)   // inside the body = the rover itself
        })
        // A wall alongside runs on past the corner: it must not colour the front as well. Only when neither side shows it.
        corners.sort(function(p, q) { return order[q[1]] - order[p[1]] }).forEach(function(q) {
            if (order[sides[q[0][0]]] < order[q[1]] && order[sides[q[0][1]]] < order[q[1]]) sides[q[0][0]] = q[1]
        })
        res.level = level
        res.sides = sides
        if (res.hits.length) {
            const u = su / res.hits.length, v = sv / res.hits.length, o = outline
            const f = u > o.front * 0.4 ? qsTr("front") : u < -o.rear * 0.4 ? qsTr("rear") : ""
            const l = v > o.side * 0.4 ? qsTr("left") : v < -o.side * 0.4 ? qsTr("right") : ""
            res.where = f.length && l.length ? f + " " + l : f + l
        }
        return res
    }
    function hint(res) {
        if (!res || res.level !== "inside") return ""
        return (res.where.length ? qsTr("Something is inside the safety line, %1.").arg(res.where) : qsTr("Something is inside the safety line."))
             + " " + qsTr("AutoNav finds no path from here: move the rover a little away from it by hand.")
    }

    // Can the rover stand at this place, in any direction? "" = yes, or not known yet.
    function placeProblem(x, y) {
        if (!ready) return ""
        const mv = mapView, i = Math.floor((x - mv.origin[0]) / mv.resolution), j = Math.floor((y - mv.origin[1]) / mv.resolution)
        const v = i >= 0 && j >= 0 && i < mv.width && j < mv.height ? _grid[(mv.height - 1 - j) * mv.width + i] : 2
        if (v === 2) return qsTr("not mapped")
        if ((v === 1 && !_inside(_gone, x, y)) || _inZone(x, y)) return qsTr("on an obstacle")
        const cells = _cells(x, y, 0.45 + pad + mv.resolution, true), half = mv.resolution / 2, N = 36
        for (let k = 0; k < N; ++k) {
            const a = k * 2 * Math.PI / N, c = Math.cos(a), s = Math.sin(a)
            let ok = true
            for (let n = 0; n < cells.length && ok; ++n) {
                const dx = cells[n][0] - x, dy = cells[n][1] - y
                ok = _dist(c * dx + s * dy, -s * dx + c * dy) - half > pad
            }
            if (ok) return ""
        }
        return qsTr("too narrow here")
    }

    // Canvas already moved to base_link and turned so that the front is up (as for drawRover); k = px per metre.
    function drawLine(ctx, k, res) {
        const o = outline, L = -(o.side + pad) * k, R = -L, T = -(o.front + pad) * k, B = (o.rear + pad) * k
        const col = { clear: "#2ECC71", near: "#FFD040", inside: "#FF4040", unknown: "#8090A0" }
        const seg = function(level, x1, y1, x2, y2) {
            ctx.strokeStyle = col[level]
            ctx.lineWidth = level === "inside" ? 4 : 2
            ctx.beginPath(); ctx.moveTo(x1, y1); ctx.lineTo(x2, y2); ctx.stroke()
        }
        const s = res.sides
        seg(s.front, L, T, R, T); seg(s.rear, L, B, R, B); seg(s.left, L, T, L, B); seg(s.right, R, T, R, B)
    }
}
