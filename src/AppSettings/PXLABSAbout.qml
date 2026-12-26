// PXLABS integration - additive file
// PXLABSAbout.qml: "About G-Control": which build runs, the active station, and every section.
import QtQuick
import QtQuick.Layouts
import QGroundControl
import QGroundControl.Controls
import QGroundControl.PXLABS

SettingsPage {
    id: root
    property bool canOpen: false        // set by SystemSettings, which can show the pages
    signal openPage(string url)

    PXLABSAboutTexts { id: texts }

    SettingsGroupLayout {
        Layout.fillWidth: true
        heading: qsTr("About G-Control")
        QGCLabel { text: qsTr("Version %1").arg(QGroundControl.qgcVersion) }
        QGCLabel { text: qsTr("Build %1").arg(QGroundControl.pxlabsBuild) }
        QGCLabel { text: qsTr("Active ground station: %1").arg(Pxlabs.station === "wsl" ? qsTr("WSL Station") : qsTr("Relay Station")) }
        QGCLabel {
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            font.pointSize: ScreenTools.smallFontPointSize
            color: QGroundControl.globalPalette.colorGrey
            text: qsTr("Based on QGroundControl 5.1.5. Give the build line with every fault report.")
        }
    }
    Repeater {
        model: texts.sections
        SettingsGroupLayout {
            Layout.fillWidth: true
            heading: modelData.title
            PXLABSAboutSection { section: modelData }
            QGCButton {
                visible: root.canOpen && modelData.url !== ""
                text: qsTr("Open %1").arg(modelData.title)
                onClicked: root.openPage(modelData.url)
            }
        }
    }
}
