// PXLABS integration - additive file
// PXLABSAboutTexts.qml: the text of every "About this page" box and of the page "About G-Control".
// One place for all: change a function, change its text here. url "" = not a settings page.
import QtQuick

QtObject {
    readonly property string base: "qrc:/qml/QGroundControl/AppSettings/"
    readonly property var sections: [
        { id: "connection", title: qsTr("Connection"), url: base + "ConnectionControl.qml", manual: "§4",
          purpose: qsTr("Addresses and log-in data of the companion computer and of the ground station."),
          points: [
            qsTr("Each ground station has its own addresses. Choose the station at the top, change its fields, press Save."),
            qsTr("Saving the station that is not active changes nothing in the running connection."),
            qsTr("Passwords are kept in the Windows password store, one per user name. An empty field keeps the old one."),
            qsTr("The secondary address of the companion is tried when the first does not answer."),
            qsTr("Status and temperature checks use the radio link: keep their intervals long.") ] },
        { id: "pxlabs", title: qsTr("PXLABS"), url: base + "PXLABSSettings.qml", manual: "§10.2",
          purpose: qsTr("Location of the helper program that carries every PXLABS command."),
          points: [
            qsTr("The default is tools\\pxlabs_cli.exe next to G-Control. Change it only for development."),
            qsTr("Test CLI shows the settings in use, without passwords.") ] },
        { id: "companion", title: qsTr("Companion"), url: base + "CompanionControl.qml", manual: "§10.2",
          purpose: qsTr("The computer on the vehicle: cameras, pictures, services, restart."),
          points: [
            qsTr("Cameras: choose the main picture and the small picture, give names, set size and rate."),
            qsTr("Services: start, stop and check the programs on the vehicle."),
            qsTr("Restart and Shutdown are refused while a vehicle is armed.") ] },
        { id: "station", title: qsTr("Ground Station"), url: base + "GroundStationControl.qml", manual: "§4.5",
          purpose: qsTr("Which ground station carries the link to the vehicle, and its controls."),
          points: [
            qsTr("Relay Station: a separate computer with the radio; this PC joins its network."),
            qsTr("WSL Station: the radio card is plugged into this PC and runs in its Linux (WSL)."),
            qsTr("Only one station is active. Switching to the Relay turns the radio of the WSL Station off; switching to WSL turns it on."),
            qsTr("Switching is refused while a vehicle is armed. If the vehicle is not connected you are asked first."),
            qsTr("The Relay Station cannot be turned off from here: switch off its power when it is not used."),
            qsTr("Repair link (WSL) starts what is stopped and resets the receiver. It never stops a part that runs."),
            qsTr("After a restart of WSL its radio starts again by itself, also when the Relay is active: the card then shows a warning.") ] },
        { id: "wfb", title: qsTr("WFB Config"), url: base + "WFBConfig.qml", manual: "§10.2",
          purpose: qsTr("Radio settings of both ends: power, data rate, error correction, channel."),
          points: [
            qsTr("Each end sets only what it sends. The ground end is always the active ground station."),
            qsTr("Try Live goes back by itself after 30 s. Save stays."),
            qsTr("Channel and bandwidth must be equal on both ends: change them only with Apply to BOTH Ends."),
            qsTr("Radio changes are refused while a vehicle is armed.") ] },
        { id: "flypanel", title: qsTr("Fly View: System Control and chips"), url: "", manual: "§5",
          purpose: qsTr("Quick access without leaving the Fly View."),
          points: [
            qsTr("Tab at the right edge: restart, shutdown and terminal of the companion and the ground station, radio mode."),
            qsTr("AIR and WFB: quality of the link in each direction. Comp and Relay / WSL: can the computers be reached."),
            qsTr("Camera View: choose the camera. TRK: antenna tracker.") ] },
        { id: "indoor", title: qsTr("Indoor: maps, places, missions"), url: "", manual: "§6",
          purpose: qsTr("Make a map of a building, mark places and blocked areas, plan missions."),
          points: [
            qsTr("Record a drive, build the map, mark glass and steps as blocked areas, then Accept."),
            qsTr("A changed map or changed blocked areas must be accepted again.") ] },
        { id: "autonav", title: qsTr("AutoNav: Go here and Mission"), url: "", manual: "§6.9",
          purpose: qsTr("The rover drives by itself to a point or along a mission."),
          points: [
            qsTr("Order: Preview path, Send to rover, arm, AutoNav mode, Start."),
            qsTr("Stop: RC kill switch, RC to MANUAL with the sticks in the middle, or STOP in G-Control."),
            qsTr("Hold does NOT stop the rover without GPS.") ] }
    ]
    function section(id) { return sections.find(function(s) { return s.id === id }) || null }
}
