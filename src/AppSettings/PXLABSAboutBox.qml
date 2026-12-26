// PXLABS integration - additive file
// PXLABSAboutBox.qml: "About this page", closed until pressed. Text: PXLABSAboutTexts.qml.
import QtQuick
import QtQuick.Layouts
import QGroundControl
import QGroundControl.Controls

ColumnLayout {
    id: root
    property string sectionId: ""
    property bool   open:      false
    readonly property var section: texts.section(sectionId)
    Layout.fillWidth: true
    spacing: ScreenTools.defaultFontPixelHeight * 0.3

    PXLABSAboutTexts { id: texts }

    QGCButton {
        text: (root.open ? "▾ " : "▸ ") + qsTr("About this page")
        onClicked: root.open = !root.open
    }
    PXLABSAboutSection {
        visible: root.open
        section: root.section
    }
}
