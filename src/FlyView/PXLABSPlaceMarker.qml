/****************************************************************************
 *
 * PXLABS G-Control: one named place drawn on a saved map.
 * Parent coordinates: map pixel (0,0) at the parent's (0,0); `scale` = screen
 * px per map pixel. Facing (yaw, CCW from +x, rad) is drawn as an arrow.
 *
 ****************************************************************************/

import QtQuick

import QGroundControl
import QGroundControl.Controls

Item {
    id: _m

    property var   place:    null        // {id, name, x, y, yaw|null}
    property var   mapView:  null        // {width, height, resolution, origin}
    property real  pxScale:  1
    property bool  selected: false
    property string warn:    ""         // e.g. "too narrow here"
    signal clicked()

    readonly property real _r: ScreenTools.defaultFontPixelHeight * 0.45
    x: place && mapView ? ((place.x - mapView.origin[0]) / mapView.resolution) * pxScale : 0
    y: place && mapView ? (mapView.height - (place.y - mapView.origin[1]) / mapView.resolution) * pxScale : 0
    width: 0; height: 0
    z: selected ? 3 : 2

    // facing arrow (▲ points up = yaw 90°; QML rotation is clockwise degrees)
    Text {
        visible: _m.place !== null && typeof _m.place.yaw === "number"
        text: "▲"
        color: _m.selected ? "#FFD060" : "#7CFFB0"
        font.pixelSize: _m._r * 2.6
        x: -width / 2; y: -height / 2
        id: arrow
        // 1. push the arrow out ahead of the dot, 2. turn it around the place point, which is the
        //    text's local centre (width/2, height/2) because the text is centred on (0,0).
        transform: [
            Translate { y: -_m._r * 2.0 },
            Rotation { origin.x: arrow.width / 2; origin.y: arrow.height / 2
                       angle: _m.place && typeof _m.place.yaw === "number" ? 90 - _m.place.yaw * 180 / Math.PI : 0 }
        ]
    }

    Rectangle {
        width: _m._r * 2; height: width; radius: width / 2
        x: -_m._r; y: -_m._r
        color: _m.warn.length ? "#FF4040" : _m.selected ? "#FFB020" : "#2ECC71"
        border.color: "#0B0F16"; border.width: 2
        MouseArea {
            anchors.fill: parent
            anchors.margins: -4
            onClicked: _m.clicked()
        }
    }

    Rectangle {
        x: _m._r + 3; y: -height / 2
        width: lbl.implicitWidth + 8; height: lbl.implicitHeight + 2
        radius: 3
        color: Qt.rgba(0.04, 0.06, 0.10, 0.85)
        QGCLabel {
            id: lbl
            anchors.centerIn: parent
            text: !_m.place ? "" : _m.warn.length ? "⚠ " + _m.place.name + " · " + _m.warn : _m.place.name
            color: _m.warn.length ? "#FF9090" : _m.selected ? "#FFD060" : "#E6EEF8"
            font.pointSize: ScreenTools.smallFontPointSize
            font.bold: _m.selected
        }
    }
}
