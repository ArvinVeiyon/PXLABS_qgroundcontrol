// PXLABS integration — additive file
// PXLABS settings pages model, loaded as a separate section in AppSettings.qml

import QtQml.Models

ListModel {
    ListElement {
        name: qsTr("Connection")
        url: "qrc:/qml/QGroundControl/AppSettings/ConnectionControl.qml"
        iconUrl: "qrc:/InstrumentValueIcons/usb.svg"
        pageVisible: function() { return true }
    }

    ListElement {
        name: qsTr("PXLABS")
        url: "qrc:/qml/QGroundControl/AppSettings/PXLABSSettings.qml"
        iconUrl: "qrc:/InstrumentValueIcons/drone.svg"
        pageVisible: function() { return true }
    }

    ListElement {
        name: qsTr("Companion")
        url: "qrc:/qml/QGroundControl/AppSettings/CompanionControl.qml"
        iconUrl: "qrc:/InstrumentValueIcons/servers.svg"
        pageVisible: function() { return true }
    }

    ListElement {
        name: qsTr("Ground Station")
        url: "qrc:/qml/QGroundControl/AppSettings/GroundStationControl.qml"
        iconUrl: "qrc:/InstrumentValueIcons/station.svg"
        pageVisible: function() { return true }
    }

    ListElement {
        name: qsTr("WFB Config")
        url: "qrc:/qml/QGroundControl/AppSettings/WFBConfig.qml"
        iconUrl: "qrc:/InstrumentValueIcons/cog.svg"
        pageVisible: function() { return true }
    }

    ListElement {
        name: qsTr("About G-Control")
        url: "qrc:/qml/QGroundControl/AppSettings/PXLABSAbout.qml"
        iconUrl: "qrc:/InstrumentValueIcons/information-outline.svg"
        pageVisible: function() { return true }
    }
}
