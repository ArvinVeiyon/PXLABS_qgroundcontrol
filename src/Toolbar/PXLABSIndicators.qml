import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QGroundControl
import QGroundControl.Controls
import QGroundControl.PXLABS

Item {
    id: _root
    QGCPalette { id: qgcPal }
    implicitWidth: [pxMapRecChip, pxTrkChip, pxAirChip, pxWfbLinkChip, pxConnChip, pxAirTxChip, pxLabsChip]
                   .reduce((width, chip) => width + chip.width + chip.anchors.rightMargin, 0)
    // PXLABS: Air-TX temp state (companion only — relay is a passive receiver, no heat concern)
    property string _pxWifiTemp:     "—"
    property bool   _pxWifiFetch:    false
    property bool   _pxWifiEnabled:  false
    property int    _pxWifiInterval: 60

    // PXLABS: Connection status state
    property string _compStatus:        "—"   // "reachable" | "unreachable" | "—"
    property string _relayStatus:       "—"
    property bool   _statusFetch:       false
    property bool   _pxConnEnabled:     false
    property int    _pxConnInterval:    120

    // Background polls run at Background priority: they coalesce (no stacking),
    // yield to interactive commands, and are killed silently if a click preempts
    // them — so no busy-mutex or pending-retry bookkeeping is needed here.
    function _pxFetchWifi() {
        if (_pxWifiFetch) return
        _pxWifiFetch = true
        // Do NOT reset _pxWifiTemp — keep last known value; only the ↻ spinner reflects activity
        var req = Pxlabs.companion.wifiTemp()
        req.outputChanged.connect(function() {
            // Scan every line for a parseable number — robust to stderr mixed in
            var tlines = req.output.split('\n')
            for (var i = 0; i < tlines.length; i++) {
                var line = tlines[i].trim()
                if (line.length === 0) continue
                var v = parseFloat(line)
                if (!isNaN(v)) { _root._pxWifiTemp = line; return }
            }
        })
        // Genuine failure (not a silent preempt) with no value yet → mark N/A.
        req.failed.connect(function() { if (_root._pxWifiTemp === "—") _root._pxWifiTemp = "N/A" })
        req.completeChanged.connect(function() { if (req.complete) _root._pxWifiFetch = false })
    }
    function _fetchStatus() {
        if (_statusFetch) return
        _statusFetch = true
        var req = Pxlabs.status(true)
        req.outputChanged.connect(function() {
            var lines = req.output.split('\n')
            for (var i = 0; i < lines.length; i++) {
                var line = lines[i].trim()
                if (line.startsWith("COMPANION:"))  _root._compStatus  = line.substring(10)
                else if (line.startsWith("RELAY:")) _root._relayStatus = line.substring(6)
            }
        })
        req.completeChanged.connect(function() { if (req.complete) _root._statusFetch = false })
    }
    function _pxLoadSettings() {
        _pxWifiEnabled  = (QGroundControl.loadGlobalSetting("pxlabs_wifi_temp_enabled",  "false") === "true")
        const s = parseInt(QGroundControl.loadGlobalSetting("pxlabs_wifi_temp_interval", "60"))
        _pxWifiInterval = isNaN(s) ? 60 : Math.max(5, s)   // 5 s floor only — user controls the value

        _pxConnEnabled  = (QGroundControl.loadGlobalSetting("pxlabs_conn_check_enabled",  "false") === "true")
        const ci = parseInt(QGroundControl.loadGlobalSetting("pxlabs_conn_check_interval", "120"))
        _pxConnInterval = isNaN(ci) ? 120 : Math.max(5, ci)  // same
    }

    // Air-TX temp auto-poll — interval fully controlled by user setting
    Timer {
        interval: Math.max(5, _root._pxWifiInterval) * 1000
        repeat:   true
        running:  _root._pxWifiEnabled
        onTriggered: _root._pxFetchWifi()
    }
    // Connection status: one-shot 5 s after startup (lets wifi-temp finish first)
    Timer {
        id:       pxStatusStartupTimer
        interval: 8000
        repeat:   false
        running:  false
        onTriggered: _root._fetchStatus()
    }
    // Connection status: periodic check — interval + enable from user settings
    Timer {
        interval: Math.max(5, _root._pxConnInterval) * 1000
        repeat:   true
        running:  _root._pxConnEnabled
        onTriggered: _root._fetchStatus()
    }

    Component.onCompleted: {
        _pxLoadSettings()
        Qt.callLater(_pxFetchWifi)
        pxStatusStartupTimer.start()
    }
    //-- PXLABS: AIR + WFB LINK chips (left of the Comp/Relay chip). Live values
    //-- from the PxlabsLink TCP client; clicking either opens the standalone
    //-- PyQt WFB Link Monitor (deep-dive window, future antenna-tracker control).

    //-- PXLABS: "● MAP REC" — only while a mapping recording runs (or may run:
    //-- status unknown after one was started). Opens/closes the Fly View mini window.
    //-- Separate from QGC's own laptop-side FPV video record.
    Rectangle {
        id:                     pxMapRecChip
        z:                      20
        readonly property var   rec:   mainWindow.mappingRecorder
        readonly property bool  shown: rec !== null && rec !== undefined && rec.showChip
        visible:                shown
        anchors.right:          pxTrkChip.left
        anchors.rightMargin:    shown ? ScreenTools.defaultFontPixelWidth * 0.6 : 0
        anchors.verticalCenter: parent.verticalCenter
        height:                 ScreenTools.defaultFontPixelHeight * 2.0
        width:                  shown ? pxMapRecLabel.implicitWidth + ScreenTools.defaultFontPixelWidth * 2.4 : 0
        radius:                 height * 0.3
        color:                  shown && rec.healthBad ? "#5A1414" : "#4A3008"
        border.color:           shown && rec.healthBad ? qgcPal.colorRed : qgcPal.colorOrange
        border.width:           1

        QGCLabel {
            id:               pxMapRecLabel
            anchors.centerIn: parent
            // A pending Stop is unconfirmed: never claim plain REC then (Codex R5-1).
            text:             !pxMapRecChip.shown ? ""
                              : pxMapRecChip.rec.stopping ? qsTr("■ MAP STOPPING…")
                              : pxMapRecChip.rec.recState === "recording" ? qsTr("● MAP REC") : qsTr("● MAP REC ?")
            color:            qgcPal.text
            font.pointSize:   ScreenTools.defaultFontPointSize
            font.bold:        true
        }

        SequentialAnimation on opacity {
            running: pxMapRecChip.shown
            loops:   Animation.Infinite
            NumberAnimation { to: 0.55; duration: 700 }
            NumberAnimation { to: 1.0;  duration: 700 }
        }

        MouseArea {
            anchors.fill: parent
            cursorShape:  Qt.PointingHandCursor
            // Toggle the Fly View mini window; from another view, go to Fly and open it.
            onClicked: {
                if (pxMapRecChip.rec.hudOpen) { pxMapRecChip.rec.hudOpen = false }
                else {
                    pxMapRecChip.rec.hudOpen = true
                    // Opening the window is local; switching view respects navigation blocks.
                    if (mainWindow.allowViewSwitch()) mainWindow.showFlyView()
                }
            }
        }
    }

    //-- PXLABS: antenna tracker status (read only). Click opens Tracker Station, where all control stays.
    Rectangle {
        id:                     pxTrkChip
        z:                      20
        readonly property string st: PxlabsTracker.state
        readonly property bool   good: st === "TRACKING"
        readonly property bool   idle: st === "READY"
        function label() {
            if (!PxlabsTracker.live) return qsTr("TRK OFF")
            let t = good ? qsTr("TRK") : idle ? qsTr("TRK READY")
                  : st === "NEEDS_ZERO" ? qsTr("TRK SET ZERO") : st === "NEEDS_HOME" ? qsTr("TRK SET HOME")
                  : st === "NEEDS_ALIGN" ? qsTr("TRK SET NORTH") : st === "TRACKING_SIGNAL" ? qsTr("TRK SIGNAL")
                  : st === "SEARCHING" ? qsTr("TRK SEARCH") : st === "HOLD_NO_LINK" ? qsTr("TRK HOLD") : "TRK " + st
            if (!isNaN(PxlabsTracker.bearing))  t += " " + (Math.round(PxlabsTracker.bearing) % 360) + "°"
            if (!isNaN(PxlabsTracker.distance)) t += " " + (PxlabsTracker.distance < 1000 ? Math.round(PxlabsTracker.distance) + " m"
                                                                                       : (PxlabsTracker.distance / 1000).toFixed(1) + " km")
            return t
        }
        anchors.right:          pxAirChip.left
        anchors.rightMargin:    ScreenTools.defaultFontPixelWidth * 0.6
        anchors.verticalCenter: parent.verticalCenter
        height:                 ScreenTools.defaultFontPixelHeight * 2.0
        width:                  pxTrkRow.implicitWidth + ScreenTools.defaultFontPixelWidth * 2.4
        radius:                 height * 0.3
        color:                  qgcPal.toolbarBackground
        border.color:           qgcPal.text
        border.width:           1
        opacity:                0.92

        RowLayout {
            id:               pxTrkRow
            anchors.centerIn: parent
            spacing:          ScreenTools.defaultFontPixelWidth * 0.3

            QGCLabel {
                text:           "●"
                font.pointSize: ScreenTools.defaultFontPointSize
                color:          !PxlabsTracker.live ? qgcPal.colorGrey
                                : pxTrkChip.good || pxTrkChip.idle ? qgcPal.colorGreen : qgcPal.colorOrange
            }
            QGCLabel {
                text:           pxTrkChip.label()
                color:          qgcPal.text
                font.pointSize: ScreenTools.defaultFontPointSize
                font.bold:      true
            }
        }

        MouseArea {
            anchors.fill: parent
            cursorShape:  Qt.PointingHandCursor
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            // Left click opens the app; right click selects which app to open.
            onClicked: (mouse) => {
                if (mouse.button === Qt.RightButton) pxTrkFileDialog.openForLoad()
                else pxTrkChip.launch()
            }
        }

        function launch() {
            const err = PxlabsTracker.launchStation()
            if (err.length) {
                QGroundControl.showMessageDialog(_root, qsTr("Antenna tracker"), err + "\n\n" + qsTr("Select the app now?"),
                                                 Dialog.Yes | Dialog.No, function() { pxTrkFileDialog.openForLoad() })
            }
        }

        QGCFileDialog {
            id:          pxTrkFileDialog
            title:       qsTr("Select the Tracker Station app")
            nameFilters: [qsTr("Tracker Station (*.exe *.bat *.py)")]
            onAcceptedForLoad: (file) => {
                close()
                const err = PxlabsTracker.setStationApp(file)
                if (err.length) QGroundControl.showMessageDialog(_root, qsTr("Antenna tracker"), err)
                else pxTrkChip.launch()
            }
        }
    }

    Rectangle {
        id:                     pxAirChip
        z:                      20
        anchors.right:          pxWfbLinkChip.left
        anchors.rightMargin:    ScreenTools.defaultFontPixelWidth * 0.6
        anchors.verticalCenter: parent.verticalCenter
        height:                 ScreenTools.defaultFontPixelHeight * 2.0
        width:                  pxAirRow.implicitWidth + ScreenTools.defaultFontPixelWidth * 2.4
        radius:                 height * 0.3
        color:                  qgcPal.toolbarBackground
        border.color:           qgcPal.text
        border.width:           1
        opacity:                0.92

        RowLayout {
            id:               pxAirRow
            anchors.centerIn: parent
            spacing:          ScreenTools.defaultFontPixelWidth * 0.3

            QGCLabel {
                text:           "●"
                font.pointSize: ScreenTools.defaultFontPointSize
                color:          !PxlabsLink.live || PxlabsLink.airPct < 0 ? qgcPal.colorGrey :
                                PxlabsLink.airPct > 85                    ? qgcPal.colorRed  :
                                PxlabsLink.airPct > 60                    ? qgcPal.colorOrange : qgcPal.colorGreen
            }
            QGCLabel {
                text:           PxlabsLink.live && PxlabsLink.airPct >= 0
                                ? qsTr("AIR %1%").arg(PxlabsLink.airPct) : qsTr("AIR ––")
                color:          qgcPal.text
                font.pointSize: ScreenTools.defaultFontPointSize
                font.bold:      true
            }
        }

        MouseArea {
            anchors.fill: parent
            cursorShape:  Qt.PointingHandCursor
            onClicked:    PxlabsLink.launchMonitorApp()
        }
    }

    Rectangle {
        id:                     pxWfbLinkChip
        z:                      20
        anchors.right:          pxConnChip.left
        anchors.rightMargin:    ScreenTools.defaultFontPixelWidth * 0.6
        anchors.verticalCenter: parent.verticalCenter
        height:                 ScreenTools.defaultFontPixelHeight * 2.0
        width:                  pxWfbLinkRow.implicitWidth + ScreenTools.defaultFontPixelWidth * 2.4
        radius:                 height * 0.3
        color:                  qgcPal.toolbarBackground
        border.color:           qgcPal.text
        border.width:           1
        opacity:                0.92

        RowLayout {
            id:               pxWfbLinkRow
            anchors.centerIn: parent
            spacing:          ScreenTools.defaultFontPixelWidth * 0.3

            QGCLabel {
                text:           "●"
                font.pointSize: ScreenTools.defaultFontPointSize
                color:          PxlabsLink.state === "GOOD" ? qgcPal.colorGreen  :
                                PxlabsLink.state === "WARN" ? qgcPal.colorOrange :
                                PxlabsLink.state === "CRIT" ? qgcPal.colorRed    : qgcPal.colorGrey
            }
            QGCLabel {
                text:           PxlabsLink.live ? qsTr("WFB %1%").arg(PxlabsLink.linkPct) : qsTr("WFB ––")
                color:          qgcPal.text
                font.pointSize: ScreenTools.defaultFontPointSize
                font.bold:      true
            }
        }

        MouseArea {
            anchors.fill: parent
            cursorShape:  Qt.PointingHandCursor
            onClicked:    PxlabsLink.launchMonitorApp()
        }
    }

    //-------------------------------------------------------------------------
    //-- PXLABS: Connection Status Chip (Companion + Relay, left of Air-TX chip)
    Rectangle {
        id:                     pxConnChip
        z:                      20
        anchors.right:          pxAirTxChip.left
        anchors.rightMargin:    ScreenTools.defaultFontPixelWidth * 0.6
        anchors.verticalCenter: parent.verticalCenter
        height:                 ScreenTools.defaultFontPixelHeight * 2.0
        width:                  pxConnRow.implicitWidth + ScreenTools.defaultFontPixelWidth * 2.4
        radius:                 height * 0.3
        color:                  qgcPal.toolbarBackground
        border.color:           qgcPal.text
        border.width:           1
        opacity:                0.92

        RowLayout {
            id:               pxConnRow
            anchors.centerIn: parent
            spacing:          ScreenTools.defaultFontPixelWidth * 0.8

            // Companion status
            RowLayout {
                spacing: ScreenTools.defaultFontPixelWidth * 0.3
                QGCLabel {
                    text:           "●"
                    color:          _root._compStatus === "reachable"   ? qgcPal.colorGreen :
                                    _root._compStatus === "unreachable" ? qgcPal.colorRed   : qgcPal.colorGrey
                    font.pointSize: ScreenTools.defaultFontPointSize
                }
                QGCLabel {
                    text:           "Comp"
                    color:          qgcPal.text
                    font.pointSize: ScreenTools.defaultFontPointSize
                    font.bold:      true
                }
            }

            // Divider
            Rectangle {
                width:   1
                height:  ScreenTools.defaultFontPixelHeight * 1.0
                color:   qgcPal.text
                opacity: 0.3
            }

            // Relay status
            RowLayout {
                spacing: ScreenTools.defaultFontPixelWidth * 0.3
                QGCLabel {
                    text:           "●"
                    color:          _root._relayStatus === "reachable"   ? qgcPal.colorGreen :
                                    _root._relayStatus === "unreachable" ? qgcPal.colorRed   : qgcPal.colorGrey
                    font.pointSize: ScreenTools.defaultFontPointSize
                }
                QGCLabel {
                    text:           Pxlabs.station === "wsl" ? "WSL" : "Relay"
                    color:          qgcPal.text
                    font.pointSize: ScreenTools.defaultFontPointSize
                    font.bold:      true
                }
            }

            // Refresh spinner
            QGCLabel {
                text:           _root._statusFetch ? "…" : "↻"
                color:          qgcPal.colorGrey
                font.pointSize: ScreenTools.defaultFontPointSize
            }
        }

        MouseArea {
            anchors.fill: parent
            cursorShape:  Qt.PointingHandCursor
            onClicked:    _root._fetchStatus()
        }
    }

    //-------------------------------------------------------------------------
    //-- PXLABS: Air-TX Temp Chip (left of PXLABS brand chip)
    Rectangle {
        id:                     pxAirTxChip
        z:                      20
        anchors.right:          pxLabsChip.left
        anchors.rightMargin:    ScreenTools.defaultFontPixelWidth * 0.6
        anchors.verticalCenter: parent.verticalCenter
        height:                 ScreenTools.defaultFontPixelHeight * 2.0
        width:                  Math.max(pxAirTxRow.implicitWidth + ScreenTools.defaultFontPixelWidth * 2.4,
                                         ScreenTools.defaultFontPixelWidth * 11)
        radius:                 height * 0.3
        color:                  qgcPal.toolbarBackground
        border.color:           qgcPal.text
        border.width:           1
        opacity:                0.92

        RowLayout {
            id:               pxAirTxRow
            anchors.centerIn: parent
            spacing:          ScreenTools.defaultFontPixelWidth * 0.5

            QGCLabel {
                text: {
                    const v = parseFloat(_root._pxWifiTemp)
                    return isNaN(v) ? ("Air-TX  " + _root._pxWifiTemp)
                                    : ("Air-TX  " + _root._pxWifiTemp + " °C")
                }
                color: {
                    const v = parseFloat(_root._pxWifiTemp)
                    if (isNaN(v))  return qgcPal.colorGrey
                    if (v >= 75)   return qgcPal.colorRed
                    if (v >= 60)   return qgcPal.colorOrange
                    return qgcPal.colorGreen
                }
                font.pointSize: ScreenTools.defaultFontPointSize
                font.bold:      true
            }

            QGCLabel {
                text:           _root._pxWifiFetch ? "…" : "↻"
                color:          qgcPal.colorGrey
                font.pointSize: ScreenTools.defaultFontPointSize
            }
        }

        MouseArea {
            anchors.fill: parent
            cursorShape:  Qt.PointingHandCursor
            onClicked:    _root._pxFetchWifi()
        }
    }

    //-------------------------------------------------------------------------
    //-- PXLABS: Brand chip — between Air-TX and PX4 logo
    Rectangle {
        id:                     pxLabsChip
        z:                      20
        anchors.right:          parent.right
        anchors.rightMargin:    ScreenTools.defaultFontPixelWidth * 0.8
        anchors.verticalCenter: parent.verticalCenter
        height:                 ScreenTools.defaultFontPixelHeight * 2.0
        width:                  pxLabsRow.implicitWidth + ScreenTools.defaultFontPixelWidth * 2.0
        radius:                 height * 0.3
        border.width:           1
        border.color:           Qt.rgba(0.3, 0.6, 1.0, 0.7)
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0; color: Qt.rgba(0.10, 0.18, 0.38, 0.95) }
            GradientStop { position: 1.0; color: Qt.rgba(0.06, 0.10, 0.24, 0.95) }
        }

        RowLayout {
            id:               pxLabsRow
            anchors.centerIn: parent
            spacing:          ScreenTools.defaultFontPixelWidth * 0.15

            QGCLabel {
                text:           "PX"
                color:          "#FFD700"
                font.pointSize: ScreenTools.defaultFontPointSize
                font.bold:      true
            }
            QGCLabel {
                text:           "Labs"
                color:          "#8BBFFF"
                font.pointSize: ScreenTools.defaultFontPointSize
                font.bold:      true
            }
        }
    }
}
