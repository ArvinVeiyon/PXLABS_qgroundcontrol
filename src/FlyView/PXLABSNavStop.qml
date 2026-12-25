import QtQuick

import QGroundControl
import QGroundControl.Controls

// PXLABS: AutoNav STOP. Shown while the rover drives or its state is unknown, in every main view
// (Fly, Indoor, Plan), whatever map is shown (Codex R14-3). The plan is kept.
Rectangle {
    id: _stop
    property var nav: null
    visible: nav !== null && nav.showStop
    width:  ScreenTools.defaultFontPixelWidth * 30
    height: ScreenTools.defaultFontPixelHeight * 2.6
    radius: ScreenTools.defaultFontPixelHeight * 0.4
    color: ma.pressed ? "#8E1B1B" : "#C62828"
    border.color: "white"
    border.width: 2
    QGCLabel {
        anchors.centerIn: parent
        text: !_stop.nav ? "" : _stop.nav.stopping ? qsTr("■ AutoNav STOP (sending…)")
            : _stop.nav.stopFailed ? qsTr("■ STOP not confirmed: use RC")
            : _stop.nav.motionUnknown ? qsTr("■ AutoNav STOP (no status)") : qsTr("■ AutoNav STOP")
        font.bold: true
        color: "white"
    }
    MouseArea { id: ma; anchors.fill: parent; onClicked: _stop.nav.stop() }
}
