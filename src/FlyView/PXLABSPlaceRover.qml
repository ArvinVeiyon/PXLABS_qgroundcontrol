/****************************************************************************
 *
 * PXLABS G-Control: "maybe here" marker and "the rover is here" on a saved map.
 *
 * Lies over a map view (needs mouse only while the operator sets the place). The view gives
 * the screen position of the map picture (ox, oy = its top left corner) and pxScale = screen
 * px per map pixel. All rules are in PXLABSLocator; the rover's lidar must agree before the
 * position is valid. Nothing here moves the rover.
 * The live lidar is drawn around the grey rover: on the right place its points lie on the walls.
 *
 ****************************************************************************/

import QtQuick
import QtQuick.Layouts

import QGroundControl
import QGroundControl.Controls

Item {
    id: _pr
    property var  locator: null
    property var  live:    null
    property var  mapView: null
    property bool originOk: true
    property real ox: 0
    property real oy: 0
    property real pxScale: 1

    readonly property bool _ready:   locator !== null && live !== null && mapView !== null && originOk && locator.mapName === mapView.name
    readonly property bool _placing: _ready && locator.placing
    readonly property var  _pose:    !_ready ? null : locator.placing ? locator.placed : locator.guess
    readonly property real _k:       mapView ? pxScale / mapView.resolution : 1      // screen px per metre

    function _mx(sx) { return (sx - ox) / _k + mapView.origin[0] }
    function _my(sy) { return mapView.origin[1] + mapView.height * mapView.resolution - (sy - oy) / _k }

    function _onMap(sx, sy) { return sx >= ox && sy >= oy && sx <= ox + mapView.width * pxScale && sy <= oy + mapView.height * pxScale }
    readonly property bool _poseSeen: {
        if (_pose === null || !mapView) return false
        const sx = ox + (_pose.x - mapView.origin[0]) * _k, sy = oy + mapView.height * pxScale - (_pose.y - mapView.origin[1]) * _k
        return _onMap(sx, sy) && sx >= 0 && sy >= 0 && sx <= width && sy <= height
    }
    property var _pressedGuess: null

    on_PoseChanged:  canvas.requestPaint()
    onOxChanged:     canvas.requestPaint()
    onOyChanged:     canvas.requestPaint()
    onPxScaleChanged: canvas.requestPaint()

    Canvas {
        id: canvas
        anchors.fill: parent
        visible: _pr._pose !== null
        onVisibleChanged: requestPaint()
        Connections {
            target: _pr.live
            function onUpdated() { if (canvas.visible) canvas.requestPaint() }
        }
        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            const p = _pr._pose, mv = _pr.mapView, k = _pr._k
            if (!p || !mv) return
            const rx = _pr.ox + (p.x - mv.origin[0]) * k
            const ry = _pr.oy + mv.height * _pr.pxScale - (p.y - mv.origin[1]) * k
            if (p.yaw !== null && _pr.live.fresh) {
                ctx.fillStyle = "#C0A060"
                const d = Math.max(2, k * 0.04), sc = _pr.live.scan
                for (let i = 0; i < sc.length; ++i) {
                    const q = _pr.live.project(sc[i], p.yaw, false)
                    ctx.fillRect(rx + q.e * k - d / 2, ry - q.n * k - d / 2, d, d)
                }
            }
            ctx.strokeStyle = "#A0A8B4"
            ctx.lineWidth = 2
            ctx.setLineDash([5, 4])
            ctx.beginPath(); ctx.arc(rx, ry, Math.max(22, k * 0.55), 0, 2 * Math.PI); ctx.stroke()
            ctx.setLineDash([])
            if (p.yaw === null) return
            ctx.save()
            ctx.translate(rx, ry)
            ctx.rotate(-p.yaw + Math.PI / 2)
            _pr.live.drawRover(ctx, k, false)
            ctx.restore()
        }
    }

    MouseArea {
        anchors.fill: parent
        enabled: _pr._placing
        cursorShape: Qt.CrossCursor
        preventStealing: true
        onPressed:         (m) => {
            if (!_pr._onMap(m.x, m.y)) { m.accepted = false; return }       // beside the map picture
            _pr.locator.placePress(_pr._mx(m.x), _pr._my(m.y), 20 / _pr._k)
        }
        onPositionChanged: (m) => { if (pressed) _pr.locator.placeDrag(_pr._mx(m.x), _pr._my(m.y), 12 / _pr._k) }
    }

    Rectangle {
        visible: _pr._ready && (_pr.locator.guess !== null || _pr.locator.canPlace || _pr.locator.placing)
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: ScreenTools.defaultFontPixelHeight * 2 }
        width: Math.min(parent.width, Math.max(ScreenTools.defaultFontPixelWidth * 62,
                                               buttons.implicitWidth + ScreenTools.defaultFontPixelWidth * 4))
        height: card.implicitHeight + ScreenTools.defaultFontPixelWidth * 2
        radius: 6
        color: "#F0101826"; border.color: "#A0A8B4"
        MouseArea { anchors.fill: parent }          // a click on the card is not a click on the map
        ColumnLayout {
            id: card
            anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: ScreenTools.defaultFontPixelWidth }
            QGCLabel {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                horizontalAlignment: Text.AlignHCenter
                color: "#FFC060"
                text: !_pr._ready ? "" : _pr.locator.placing
                      ? (_pr.locator.placed === null ? qsTr("Press where the rover stands, then drag to where its front points.")
                         : _pr.locator.placed.yaw === null ? qsTr("Now drag to where the front of the rover points.")
                         : qsTr("Do the lidar points lie on the walls? Drag the rover to move it, drag beside it to turn it."))
                      : _pr.locator.guess !== null ? qsTr("Maybe here (grey): the last place the rover knew. Is the rover standing there?")
                      : qsTr("The rover does not find itself. You can show it where it stands.")
            }
            RowLayout {
                id: buttons
                Layout.alignment: Qt.AlignHCenter
                QGCButton {
                    visible: _pr._ready && !_pr.locator.placing && _pr.locator.guess !== null
                    enabled: visible && _pr.locator.canPlace && _pr.locator._scanSeen && _pr._poseSeen
                    text: qsTr("Yes, the rover is here")
                    onPressed: _pr._pressedGuess = _pr.locator.guess
                    onClicked: _pr.locator.confirmGuess(_pr._pressedGuess)
                }
                QGCButton {
                    visible: _pr._ready && !_pr.locator.placing
                    enabled: visible && _pr.locator.canPlace
                    text: qsTr("Set the place on the map")
                    onClicked: _pr.locator.startPlacing()
                }
                QGCButton {
                    visible: _pr._placing
                    enabled: visible && _pr.locator.canSendPlace && _pr._poseSeen
                    text: qsTr("The rover is here")
                    onClicked: _pr.locator.sendPlace()
                }
                QGCButton {
                    visible: _pr._placing
                    text: qsTr("Cancel")
                    onClicked: _pr.locator.cancelPlacing()
                }
            }
        }
    }
}
