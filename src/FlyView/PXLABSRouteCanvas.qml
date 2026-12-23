/****************************************************************************
 *
 * PXLABS G-Control: draws a mission route (straight lines between its places,
 * numbered) on a saved map. Parent coordinates: map pixel (0,0) at (0,0),
 * pxScale = screen px per map pixel. Straight lines only show ORDER: the
 * rover's planner would choose the real path around obstacles.
 *
 ****************************************************************************/

import QtQuick

Canvas {
    id: _rc
    property var  mapView:  null
    property var  missions: null         // PXLABSMissions
    property var  mission:  null         // {steps:[{place, wait_s}]}
    property real pxScale:  1

    renderStrategy: Canvas.Threaded
    onMissionChanged: requestPaint()
    onPxScaleChanged: requestPaint()
    onMapViewChanged: requestPaint()
    onWidthChanged:   requestPaint()
    onHeightChanged:  requestPaint()
    Connections {
        target: _rc.missions && _rc.missions.places ? _rc.missions.places : null
        function onPlacesChanged() { _rc.requestPaint() }
    }

    onPaint: {
        const ctx = getContext("2d")
        ctx.reset()
        const mv = mapView, m = mission
        if (!mv || !m || !missions || m.steps.length === 0) return
        const pts = m.steps.map(function(s) {
            const p = missions.placeOf(s.place)
            if (!p) return null
            return { x: ((p.x - mv.origin[0]) / mv.resolution) * pxScale,
                     y: (mv.height - (p.y - mv.origin[1]) / mv.resolution) * pxScale, wait: s.wait_s }
        })
        // lines (dashed: order only, not the driven path)
        ctx.strokeStyle = "#FFB020"
        ctx.lineWidth = 2
        ctx.setLineDash([6, 4])
        ctx.beginPath()
        let prev = null
        for (let i = 0; i < pts.length; ++i) {
            const p = pts[i]
            if (!p) { prev = null; continue }
            if (prev) { ctx.moveTo(prev.x, prev.y); ctx.lineTo(p.x, p.y) }
            prev = p
        }
        ctx.stroke()
        ctx.setLineDash([])
        // step numbers
        ctx.font = "bold 11px sans-serif"
        ctx.textAlign = "center"
        ctx.textBaseline = "middle"
        for (let i = 0; i < pts.length; ++i) {
            const p = pts[i]
            if (!p) continue
            const bx = p.x - 14, by = p.y - 14
            ctx.fillStyle = "#FFB020"
            ctx.beginPath(); ctx.arc(bx, by, 8, 0, 2 * Math.PI); ctx.fill()
            ctx.fillStyle = "#0B0F16"
            ctx.fillText(String(i + 1), bx, by + 0.5)
        }
    }
}
