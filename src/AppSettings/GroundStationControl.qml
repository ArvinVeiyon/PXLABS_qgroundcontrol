// PXLABS integration — additive file, do not modify existing QGC code
// GroundStationControl.qml: which ground station is active (Relay Station or WSL Station on this PC),
// and the controls of the active one. Logic of the stations: PXLABSStation.qml.

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

import QGroundControl
import QGroundControl.Controls
import QGroundControl.PXLABS

SettingsPage {
    id: root

    property bool   _own:       false   // own commands only — bus state is global
    readonly property bool _busy: _own || station.busy
    readonly property bool _relay: station.active === "relay"
    readonly property bool _wsl:   station.active === "wsl"
    property string _askUse:    ""      // station waiting for the operator's yes

    Component.onCompleted: station.load()

    PXLABSStation { id: station }
    // The radio needs a moment after a switch / start: look again by itself.
    Timer { id: again; interval: 15000; onTriggered: station.refresh() }
    Connections { target: station; function onSwitched() { again.restart() } }

    // Services — dynamic list populated by refresh
    property var    _svcNames: [
        "wifibroadcast@gs.service", "wifibroadcast-cluster@gs.service",
        "mavlink.router.service", "ssh-tunnel-to-companion.service",
        "relay_files_sync.timer", "mediamtx.service", "isc-dhcp-server.service"
    ]

    function _resolvedSvc() {
        const t = customRelaySvcField.text.trim()
        return t.length > 0 ? t : relaySvcCombo.currentText
    }

    // Parse SA/CA lines from wfb output and persist so the fly view glyph stays in sync.
    function _parseSaCa(text) {
        var saMatch = text.match(/^SA:(\S+)/m)
        var caMatch = text.match(/^CA:(\S+)/m)
        if (saMatch && caMatch) {
            var sa = saMatch[1]; var ca = caMatch[1]
            var mode = (sa === "active" && ca !== "active") ? "standalone" :
                       (ca === "active" && sa !== "active") ? "cluster"    : ""
            if (mode !== "") QGroundControl.saveGlobalSetting("pxlabs_wfb_mode", mode)
        }
    }

    // Dispatch a facade request; route its correlated output back to this panel.
    function _dispatch(req) {
        _own = true
        outputArea.text = ""
        req.outputChanged.connect(function() { outputArea.text = req.output; _parseSaCa(req.output) })
        req.succeeded.connect(function(exitCode) { _own = false })
        req.failed.connect(function(errorText) {
            _own = false
            // req.output already carries the real captured stdout/stderr — don't
            // let the generic "exit 1" message stomp it (see camera-outage postmortem).
            var body = req.output ? req.output.trim() : ""
            outputArea.text = (body.length > 0 ? body + "\n\n" : "") + qsTr("ERROR: ") + errorText
        })
        return req
    }

    // Refresh the services list, then repopulate the selector from the output.
    function _refreshServices() {
        var req = _dispatch(Pxlabs.relay.servicesRefresh())
        req.succeeded.connect(function() {
            var lines = req.output.split('\n')
            var names = []
            for (var i = 0; i < lines.length; i++) {
                var parts = lines[i].trim().split('|')
                if (parts.length >= 2 && parts[0].length > 0) names.push(parts[0])
            }
            if (names.length > 0) _svcNames = names
        })
    }

    // Switch WFB mode, then refresh once it settles (regardless of outcome).
    // wfbModeSwitch (not wfbSwitch) so the RF settings of the mode being left are
    // snapshotted and the entered mode's profile restored — both modes share one
    // wifibroadcast.cfg, so otherwise cluster inherits standalone's radio config.
    function _switchWfb(mode) {
        var req = _dispatch(Pxlabs.relay.wfbModeSwitch(mode))
        req.completeChanged.connect(function() {
            if (req.complete) Qt.callLater(function() { _dispatch(Pxlabs.relay.wfbRefresh()) })
        })
    }

    PXLABSAboutBox { sectionId: "station" }

    // -----------------------------------------------------------------------
    // Stations: exactly one is on
    // -----------------------------------------------------------------------
    SettingsGroupLayout {
        Layout.fillWidth: true
        heading: qsTr("Ground Station")

        Repeater {
            model: ["relay", "wsl"]
            RowLayout {
                Layout.fillWidth: true
                spacing: ScreenTools.defaultFontPixelWidth * 2
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0
                    QGCLabel { text: station.title(modelData); font.bold: true }
                    QGCLabel {
                        Layout.fillWidth: true
                        wrapMode:       Text.WordWrap
                        font.pointSize: ScreenTools.smallFontPointSize
                        color: modelData === "wsl" && station.wslFault ? QGroundControl.globalPalette.colorOrange
                             : modelData === "wsl" && station.wslOk    ? QGroundControl.globalPalette.colorGreen
                             : QGroundControl.globalPalette.colorGrey
                        text: modelData === "relay" ? qsTr("Separate computer with the radio, reached over its network")
                                                    : qsTr("Radio card on this PC: ") + station.wslSummary
                    }
                }
                Switch {
                    enabled: station.loaded && !root._busy && !checked
                    // Shows only what is really active; a press asks first.
                    checked: station.active === modelData
                    onClicked: {
                        root._askUse = modelData
                        checked = Qt.binding(function() { return station.active === modelData })
                    }
                }
            }
        }
        ColumnLayout {
            visible: root._askUse !== ""
            Layout.fillWidth: true
            QGCLabel {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                color: QGroundControl.globalPalette.colorOrange
                text: root._askUse === "relay"
                    ? qsTr("Switch to the Relay Station? The radio of the WSL Station is turned off: a vehicle connected through it loses telemetry, video and commands.")
                    : qsTr("Switch to the WSL Station? Commands then go through the radio card on this PC. Switch off the power of the Relay Station, or both send at the same time.")
            }
            RowLayout {
                spacing: ScreenTools.defaultFontPixelWidth
                QGCButton { text: qsTr("Yes — Switch"); enabled: !root._busy; onClicked: { const n = root._askUse; root._askUse = ""; station.use(n) } }
                QGCButton { text: qsTr("Cancel"); onClicked: root._askUse = "" }
            }
        }
        QGCLabel {
            Layout.fillWidth: true
            visible:  station.message !== ""
            wrapMode: Text.WordWrap
            color:    station.problem ? QGroundControl.globalPalette.colorOrange : QGroundControl.globalPalette.text
            text:     station.message
        }
        QGCButton {
            visible:   !station.loaded
            enabled:   !root._busy
            text:      qsTr("Read again")
            onClicked: station.load()
        }
    }

    // -----------------------------------------------------------------------
    // WSL Station: services on this PC
    // -----------------------------------------------------------------------
    SettingsGroupLayout {
        Layout.fillWidth: true
        visible: root._wsl || (station.wslKnown && station.wslRunning && station.linkUp)
        heading: qsTr("WSL Station")

        RowLayout {
            Layout.fillWidth: true
            spacing: ScreenTools.defaultFontPixelWidth
            QGCButton { text: qsTr("Repair link"); visible: root._wsl; enabled: !root._busy; onClicked: { station.repair(); again.restart() } }
            QGCButton { text: qsTr("Refresh");     enabled: !root._busy; onClicked: station.refresh() }
            QGCLabel  { text: station.busy ? qsTr("Working…") : ""; color: QGroundControl.globalPalette.colorOrange }
        }
        Repeater {
            model: station.services
            RowLayout {
                Layout.fillWidth: true
                spacing: ScreenTools.defaultFontPixelWidth
                readonly property bool up: modelData.active === "active"
                QGCLabel { text: "●"; color: up ? QGroundControl.globalPalette.colorGreen : modelData.active === "failed" ? QGroundControl.globalPalette.colorRed : QGroundControl.globalPalette.colorGrey }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0
                    QGCLabel { text: station.jobs[modelData.name] || modelData.name }
                    QGCLabel { text: modelData.name + " · " + modelData.active; font.pointSize: ScreenTools.smallFontPointSize; color: QGroundControl.globalPalette.colorGrey }
                }
                QGCButton { text: up ? qsTr("Stop") : qsTr("Start"); enabled: !root._busy; onClicked: { station.service(modelData.name, up ? "stop" : "start"); again.restart() } }
                QGCButton { text: qsTr("Restart"); enabled: !root._busy && up; onClicked: { station.service(modelData.name, "restart"); again.restart() } }
                QGCButton { text: qsTr("Logs"); enabled: !root._busy; onClicked: station.logs(modelData.name) }
            }
        }
        TextArea {
            Layout.fillWidth: true
            visible:          station.log !== ""
            readOnly:         true
            font.family:      "Courier New"
            font.pointSize:   ScreenTools.smallFontPointSize
            wrapMode:         TextArea.Wrap
            color:            "#D8D8D8"
            text:             station.log
            background: Rectangle { color: QGroundControl.globalPalette.windowShade; radius: 3 }
        }
    }

    // -----------------------------------------------------------------------
    // WFB Mode
    // -----------------------------------------------------------------------
    SettingsGroupLayout {
        Layout.fillWidth: true
        heading: qsTr("WFB-NG Mode")

        RowLayout {
            Layout.fillWidth: true
            spacing: ScreenTools.defaultFontPixelWidth

            QGCButton {
                text:      qsTr("Standalone Mode")
                enabled:   !_busy
                onClicked: _switchWfb("standalone")
            }

            QGCButton {
                text:      qsTr("Cluster Mode")
                enabled:   !_busy
                onClicked: _switchWfb("cluster")
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: ScreenTools.defaultFontPixelWidth

            QGCButton {
                text:      qsTr("Refresh")
                enabled:   !_busy
                onClicked: _dispatch(Pxlabs.relay.wfbRefresh())
            }

            QGCButton {
                text:      qsTr("Status")
                enabled:   !_busy
                onClicked: _dispatch(Pxlabs.relay.wfbStatus())
            }

            QGCButton {
                text:      qsTr("Logs")
                enabled:   !_busy
                onClicked: _dispatch(Pxlabs.relay.wfbLogs())
            }

            QGCButton {
                text:      qsTr("View Config")
                enabled:   !_busy
                onClicked: _dispatch(Pxlabs.relay.wfbViewConfig())
            }
        }
    }

    // -----------------------------------------------------------------------
    // NICs
    // -----------------------------------------------------------------------
    SettingsGroupLayout {
        Layout.fillWidth: true
        heading: qsTr("WFB NICs")

        RowLayout {
            Layout.fillWidth: true
            spacing: ScreenTools.defaultFontPixelWidth

            QGCButton {
                text:      qsTr("List NICs")
                enabled:   !_busy
                onClicked: _dispatch(Pxlabs.relay.wfbListNics())
            }

            QGCLabel { text: qsTr("Set NICs:") }

            QGCTextField {
                id:              nicsField
                Layout.fillWidth: true
                placeholderText:  qsTr("e.g. wlx00c0cab6db3b")
            }

            QGCButton {
                text:      qsTr("Set NICs")
                enabled:   !_busy && nicsField.text.trim() !== ""
                onClicked: _dispatch(Pxlabs.relay.wfbSetNics(nicsField.text.trim()))
            }
        }
    }

    // -----------------------------------------------------------------------
    // System
    // -----------------------------------------------------------------------
    SettingsGroupLayout {
        Layout.fillWidth: true
        visible: root._relay
        heading: qsTr("Relay System")

        RowLayout {
            Layout.fillWidth: true
            spacing: ScreenTools.defaultFontPixelWidth

            QGCButton {
                text:      qsTr("SSH Terminal")
                enabled:   !_busy
                onClicked: _dispatch(Pxlabs.relay.sshTerminal())
            }

            QGCButton {
                text:      qsTr("Reboot")
                enabled:   !_busy
                onClicked: relayRebootConfirm.visible = true
            }

            QGCButton {
                text:      qsTr("Shutdown")
                enabled:   !_busy
                onClicked: relayShutdownConfirm.visible = true
            }
        }

        ColumnLayout {
            id:      relayRebootConfirm
            visible: false
            Layout.fillWidth: true
            QGCLabel {
                text:  qsTr("Confirm reboot relay station?")
                color: QGroundControl.globalPalette.colorOrange
            }
            RowLayout {
                spacing: ScreenTools.defaultFontPixelWidth
                QGCButton {
                    text:      qsTr("Yes — Reboot")
                    onClicked: { relayRebootConfirm.visible = false; _dispatch(Pxlabs.relay.reboot()) }
                }
                QGCButton {
                    text:      qsTr("Cancel")
                    onClicked: relayRebootConfirm.visible = false
                }
            }
        }

        ColumnLayout {
            id:      relayShutdownConfirm
            visible: false
            Layout.fillWidth: true
            QGCLabel {
                text:  qsTr("Confirm shutdown relay station?")
                color: QGroundControl.globalPalette.colorRed
            }
            RowLayout {
                spacing: ScreenTools.defaultFontPixelWidth
                QGCButton {
                    text:      qsTr("Yes — Shutdown")
                    onClicked: { relayShutdownConfirm.visible = false; _dispatch(Pxlabs.relay.shutdown()) }
                }
                QGCButton {
                    text:      qsTr("Cancel")
                    onClicked: relayShutdownConfirm.visible = false
                }
            }
        }
    }

    // -----------------------------------------------------------------------
    // Services
    // -----------------------------------------------------------------------
    SettingsGroupLayout {
        Layout.fillWidth: true
        visible: root._relay
        heading: qsTr("Relay Services")

        RowLayout {
            Layout.fillWidth: true
            spacing: ScreenTools.defaultFontPixelWidth

            QGCButton {
                text:      qsTr("Refresh Status")
                enabled:   !_busy
                onClicked: _refreshServices()
            }

            QGCLabel {
                text:           qsTr("(list updates after refresh)")
                color:          QGroundControl.globalPalette.colorGrey
                font.pointSize: ScreenTools.smallFontPointSize
            }
        }

        // Service selector — populated from refresh output
        RowLayout {
            Layout.fillWidth: true
            spacing: ScreenTools.defaultFontPixelWidth

            QGCLabel { text: qsTr("Service:") }

            QGCComboBox {
                id:               relaySvcCombo
                Layout.fillWidth: true
                model:            _svcNames
            }
        }

        // Custom override — type any service name not in the list
        RowLayout {
            Layout.fillWidth: true
            spacing: ScreenTools.defaultFontPixelWidth

            QGCLabel { text: qsTr("Custom:") }

            QGCTextField {
                id:               customRelaySvcField
                Layout.fillWidth: true
                placeholderText:  qsTr("or type any service name…")
            }
        }

        // Action buttons
        RowLayout {
            Layout.fillWidth: true
            spacing: ScreenTools.defaultFontPixelWidth

            QGCButton {
                text:      qsTr("Start")
                enabled:   !_busy
                onClicked: _dispatch(Pxlabs.relay.serviceStart(_resolvedSvc()))
            }

            QGCButton {
                text:      qsTr("Stop")
                enabled:   !_busy
                onClicked: _dispatch(Pxlabs.relay.serviceStop(_resolvedSvc()))
            }

            QGCButton {
                text:      qsTr("Restart")
                enabled:   !_busy
                onClicked: _dispatch(Pxlabs.relay.serviceRestart(_resolvedSvc()))
            }

            QGCButton {
                text:      qsTr("Enable")
                enabled:   !_busy
                onClicked: _dispatch(Pxlabs.relay.serviceEnable(_resolvedSvc()))
            }

            QGCButton {
                text:      qsTr("Disable")
                enabled:   !_busy
                onClicked: _dispatch(Pxlabs.relay.serviceDisable(_resolvedSvc()))
            }
        }
    }

    // -----------------------------------------------------------------------
    // Abort + Status row
    // -----------------------------------------------------------------------
    SettingsGroupLayout {
        Layout.fillWidth: true
        heading: qsTr("Runner")

        RowLayout {
            Layout.fillWidth: true
            spacing: ScreenTools.defaultFontPixelWidth

            QGCLabel {
                text:  _busy ? qsTr("Running…") : qsTr("Idle")
                color: _busy ? QGroundControl.globalPalette.colorOrange : QGroundControl.globalPalette.text
            }

            Item { Layout.fillWidth: true }

            QGCButton {
                text:      qsTr("Clear Output")
                onClicked: outputArea.text = ""
            }
        }
    }

    // -----------------------------------------------------------------------
    // Output
    // -----------------------------------------------------------------------
    SettingsGroupLayout {
        Layout.fillWidth: true
        heading: qsTr("Output")

        TextArea {
            id:               outputArea
            Layout.fillWidth: true
            height:           ScreenTools.defaultFontPixelHeight * 16
            readOnly:         true
            font.family:      "Courier New"
            font.pointSize:   ScreenTools.smallFontPointSize
            wrapMode:         TextArea.Wrap
            color:            "#D8D8D8"
            text:             qsTr("(output will appear here)")
            background: Rectangle {
                color:        QGroundControl.globalPalette.windowShade
                radius:       3
                border.color: QGroundControl.globalPalette.button
                border.width: 1
            }
        }
    }
}
