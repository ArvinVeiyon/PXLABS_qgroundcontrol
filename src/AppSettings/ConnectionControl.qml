// PXLABS integration — additive file
// ConnectionControl.qml: SSH config for companion + relay, WiFi temp settings.
// Saves to config/ssh_config.json via "config set" CLI command.
// Passwords saved to Windows keyring via keyring.set_password("Drone-Control", ...).

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

import QGroundControl
import QGroundControl.Controls
import QGroundControl.PXLABS

SettingsPage {
    id: root

    property bool   _own:  false   // own commands only — not global runner state
    readonly property bool _busy: _own || station.busy
    property string _shown: ""      // station whose addresses are in the fields
    readonly property bool _shownActive: _shown !== "" && _shown === station.active

    PXLABSStation {
        id: station
        onStationsChanged: _show(_shown !== "" ? _shown : active)
        onActiveChanged:   if (_shown === "") _show(active)
    }
    // The settings file (helper program) is the only source of the addresses.
    function _show(name) {
        const p = station.stations[name]
        if (!p) return
        _shown = name
        function t(v) { return v === null || v === undefined ? "" : String(v) }
        primaryIpField.text     = t(p.primary_ip);   primaryPortField.text   = t(p.primary_port)
        secondaryIpField.text   = t(p.secondary_ip); secondaryPortField.text = t(p.secondary_port)
        compUserField.text      = t(p.username)
        relayIpField.text       = t(p.relay_ip);     relayPortField.text     = t(p.relay_ssh_port)
        relayUserField.text     = t(p.relay_username)
        compPassField.text = ""; relayPassField.text = ""
    }

    // ---- load saved values on open ----
    Component.onCompleted: {
        station.load()

        connCheckEnable.checked   = QGroundControl.loadGlobalSetting("pxlabs_conn_check_enabled",  "false") === "true"
        connIntervalField.text    = QGroundControl.loadGlobalSetting("pxlabs_conn_check_interval", "120")

        wifiTempEnable.checked    = QGroundControl.loadGlobalSetting("pxlabs_wifi_temp_enabled",   "false") === "true"
        wifiIntervalField.text    = QGroundControl.loadGlobalSetting("pxlabs_wifi_temp_interval",  "60")
    }

    // Dispatch a facade request and route its correlated output to this panel.
    // okMsg (optional) is appended once the command succeeds.
    function _dispatch(req, okMsg) {
        _own = true
        req.outputChanged.connect(function() { outputArea.text = req.output })
        req.succeeded.connect(function(exitCode) { _own = false; if (okMsg) outputArea.text += okMsg })
        req.failed.connect(function(errorText) {
            _own = false
            // req.output already carries the real captured stdout/stderr — don't
            // let the generic "exit 1" message stomp it (see camera-outage postmortem).
            var body = req.output ? req.output.trim() : ""
            outputArea.text = (body.length > 0 ? body + "\n\n" : "") + qsTr("ERROR: ") + errorText
        })
        return req
    }

    function _saveCompanion() {
        station.save(_shown, {
            "primary-ip":         primaryIpField.text.trim(),
            "primary-port":       primaryPortField.text.trim(),
            "secondary-port":     secondaryPortField.text.trim(),
            "username":           compUserField.text.trim(),
            "secondary-ip":       secondaryIpField.text.trim(),
            "companion-password": compPassField.text
        })
    }

    function _saveRelay() {
        station.save(_shown, {
            "relay-ip":       relayIpField.text.trim(),
            "relay-ssh-port": relayPortField.text.trim(),
            "relay-username": relayUserField.text.trim(),
            "relay-password": relayPassField.text
        })
    }

    PXLABSAboutBox { sectionId: "connection" }

    // -----------------------------------------------------------------------
    // Which station's addresses
    // -----------------------------------------------------------------------
    SettingsGroupLayout {
        Layout.fillWidth: true
        heading: qsTr("Ground Station")
        RowLayout {
            spacing: ScreenTools.defaultFontPixelWidth
            Repeater {
                model: ["relay", "wsl"]
                QGCButton {
                    text:        station.title(modelData) + (station.active === modelData ? qsTr(" (active)") : "")
                    primary:     root._shown === modelData
                    enabled:     station.loaded && !root._busy
                    onClicked:   root._show(modelData)
                }
            }
        }
        QGCLabel {
            Layout.fillWidth: true
            wrapMode:       Text.WordWrap
            font.pointSize: ScreenTools.smallFontPointSize
            color:          station.problem ? QGroundControl.globalPalette.colorOrange : QGroundControl.globalPalette.colorGrey
            text:           station.message !== "" ? station.message
                          : root._shownActive ? qsTr("These addresses are in use now.")
                                              : qsTr("Stored for later. Switch stations on the page Ground Station.")
        }
    }

    // -----------------------------------------------------------------------
    // Companion SSH
    // -----------------------------------------------------------------------
    SettingsGroupLayout {
        Layout.fillWidth: true
        heading: qsTr("Companion through the %1").arg(station.title(_shown))

        RowLayout {
            Layout.fillWidth: true
            QGCLabel { Layout.preferredWidth: lw; text: qsTr("Primary IP") }
            QGCTextField { id: primaryIpField;     Layout.fillWidth: true; placeholderText: "10.5.6.101" }
        }
        RowLayout {
            Layout.fillWidth: true
            QGCLabel { Layout.preferredWidth: lw; text: qsTr("Primary Port") }
            QGCTextField { id: primaryPortField;   Layout.fillWidth: true; placeholderText: "2222" }
        }
        RowLayout {
            Layout.fillWidth: true
            QGCLabel { Layout.preferredWidth: lw; text: qsTr("Secondary IP") }
            QGCTextField { id: secondaryIpField;   Layout.fillWidth: true; placeholderText: qsTr("optional") }
        }
        RowLayout {
            Layout.fillWidth: true
            QGCLabel { Layout.preferredWidth: lw; text: qsTr("Secondary Port") }
            QGCTextField { id: secondaryPortField; Layout.fillWidth: true; placeholderText: "22" }
        }
        RowLayout {
            Layout.fillWidth: true
            QGCLabel { Layout.preferredWidth: lw; text: qsTr("Username") }
            QGCTextField { id: compUserField;      Layout.fillWidth: true; placeholderText: "roz" }
        }
        RowLayout {
            Layout.fillWidth: true
            QGCLabel { Layout.preferredWidth: lw; text: qsTr("Password") }
            QGCTextField {
                id:               compPassField
                Layout.fillWidth: true
                echoMode:         TextInput.Password
                placeholderText:  qsTr("leave blank to keep existing")
            }
        }
        RowLayout {
            Layout.fillWidth: true
            QGCButton {
                text:      qsTr("Save Companion")
                enabled:   !_busy && station.loaded
                onClicked: _saveCompanion()
            }
        }
    }

    // -----------------------------------------------------------------------
    // Relay SSH
    // -----------------------------------------------------------------------
    SettingsGroupLayout {
        Layout.fillWidth: true
        heading: station.title(_shown)

        RowLayout {
            Layout.fillWidth: true
            QGCLabel { Layout.preferredWidth: lw; text: qsTr("Station IP") }
            QGCTextField { id: relayIpField;   Layout.fillWidth: true; placeholderText: "10.5.6.101" }
        }
        RowLayout {
            Layout.fillWidth: true
            QGCLabel { Layout.preferredWidth: lw; text: qsTr("Station Port") }
            QGCTextField { id: relayPortField; Layout.fillWidth: true; placeholderText: "22" }
        }
        RowLayout {
            Layout.fillWidth: true
            QGCLabel { Layout.preferredWidth: lw; text: qsTr("Username") }
            QGCTextField { id: relayUserField; Layout.fillWidth: true; placeholderText: "vind-admin" }
        }
        RowLayout {
            Layout.fillWidth: true
            QGCLabel { Layout.preferredWidth: lw; text: qsTr("Password") }
            QGCTextField {
                id:               relayPassField
                Layout.fillWidth: true
                echoMode:         TextInput.Password
                placeholderText:  qsTr("leave blank to keep existing")
            }
        }
        RowLayout {
            Layout.fillWidth: true
            QGCButton {
                text:      qsTr("Save Station")
                enabled:   !_busy && station.loaded
                onClicked: _saveRelay()
            }
        }
    }

    // -----------------------------------------------------------------------
    // Connection Status Polling
    // -----------------------------------------------------------------------
    SettingsGroupLayout {
        Layout.fillWidth: true
        heading: qsTr("Connection Status Polling")

        RowLayout {
            Layout.fillWidth: true
            QGCCheckBoxSlider {
                id:               connCheckEnable
                text:             qsTr("Enable periodic Comp/Relay status check in toolbar")
                Layout.fillWidth: true
                onCheckedChanged: QGroundControl.saveGlobalSetting("pxlabs_conn_check_enabled", checked ? "true" : "false")
            }
        }
        RowLayout {
            Layout.fillWidth: true
            enabled: connCheckEnable.checked
            QGCLabel { Layout.preferredWidth: lw; text: qsTr("Check Interval (sec)") }
            QGCTextField { id: connIntervalField; Layout.fillWidth: true; placeholderText: "120"; inputMethodHints: Qt.ImhDigitsOnly }
        }
        RowLayout {
            Layout.fillWidth: true
            QGCButton {
                text:      qsTr("Apply")
                onClicked: {
                    QGroundControl.saveGlobalSetting("pxlabs_conn_check_interval", connIntervalField.text.trim())
                    outputArea.text = qsTr("✓ Connection check settings saved. Restart fly view to apply interval change.")
                }
            }
        }
        QGCLabel {
            Layout.fillWidth: true
            wrapMode:       Text.WordWrap
            font.pointSize: ScreenTools.smallFontPointSize
            color:          QGroundControl.globalPalette.colorGrey
            text:           qsTr("Disabled by default. Recommended ≥ 120 s — short intervals add SSH traffic over the WFB-NG tunnel. The ↻ button in the toolbar always triggers a manual check.")
        }
    }

    // -----------------------------------------------------------------------
    // Wi-Fi Temperature Polling
    // -----------------------------------------------------------------------
    SettingsGroupLayout {
        Layout.fillWidth: true
        heading: qsTr("Wi-Fi Temperature Polling")

        RowLayout {
            Layout.fillWidth: true
            QGCCheckBoxSlider {
                id:               wifiTempEnable
                text:             qsTr("Enable Wi-Fi temperature display in toolbar")
                Layout.fillWidth: true
                onCheckedChanged: QGroundControl.saveGlobalSetting("pxlabs_wifi_temp_enabled", checked ? "true" : "false")
            }
        }
        RowLayout {
            Layout.fillWidth: true
            enabled: wifiTempEnable.checked
            QGCLabel { Layout.preferredWidth: lw; text: qsTr("Poll Interval (sec)") }
            QGCTextField { id: wifiIntervalField; Layout.fillWidth: true; placeholderText: "60"; inputMethodHints: Qt.ImhDigitsOnly }
        }
        RowLayout {
            Layout.fillWidth: true
            QGCButton {
                text:      qsTr("Apply")
                onClicked: {
                    QGroundControl.saveGlobalSetting("pxlabs_wifi_temp_interval", wifiIntervalField.text.trim())
                    outputArea.text = qsTr("✓ Wi-Fi polling settings saved. Restart fly view to apply interval change.")
                }
            }
        }
        QGCLabel {
            Layout.fillWidth: true
            wrapMode:       Text.WordWrap
            font.pointSize: ScreenTools.smallFontPointSize
            color:          QGroundControl.globalPalette.colorGrey
            text:           qsTr("Recommended ≥ 60 s to limit SSH traffic over the WFB-NG tunnel. Enable/disable is immediate; interval change takes effect on next fly view load.")
        }
    }

    // -----------------------------------------------------------------------
    // Runner status
    // -----------------------------------------------------------------------
    SettingsGroupLayout {
        Layout.fillWidth: true
        heading: qsTr("Status")

        RowLayout {
            Layout.fillWidth: true
            spacing: ScreenTools.defaultFontPixelWidth

            QGCLabel {
                text:  _busy ? qsTr("Running…") : qsTr("Idle")
                color: _busy ? QGroundControl.globalPalette.colorOrange : QGroundControl.globalPalette.text
            }

            Item { Layout.fillWidth: true }

            QGCButton {
                text:      qsTr("Show Config")
                enabled:   !_busy
                onClicked: { outputArea.text = ""; _dispatch(Pxlabs.configShow()) }
            }

            QGCButton {
                text:      qsTr("Clear")
                onClicked: outputArea.text = ""
            }
        }

        TextArea {
            id:               outputArea
            Layout.fillWidth: true
            height:           ScreenTools.defaultFontPixelHeight * 10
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

    property real lw: ScreenTools.defaultFontPixelWidth * 16
}
