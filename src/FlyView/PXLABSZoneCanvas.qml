/****************************************************************************
 *
 * PXLABS G-Control: draws the blocked areas (PXLABSZones) on a saved map.
 * Parent coordinates: map pixel (0,0) at (0,0), pxScale = screen px per map pixel.
 *
 ****************************************************************************/

import QtQuick

Canvas {
    id: _zc
    property var    mapView:  null
    property var    zones:    null           // PXLABSZones
    property string selected: ""
    property real   pxScale:  1

    renderStrategy: Canvas.Threaded
    onMapViewChanged:  requestPaint()
    onSelectedChanged: requestPaint()
    onPxScaleChanged:  requestPaint()
    onWidthChanged:    requestPaint()
    onHeightChanged:   requestPaint()
    onVisibleChanged:  requestPaint()
    Connections {
        target: _zc.zones
        function onZonesChanged()   { _zc.requestPaint() }
        function onClearedChanged() { _zc.requestPaint() }
        function onDraftChanged()   { _zc.requestPaint() }
        function onBadZoneChanged() { _zc.requestPaint() }
    }

    onPaint: {
        const ctx = getContext("2d")
        ctx.reset()
        const mv = mapView
        if (!mv || !zones || zones.mapName !== mv.name) return
        const sx = function(p) { return (p[0] - mv.origin[0]) / mv.resolution * pxScale }
        const sy = function(p) { return (mv.height - (p[1] - mv.origin[1]) / mv.resolution) * pxScale }
        const trace = function(poly) { ctx.beginPath(); poly.forEach(function(p, i) { if (i) ctx.lineTo(sx(p), sy(p)); else ctx.moveTo(sx(p), sy(p)) }) }
        ctx.font = "bold 11px sans-serif"
        ctx.textAlign = "center"
        ;(zones.cleared || []).forEach(function(z) {             // obstacle removed: dashed blue, under the blocked areas
            const sel = z.id === selected
            trace(z.polygon); ctx.closePath()
            ctx.fillStyle = "rgba(64,160,255,0.22)"; ctx.fill()
            ctx.strokeStyle = z.id === zones.badZone ? "#FFB020" : sel ? "#FFFFFF" : "#50A8FF"
            ctx.lineWidth = 2; ctx.setLineDash([4, 3]); ctx.stroke(); ctx.setLineDash([])
        })
        zones.zones.forEach(function(z) {
            const bad = z.id === zones.badZone, sel = z.id === selected
            trace(z.polygon); ctx.closePath()
            ctx.fillStyle = bad ? "rgba(255,176,32,0.45)" : "rgba(255,64,64,0.30)"
            ctx.fill()
            ctx.strokeStyle = bad ? "#FFB020" : sel ? "#FFFFFF" : "#FF5050"
            ctx.lineWidth = sel || bad ? 3 : 2
            ctx.stroke()
            let cx = 0, cy = 0
            z.polygon.forEach(function(p) { cx += sx(p); cy += sy(p) })
            ctx.fillStyle = "#FFFFFF"
            ctx.fillText(z.name, cx / z.polygon.length, cy / z.polygon.length)
        })
        const d = zones.draft
        if (d && d.length) {
            trace(d)
            ctx.strokeStyle = "#FFB020"; ctx.lineWidth = 2; ctx.setLineDash([6, 4]); ctx.stroke(); ctx.setLineDash([])
            ctx.fillStyle = "#FFB020"
            d.forEach(function(p, i) { ctx.beginPath(); ctx.arc(sx(p), sy(p), i === 0 ? 6 : 4, 0, 2 * Math.PI); ctx.fill() })
        }
    }
}
