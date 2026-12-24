/****************************************************************************
 *
 * PXLABS G-Control: saved map drawn as a clean floor plan.
 *
 * Input: the nav2 map PNG (occupied ≈ 0, free ≈ 254, unknown ≈ 205).
 * Output, drawn once per map at map resolution and scaled to this item:
 *   unknown → transparent (the view's dark background shows),
 *   floor   → soft blue, walls → white.
 * FILTERED DISPLAY: obstacles away from the floor may be hidden. Never judge clearance from it.
 * Clean-up (display only, the map file is untouched; checked offline on house_map_v5):
 *   1. morphological opening of free space: thin strips (lidar rays through doors) vanish,
 *   2. floor areas of a useful size are kept (≥ 2 % of the largest, ≥ 20 px); specks dropped,
 *   3. walls = occupied cells within 2 px of that floor (outside clutter dropped).
 *
 ****************************************************************************/

import QtQuick

Item {
    id: _root

    property var    mapView: null          // {name, url, width, height, ...}
    readonly property bool ready: _painted === _key && _key !== "" && fallback === ""
    // Non-empty when the clean view could not be made: callers show the raw map with this note.
    property string fallback: ""
    property int maxPixels: 1000000      // larger maps stay raw (UI would stall; Codex R11-3)

    property color  floorColor: "#22364F"
    property color  wallColor:  "#F2F6FB"
    property color  unknownColor: "transparent"   // set opaque to fully cover a raw image underneath

    readonly property string _key: mapView ? mapView.url + "|" + (mapView.sha256 || "") : ""
    property string _painted: ""
    property string _loaded:  ""

    on_KeyChanged: _reload()
    Component.onCompleted: _reload()

    function _reload() {
        _painted = ""
        fallback = ""
        cv.requestPaint()
        if (_key === "") return
        if (_loaded !== "") cv.unloadImage(_loaded)
        _loaded = mapView.url
        cv.loadImage(_loaded)
    }

    Canvas {
        id: cv
        width:  _root.mapView ? _root.mapView.width  : 1
        height: _root.mapView ? _root.mapView.height : 1
        transform: Scale {
            xScale: _root.mapView ? _root.width  / _root.mapView.width  : 1
            yScale: _root.mapView ? _root.height / _root.mapView.height : 1
        }
        smooth: true
        antialiasing: false
        renderStrategy: Canvas.Immediate

        onImageLoaded: requestPaint()
        Connections { target: _root; function onUnknownColorChanged() { cv.requestPaint() } }

        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            const mv = _root.mapView
            if (!mv || !isImageLoaded(_root._loaded)) return
            const w = mv.width, h = mv.height
            if (w * h > _root.maxPixels) {
                _root.fallback = qsTr("Map too large for the clean view: showing raw")
                _root._painted = _root._key
                return
            }
            ctx.drawImage(_root._loaded, 0, 0, w, h)
            const img = ctx.getImageData(0, 0, w, h)
            const d = img.data
            const N = w * h
            const occ = new Uint8Array(N), free = new Uint8Array(N)
            for (let i = 0, p = 0; i < N; ++i, p += 4) {
                const v = d[p]
                if (v < 100) occ[i] = 1
                else if (v > 230) free[i] = 1
            }
            // 8-neighbour helpers on 0/1 masks
            function count8(m, i, x, y) {
                let n = 0
                for (let dy = -1; dy <= 1; ++dy) {
                    const yy = y + dy
                    if (yy < 0 || yy >= h) continue
                    for (let dx = -1; dx <= 1; ++dx) {
                        if (!dx && !dy) continue
                        const xx = x + dx
                        if (xx >= 0 && xx < w && m[yy * w + xx]) n++
                    }
                }
                return n
            }
            function erode(m)  { const o = new Uint8Array(N); for (let y = 0; y < h; ++y) for (let x = 0; x < w; ++x) { const i = y * w + x; if (m[i] && count8(m, i, x, y) === 8) o[i] = 1 } return o }
            function dilate(m) { const o = new Uint8Array(N); for (let y = 0; y < h; ++y) for (let x = 0; x < w; ++x) { const i = y * w + x; if (m[i] || count8(m, i, x, y) > 0) o[i] = 1 } return o }
            // 1. opening of free space (walls count as solid support): strips < ~5 px (rays) vanish
            const fw = new Uint8Array(N)
            for (let i = 0; i < N; ++i) fw[i] = free[i] | occ[i]
            const core = erode(erode(fw))
            for (let i = 0; i < N; ++i) core[i] &= free[i]
            const opened = dilate(dilate(core))
            for (let i = 0; i < N; ++i) opened[i] &= free[i]
            // 2. keep the largest connected floor area (the explored rooms)
            const lab = new Int32Array(N).fill(-1), q = new Int32Array(N)
            let best = -1, bestN = 0, k = 0
            for (let s0 = 0; s0 < N; ++s0) {
                if (!opened[s0] || lab[s0] >= 0) continue
                let head = 0, tail = 0, n = 0
                q[tail++] = s0; lab[s0] = k
                while (head < tail) {
                    const c = q[head++]; n++
                    const cx = c % w, cy = (c - cx) / w
                    for (let dy = -1; dy <= 1; ++dy) {
                        const yy = cy + dy
                        if (yy < 0 || yy >= h) continue
                        for (let dx = -1; dx <= 1; ++dx) {
                            const xx = cx + dx
                            if (xx < 0 || xx >= w) continue
                            const t = yy * w + xx
                            if (opened[t] && lab[t] < 0) { lab[t] = k; q[tail++] = t }
                        }
                    }
                }
                if (n > bestN) { bestN = n; best = k }
                k++
            }
            if (best < 0) {                               // nothing survives: show raw (Codex R11-1)
                _root.fallback = qsTr("No floor area found: showing raw map")
                _root._painted = _root._key
                return
            }
            // Keep EVERY floor area of a useful size, not only the largest: a separate smaller
            // room must not vanish (Codex R11-2). Size of each label:
            const sizes = new Int32Array(k)
            for (let i = 0; i < N; ++i) if (lab[i] >= 0) sizes[lab[i]]++
            const minPx = Math.max(20, Math.round(bestN * 0.02))
            const floor = new Uint8Array(N)
            for (let i = 0; i < N; ++i) floor[i] = (lab[i] >= 0 && sizes[lab[i]] >= minPx) ? 1 : 0
            // 3. walls = occupied cells within 2 px of that floor (clutter elsewhere dropped)
            const near = dilate(dilate(floor))
            const fc = _root.floorColor, wc = _root.wallColor, uc = _root.unknownColor
            // Draw horizontal runs with fillRect. NEVER use createImageData() here: Qt 6.11.1 frees its
            // buffer from the JS memory counter without having added it. The counter goes below zero,
            // every JS allocation then runs a full garbage collection and the whole UI freezes
            // (2026-12-24, live lidar + saved map). Edits to a getImageData() result are ignored by Qt 6.11.
            ctx.clearRect(0, 0, w, h)
            if (uc.a > 0) { ctx.fillStyle = uc; ctx.fillRect(0, 0, w, h) }
            function runs(kind, color) {
                ctx.fillStyle = color
                for (let y = 0; y < h; ++y) {
                    let x0 = -1
                    for (let x = 0; x <= w; ++x) {
                        let hit = false
                        if (x < w) {
                            const i = y * w + x
                            const wall = occ[i] && near[i]
                            hit = kind === 1 ? !!wall : (!wall && !!floor[i])
                        }
                        if (hit) { if (x0 < 0) x0 = x }
                        else if (x0 >= 0) { ctx.fillRect(x0, y, x - x0, 1); x0 = -1 }
                    }
                }
            }
            runs(0, fc)
            runs(1, wc)
            _root._painted = _root._key
        }
    }
}
