// PXLABS integration - additive file
// PXLABSAboutSection.qml: purpose + points of one section.
import QtQuick
import QtQuick.Layouts
import QGroundControl
import QGroundControl.Controls

ColumnLayout {
    id: root
    property var section: null
    Layout.fillWidth: true
    Layout.preferredWidth: ScreenTools.defaultFontPixelWidth * 60
    spacing: ScreenTools.defaultFontPixelHeight * 0.25

    QGCLabel {
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        text: root.section ? root.section.purpose : ""
    }
    Repeater {
        model: root.section ? root.section.points : []
        QGCLabel {
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            font.pointSize: ScreenTools.smallFontPointSize
            text: "•  " + modelData
        }
    }
    QGCLabel {
        Layout.fillWidth: true
        font.pointSize: ScreenTools.smallFontPointSize
        color: QGroundControl.globalPalette.colorGrey
        text: root.section ? qsTr("Manual PXL-GC-UM-001, %1").arg(root.section.manual) : ""
    }
}
