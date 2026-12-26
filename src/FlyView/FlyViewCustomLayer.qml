/****************************************************************************
 *
 * PXLABS G-Control — FlyView custom layer
 * - "System Control" panel (Companion + Relay power/SSH + WFB mode)
 *   Fixed to right edge, resizable via edge/corner handles.
 * - Draggable camera-switch panel (drag via header only)
 * - Wi-Fi Temp chip lives in FlyViewToolBar.qml (toolbar, left of PX4 logo)
 *
 ****************************************************************************/

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQml.Models

import QGroundControl
import QGroundControl.Controls
import QGroundControl.FlightMap
import QGroundControl.PXLABS

Item {
    id: _root

    readonly property rect cameraRect: cameraPanel.visible ? Qt.rect(x + cameraPanel.x, y + cameraPanel.y, cameraPanel.width, cameraPanel.height) : Qt.rect(0, 0, 0, 0)
    property var parentToolInsets
    property var totalToolInsets:   _toolInsets
    property var mapControl
    property real topReserved: 0            // the camera buttons at the right edge end here: never cover them

    // -----------------------------------------------------------------------
    // State
    // -----------------------------------------------------------------------
    property bool   _panelInitDone:   false
    // While QGC asks to confirm a guided action (slider), our movable panels step aside: never over it.
    readonly property bool _guidedUp: globals.guidedControllerFlyView ? globals.guidedControllerFlyView.guidedUIVisible === true : false
    property bool   _rightPanelOpen:  false
    // WFB mode: "standalone" | "cluster" | "" — never persisted, always fetched fresh
    property string _wfbMode:        ""
    property bool   _wfbStatusFetch: false   // true while querying relay wfb status
    property bool   _wfbInitFetched: false   // true after first fetch since app start

    // Fetch WFB mode once the first time the panel is opened
    property bool panelOpenWatcher: _rightPanelOpen
    onPanelOpenWatcherChanged: {
        if (panelOpenWatcher && !_wfbInitFetched)
            Qt.callLater(_checkWfbMode)
    }

    // Panel status (SSH / other panel commands)
    property string _panelStatus: ""
    property bool   _panelBusy:   false   // a panel command is in flight

    // Camera inventory (vision_config_manager v2 via `companion camera-list`)
    property var    _cameras:         []     // [{id, dev, hw_name, alias, streamable, role_lock}]
    property string _activePrimary:   ""     // stable id (or raw dev) from `active`
    property string _activeSecondary: ""
    property bool   _camListBusy:     false
    property bool   _camListFetched:  false  // first fetch since app start done
    property string _camStatus:       ""

    // Auto-clear status 2.5 s after a successful command
    Timer {
        id:       _panelStatusClearTimer
        interval: 2500
        repeat:   false
        onTriggered: _root._panelStatus = ""
    }

    readonly property real _pad:     ScreenTools.defaultFontPixelWidth
    readonly property real _rpWidth: ScreenTools.defaultFontPixelWidth * 28   // default content width
    readonly property real _tabW:    ScreenTools.defaultFontPixelWidth * 2.2
    readonly property real _btnH:    ScreenTools.defaultFontPixelHeight * 2.5
    readonly property real _sshBtnH: ScreenTools.defaultFontPixelHeight * 2.2

    // Resizable panel geometry
    property real   _rpContentW:     ScreenTools.defaultFontPixelWidth * 28
    readonly property real _rpMinW:  ScreenTools.defaultFontPixelWidth * 18
    readonly property real _rpMinH:  ScreenTools.defaultFontPixelHeight * 15
    readonly property real _rpHdrH:  ScreenTools.defaultFontPixelHeight * 2.5   // header height
    // Camera panel
    readonly property real _camW:    ScreenTools.defaultFontPixelWidth  * 28
    readonly property real _camBtnH: ScreenTools.defaultFontPixelHeight * 2.4

    // -----------------------------------------------------------------------
    // WFB post-switch check timer (waits for relay switch to settle)
    // -----------------------------------------------------------------------
    Timer {
        id:       wfbCheckTimer
        interval: 4000
        repeat:   false
        onTriggered: _root._checkWfbMode()
    }

    // -----------------------------------------------------------------------
    // Helpers — camera panel
    // -----------------------------------------------------------------------
    function _clamp(p) {
        if (!p) return
        if (p.x < 0)                    p.x = 0
        if (p.y < 0)                    p.y = 0
        if (p.x + p.width  > width)     p.x = Math.max(0, width  - p.width)
        if (p.y + p.height > height)    p.y = Math.max(0, height - p.height)
    }

    function _defaultCamX() { return _pad * 2 }
    function _defaultCamY() {
        return Math.max(0, _root.height - cameraPanel.height
                           - _toolInsets.bottomEdgeLeftInset - _pad * 4)
    }

    function _savePos() {
        if (!_panelInitDone) return
        QGroundControl.saveGlobalSetting("pxlabs_cam_x", Math.round(cameraPanel.x).toString())
        QGroundControl.saveGlobalSetting("pxlabs_cam_y", Math.round(cameraPanel.y).toString())
    }

    function _restorePos() {
        const cx = parseInt(QGroundControl.loadGlobalSetting("pxlabs_cam_x", "-1"))
        const cy = parseInt(QGroundControl.loadGlobalSetting("pxlabs_cam_y", "-1"))
        cameraPanel.x = (cx >= 0) ? cx : _defaultCamX()
        cameraPanel.y = (cy >= 0) ? cy : _defaultCamY()
        _clamp(cameraPanel)
        _panelInitDone = true
        _savePos()
    }

    // -----------------------------------------------------------------------
    // Helpers — System Control panel layout
    // -----------------------------------------------------------------------
    // Position panel flush against right edge
    function _updateRpX() {
        rightPanel.x = Math.max(0, _root.width - rightPanel.width)
    }

    function _saveRpLayout() {
        if (!_panelInitDone) return
        QGroundControl.saveGlobalSetting("pxlabs_rp_y", Math.round(rightPanel.y).toString())
        QGroundControl.saveGlobalSetting("pxlabs_rp_w", Math.round(_rpContentW).toString())
        QGroundControl.saveGlobalSetting("pxlabs_rp_h", Math.round(rightPanel.height).toString())
    }

    function _restoreRpLayout() {
        const sy = parseInt(QGroundControl.loadGlobalSetting("pxlabs_rp_y", "-1"))
        const sw = parseInt(QGroundControl.loadGlobalSetting("pxlabs_rp_w", "-1"))
        const sh = parseInt(QGroundControl.loadGlobalSetting("pxlabs_rp_h", "-1"))
        _rpContentW       = (sw >= _rpMinW) ? sw : _rpWidth
        const defH        = Math.max(_rpMinH,
                                     _root.height
                                     - _toolInsets.topEdgeRightInset
                                     - _toolInsets.bottomEdgeRightInset
                                     - ScreenTools.defaultFontPixelHeight * 7)
        rightPanel.height = (sh >= _rpMinH) ? sh : defH
        rightPanel.y      = (sy >= 0) ? sy : (_toolInsets.topEdgeRightInset + ScreenTools.defaultFontPixelHeight * 7)
        _fitRp()
        _updateRpX()
    }

    // Highest allowed top edge: below the camera buttons, unless the window is too low for that
    readonly property real _rpTop: topReserved > 0 ? Math.max(0, Math.min(topReserved + _pad, height - _rpMinH)) : 0
    on_RpTopChanged: if (_panelInitDone) _fitRp()      // the buttons appear when a vehicle connects

    // Below the camera buttons and, if there is room, above the instruments
    function _fitRp() {
        const room = _root.height - Math.max(rightPanel.y, _rpTop) - _toolInsets.bottomEdgeRightInset
        rightPanel.height = Math.max(_rpMinH, Math.min(rightPanel.height, room))
        _clampRpY()
    }

    // Clamp Y only — X is always determined by side
    function _clampRpY() {
        rightPanel.y = Math.max(_rpTop, Math.min(rightPanel.y, _root.height - rightPanel.height))
    }

    // -----------------------------------------------------------------------
    // Other helpers
    // -----------------------------------------------------------------------
    // reqFactory is a function that issues the facade call — deferred so the
    // command only fires when the user confirms.
    function _powerActionBlocked() {
        const vehicles = QGroundControl.multiVehicleManager.vehicles
        for (let i = 0; i < vehicles.count; ++i) {
            const vehicle = vehicles.get(i)
            if (vehicle && vehicle.armed) {
                _panelStatus = qsTr("Power action blocked while a vehicle is armed.")
                return true
            }
        }
        return false
    }

    function _confirm(title, msg, reqFactory, statusMsg, doneMsg) {
        if (_powerActionBlocked()) {
            return
        }
        QGroundControl.showMessageDialog(_root, title, msg, Dialog.Yes | Dialog.No, function() {
            if (!_powerActionBlocked()) {
                _runPanelCmd(reqFactory(), statusMsg, doneMsg)
            }
        })
    }

    // Wire a facade request to the panel status line. doneMsg (optional) is
    // shown on success before the status auto-clears.
    function _runPanelCmd(req, statusMsg, doneMsg) {
        _panelStatus = statusMsg
        _panelBusy   = true
        req.outputChanged.connect(function() {
            var t = req.output.trim()
            if (t.length > 0) _root._panelStatus = t
        })
        req.succeeded.connect(function() {
            if (doneMsg) _root._panelStatus = doneMsg
            _panelStatusClearTimer.restart()
        })
        req.failed.connect(function(errorText) { _root._panelStatus = "✗ Error: " + errorText })
        req.completeChanged.connect(function() { if (req.complete) _root._panelBusy = false })
        return req
    }

    // -----------------------------------------------------------------------
    // Helpers — camera inventory
    // -----------------------------------------------------------------------
    function _camName(c) {
        return (c.alias && c.alias.length > 0) ? c.alias : (c.hw_name || c.dev || c.id)
    }

    // `active` values may be a stable id or a raw /dev/videoN — match either.
    function _camIsActive(c, activeKey) {
        return activeKey.length > 0 && (activeKey === c.id || activeKey === c.dev)
    }

    function _refreshCameras(background) {
        if (_camListBusy) return
        var silent      = (background === true)   // polls fail quietly; buttons report
        _camListBusy    = true
        _camListFetched = true
        if (!silent) _camStatus = "Loading cameras…"
        var req = Pxlabs.companion.cameraList(silent)
        req.succeeded.connect(function() {
            // Output can carry SSH/sudo noise around the JSON — extract the object.
            var t = req.output
            var s = t.indexOf("{"), e = t.lastIndexOf("}")
            if (s < 0 || e <= s) { if (!silent) _root._camStatus = "✗ No camera data"; return }
            try {
                var obj  = JSON.parse(t.substring(s, e + 1))
                var cams = obj.cameras || []
                _root._cameras         = cams
                _root._activePrimary   = (obj.active && obj.active.primary)   ? obj.active.primary   : ""
                _root._activeSecondary = (obj.active && obj.active.secondary) ? obj.active.secondary : ""
                _root._camStatus       = (cams.length === 0 && !silent) ? "No streamable cameras" : ""
            } catch (err) {
                if (!silent) _root._camStatus = "✗ Bad camera list JSON"
            }
        })
        req.failed.connect(function(errorText) { if (!silent) _root._camStatus = "✗ " + errorText })
        req.completeChanged.connect(function() { if (req.complete) _root._camListBusy = false })
    }

    // RC CH9 switches cameras outside QGC (companion Phase D) — re-sync the
    // ●/◪ markers periodically so the panel reflects reality, not just our
    // own applies. Background priority: coalesced, yields to user commands.
    Timer {
        interval: 60000
        repeat:   true
        running:  true
        onTriggered: _root._refreshCameras(true)
    }

    // Apply primary (optionally keeping/setting secondary), then re-sync `active`.
    // Status goes to the camera panel's own line — guard refusals and role_lock
    // warnings from the companion arrive on stdout and land there verbatim.
    function _applyCamera(primaryId, secondaryId, label) {
        _camStatus = "Applying " + label + "…"
        var req = Pxlabs.companion.applyCamera(primaryId, secondaryId || "")
        req.succeeded.connect(function() {
            var t = req.output.trim()
            _root._camStatus = (t.indexOf("WARNING") >= 0) ? t : ("✓ " + label)
            _camStatusClearTimer.restart()
            _root._refreshCameras(true)
        })
        req.failed.connect(function(errorText) {
            var t = req.output.trim()
            _root._camStatus = "✗ " + (t.length > 0 ? t : errorText)
        })
    }

    Timer {
        id:       _camStatusClearTimer
        interval: 4000
        repeat:   false
        onTriggered: _root._camStatus = ""
    }

    // Background poll of relay WFB mode → parse SA/CA into _wfbMode.
    function _checkWfbMode() {
        if (_wfbStatusFetch) return
        _wfbInitFetched = true
        _wfbStatusFetch = true
        var req = Pxlabs.relay.wfbRefresh(true)   // background; outputs SA:.../CA:...
        req.outputChanged.connect(function() {
            var saMatch = req.output.match(/^SA:(\S+)/m)
            var caMatch = req.output.match(/^CA:(\S+)/m)
            if (saMatch && caMatch) {
                var sa = saMatch[1]
                var ca = caMatch[1]
                var newMode = ""
                if (sa === "active" && ca !== "active")       newMode = "standalone"
                else if (ca === "active" && sa !== "active")  newMode = "cluster"
                else if (sa === "active" && ca === "active")  newMode = "standalone"
                if (newMode !== "") _root._wfbMode = newMode
            }
        })
        req.completeChanged.connect(function() { if (req.complete) _root._wfbStatusFetch = false })
    }

    // -----------------------------------------------------------------------
    // Tool insets — pass-through
    // -----------------------------------------------------------------------
    QGCToolInsets {
        id:                     _toolInsets
        leftEdgeTopInset:       parentToolInsets.leftEdgeTopInset
        leftEdgeCenterInset:    parentToolInsets.leftEdgeCenterInset
        leftEdgeBottomInset:    parentToolInsets.leftEdgeBottomInset
        rightEdgeTopInset:      parentToolInsets.rightEdgeTopInset
        rightEdgeCenterInset:   parentToolInsets.rightEdgeCenterInset
        rightEdgeBottomInset:   parentToolInsets.rightEdgeBottomInset
        topEdgeLeftInset:       parentToolInsets.topEdgeLeftInset
        topEdgeCenterInset:     parentToolInsets.topEdgeCenterInset
        topEdgeRightInset:      parentToolInsets.topEdgeRightInset
        bottomEdgeLeftInset:    parentToolInsets.bottomEdgeLeftInset
        bottomEdgeCenterInset:  parentToolInsets.bottomEdgeCenterInset
        bottomEdgeRightInset:   parentToolInsets.bottomEdgeRightInset
    }

    // -----------------------------------------------------------------------
    // System Control panel — draggable + resizable
    // -----------------------------------------------------------------------
    Rectangle {
        id:     rightPanel
        z:      10
        visible: !_root._guidedUp
        x:      0          // managed by _restoreRpLayout
        y:      0          // managed by _restoreRpLayout
        width:  _rightPanelOpen ? _rpContentW + _tabW : _tabW
        height: 300        // managed by _restoreRpLayout

        // Closed: only the pull tab is seen, no strip down the edge
        color:        _rightPanelOpen ? Qt.rgba(0.04, 0.06, 0.10, 0.93) : "transparent"
        border.color: Qt.rgba(0.3, 0.6, 1.0, 0.18)
        border.width: _rightPanelOpen ? 1 : 0
        clip:         true
        onWidthChanged: _root._updateRpX()   // re-pin to edge when panel opens/closes

        // ── Pull tab (left edge when side=left, right edge when side=right) ─
        Rectangle {
            id:     pullTab
            width:  _tabW
            height: ScreenTools.defaultFontPixelHeight * 6.5
            radius: 3
            x:             parent.width - _tabW
            anchors.top:       parent.top
            anchors.topMargin: ScreenTools.defaultFontPixelHeight * 2
            color: tabMa.pressed       ? Qt.rgba(0.3,0.6,1.0,0.28) :
                   tabMa.containsMouse ? Qt.rgba(0.3,0.6,1.0,0.16) : Qt.rgba(1,1,1,0.06)
            border.color: Qt.rgba(0.3,0.6,1.0,0.35); border.width: 1

            Column {
                anchors.centerIn: parent
                spacing: 2

                QGCLabel {
                    visible:                  !_rightPanelOpen
                    anchors.horizontalCenter: parent.horizontalCenter
                    text:  _root._wfbMode === "standalone" ? "◉" :
                           _root._wfbMode === "cluster"    ? "⬡" : "⊙"
                    color: _root._wfbMode === "standalone" ? "#5AFF7A" :
                           _root._wfbMode === "cluster"    ? "#5AB4FF" : Qt.rgba(1,1,1,0.3)
                    font.pointSize: ScreenTools.smallFontPointSize
                }

                QGCLabel {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text:  _rightPanelOpen ? "›" : "‹"
                    color: "#8BBFFF"
                    font.pointSize: ScreenTools.defaultFontPointSize + 2
                    font.bold: true
                }
            }

            MouseArea {
                id: tabMa; anchors.fill: parent
                hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                onClicked: _rightPanelOpen = !_rightPanelOpen
            }
        }

        // ── Content (opposite side of pull tab) ───────────────────────────
        Item {
            id:             rpContent
            x:              0
            width:          parent.width - _tabW
            anchors.top:    parent.top
            anchors.bottom: parent.bottom
            visible:        _rightPanelOpen
            clip:           true

            // ── Header ──
            Item {
                id:     rpHeader
                width:  parent.width
                height: _rpHdrH

                RowLayout {
                    anchors { fill: parent; leftMargin: _pad * 0.6; rightMargin: _pad * 0.6 }
                    spacing: _pad * 0.4

                    QGCLabel {
                        text:           "⚡  System Control"
                        font.bold:      true
                        font.pointSize: ScreenTools.defaultFontPointSize + 0.5
                        color:          "#8BBFFF"
                        Layout.fillWidth: true
                    }
                    QGCLabel {
                        text:           "⤢"
                        color:          Qt.rgba(0.5, 0.7, 1.0, 0.4)
                        font.pointSize: ScreenTools.smallFontPointSize
                    }
                }
            }

            // Header separator
            Rectangle {
                id:     rpSep
                width:  parent.width
                height: 1
                anchors.top: rpHeader.bottom
                color:       Qt.rgba(0.3, 0.6, 1.0, 0.35)
            }

            // ── Scrollable content ──
            Flickable {
                anchors.top:    rpSep.bottom
                anchors.left:   parent.left
                anchors.right:  parent.right
                anchors.bottom: parent.bottom
                contentHeight:  panelCol.implicitHeight + _pad * 2
                contentWidth:   width
                flickableDirection: Flickable.VerticalFlick
                clip: true

                ColumnLayout {
                    id:              panelCol
                    width:           parent.width
                    anchors.top:     parent.top
                    anchors.left:    parent.left
                    anchors.right:   parent.right
                    anchors.margins: _pad
                    spacing:         _pad * 0.7

                    // ── Companion ──────────────────────────────────────
                    QGCLabel {
                        text: "Companion"
                        font.pointSize: ScreenTools.smallFontPointSize; font.bold: true
                        color: Qt.rgba(1,1,1,0.55); Layout.fillWidth: true; leftPadding: _pad * 0.3
                    }

                    // Restart Companion
                    Rectangle {
                        Layout.fillWidth: true; height: _btnH; radius: 5
                        gradient: Gradient { orientation: Gradient.Horizontal
                            GradientStop { position: 0.0; color: cmpRstMa.pressed?"#C88000":cmpRstMa.containsMouse?"#B07000":"#7A4E00" }
                            GradientStop { position: 1.0; color: cmpRstMa.pressed?"#A06800":cmpRstMa.containsMouse?"#8A5800":"#5A3800" } }
                        border.color: Qt.rgba(1,0.65,0,0.5); border.width: 1
                        RowLayout { anchors.centerIn: parent; spacing: _pad * 0.5
                            QGCLabel { text: "↺"; color: "white"; font.pointSize: ScreenTools.smallFontPointSize+1; font.bold: true }
                            QGCLabel { text: "Restart Companion"; color: "white"; font.pointSize: ScreenTools.smallFontPointSize; font.bold: true } }
                        MouseArea { id: cmpRstMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: _confirm("Companion Restart","Reboot companion now?",function(){return Pxlabs.companion.reboot()},"Restarting companion…","✓ Reboot command sent") }
                    }

                    // Shutdown Companion
                    Rectangle {
                        Layout.fillWidth: true; height: _btnH; radius: 5
                        gradient: Gradient { orientation: Gradient.Horizontal
                            GradientStop { position: 0.0; color: cmpShtMa.pressed?"#CC2222":cmpShtMa.containsMouse?"#B52020":"#7A1515" }
                            GradientStop { position: 1.0; color: cmpShtMa.pressed?"#AA1818":cmpShtMa.containsMouse?"#951818":"#5A0F0F" } }
                        border.color: Qt.rgba(1,0.2,0.2,0.5); border.width: 1
                        RowLayout { anchors.centerIn: parent; spacing: _pad * 0.5
                            QGCLabel { text: "⏻"; color: "white"; font.pointSize: ScreenTools.smallFontPointSize+1; font.bold: true }
                            QGCLabel { text: "Shutdown Companion"; color: "white"; font.pointSize: ScreenTools.smallFontPointSize; font.bold: true } }
                        MouseArea { id: cmpShtMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: _confirm("Companion Shutdown","Shutdown companion now?",function(){return Pxlabs.companion.shutdown()},"Shutting down companion…","✓ Shutdown command sent") }
                    }

                    // SSH Companion
                    Rectangle {
                        Layout.fillWidth: true; height: _sshBtnH; radius: 5
                        gradient: Gradient { orientation: Gradient.Horizontal
                            GradientStop { position: 0.0; color: cmpSshMa.pressed?"#1090A8":cmpSshMa.containsMouse?"#0C7890":"#065060" }
                            GradientStop { position: 1.0; color: cmpSshMa.pressed?"#0C7890":cmpSshMa.containsMouse?"#085870":"#043840" } }
                        border.color: Qt.rgba(0.1,0.8,1.0,0.5); border.width: 1
                        RowLayout { anchors.centerIn: parent; spacing: _pad * 0.5
                            QGCLabel { text: ">_"; color: "#7EEEFF"; font.pointSize: ScreenTools.smallFontPointSize; font.bold: true; font.family: "Courier New" }
                            QGCLabel { text: "SSH Companion"; color: "white"; font.pointSize: ScreenTools.smallFontPointSize; font.bold: true } }
                        MouseArea { id: cmpSshMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: _runPanelCmd(Pxlabs.companion.sshTerminal(), "Opening SSH terminal…", "✓ Terminal opened") }
                    }

                    Rectangle { Layout.fillWidth: true; height: 1; color: Qt.rgba(1,1,1,0.08) }

                    // ── Relay Station ───────────────────────────────────
                    QGCLabel {
                        text: Pxlabs.station === "wsl" ? "WSL Station" : "Relay Station"
                        font.pointSize: ScreenTools.smallFontPointSize; font.bold: true
                        color: Qt.rgba(1,1,1,0.55); Layout.fillWidth: true; leftPadding: _pad * 0.3
                    }

                    // WSL Station: no reboot / shutdown (it is this PC's own Linux), a repair instead
                    QGCButton {
                        Layout.fillWidth: true
                        visible: Pxlabs.station === "wsl"
                        enabled: !_root._panelBusy
                        text: qsTr("Repair link")
                        onClicked: _runPanelCmd(Pxlabs.wslRepair(), qsTr("Repairing: up to two minutes…"), qsTr("✓ All parts run"))
                    }

                    // Restart Relay
                    Rectangle {
                        visible: Pxlabs.station !== "wsl"
                        Layout.fillWidth: true; height: _btnH; radius: 5
                        gradient: Gradient { orientation: Gradient.Horizontal
                            GradientStop { position: 0.0; color: relRstMa.pressed?"#C88000":relRstMa.containsMouse?"#B07000":"#7A4E00" }
                            GradientStop { position: 1.0; color: relRstMa.pressed?"#A06800":relRstMa.containsMouse?"#8A5800":"#5A3800" } }
                        border.color: Qt.rgba(1,0.65,0,0.5); border.width: 1
                        RowLayout { anchors.centerIn: parent; spacing: _pad * 0.5
                            QGCLabel { text: "↺"; color: "white"; font.pointSize: ScreenTools.smallFontPointSize+1; font.bold: true }
                            QGCLabel { text: "Restart Relay"; color: "white"; font.pointSize: ScreenTools.smallFontPointSize; font.bold: true } }
                        MouseArea { id: relRstMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: _confirm("Relay Restart","Reboot relay station now?",function(){return Pxlabs.relay.reboot()},"Restarting relay…","✓ Reboot command sent") }
                    }

                    // Shutdown Relay
                    Rectangle {
                        visible: Pxlabs.station !== "wsl"
                        Layout.fillWidth: true; height: _btnH; radius: 5
                        gradient: Gradient { orientation: Gradient.Horizontal
                            GradientStop { position: 0.0; color: relShtMa.pressed?"#CC2222":relShtMa.containsMouse?"#B52020":"#7A1515" }
                            GradientStop { position: 1.0; color: relShtMa.pressed?"#AA1818":relShtMa.containsMouse?"#951818":"#5A0F0F" } }
                        border.color: Qt.rgba(1,0.2,0.2,0.5); border.width: 1
                        RowLayout { anchors.centerIn: parent; spacing: _pad * 0.5
                            QGCLabel { text: "⏻"; color: "white"; font.pointSize: ScreenTools.smallFontPointSize+1; font.bold: true }
                            QGCLabel { text: "Shutdown Relay"; color: "white"; font.pointSize: ScreenTools.smallFontPointSize; font.bold: true } }
                        MouseArea { id: relShtMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: _confirm("Relay Shutdown","Shutdown relay station now?",function(){return Pxlabs.relay.shutdown()},"Shutting down relay…","✓ Shutdown command sent") }
                    }

                    // SSH Relay
                    Rectangle {
                        Layout.fillWidth: true; height: _sshBtnH; radius: 5
                        gradient: Gradient { orientation: Gradient.Horizontal
                            GradientStop { position: 0.0; color: relSshMa.pressed?"#1090A8":relSshMa.containsMouse?"#0C7890":"#065060" }
                            GradientStop { position: 1.0; color: relSshMa.pressed?"#0C7890":relSshMa.containsMouse?"#085870":"#043840" } }
                        border.color: Qt.rgba(0.1,0.8,1.0,0.5); border.width: 1
                        RowLayout { anchors.centerIn: parent; spacing: _pad * 0.5
                            QGCLabel { text: ">_"; color: "#7EEEFF"; font.pointSize: ScreenTools.smallFontPointSize; font.bold: true; font.family: "Courier New" }
                            QGCLabel { text: Pxlabs.station === "wsl" ? "SSH WSL Station" : "SSH Relay"; color: "white"; font.pointSize: ScreenTools.smallFontPointSize; font.bold: true } }
                        MouseArea { id: relSshMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: _runPanelCmd(Pxlabs.relay.sshTerminal(), "Opening SSH terminal…", "✓ Terminal opened") }
                    }

                    Rectangle { Layout.fillWidth: true; height: 1; color: Qt.rgba(1,1,1,0.08) }

                    // ── WFB Mode ────────────────────────────────────────
                    RowLayout {
                        Layout.fillWidth: true; spacing: _pad * 0.4
                        QGCLabel {
                            text: "WFB Mode"
                            font.pointSize: ScreenTools.smallFontPointSize; font.bold: true
                            color: Qt.rgba(1,1,1,0.55); leftPadding: _pad * 0.3; Layout.fillWidth: true
                        }
                        Rectangle {
                            width: ScreenTools.defaultFontPixelWidth * 8; height: ScreenTools.defaultFontPixelHeight * 1.5; radius: 4
                            color: rRefMa.pressed ? Qt.rgba(0.3,0.5,0.8,0.4) : rRefMa.containsMouse ? Qt.rgba(0.3,0.5,0.8,0.25) : Qt.rgba(0.2,0.3,0.5,0.18)
                            border.color: Qt.rgba(0.3,0.6,1.0,0.5); border.width: 1
                            QGCLabel { anchors.centerIn: parent; text: _root._wfbStatusFetch ? "…" : "↻ Refresh"
                                color: "#8BBFFF"; font.pointSize: ScreenTools.smallFontPointSize; font.bold: true }
                            MouseArea { id: rRefMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: _root._checkWfbMode() }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: _pad * 0.6

                        // Standalone
                        Rectangle {
                            Layout.fillWidth: true; height: _btnH; radius: 5
                            property bool _active: _root._wfbMode === "standalone"
                            gradient: Gradient { orientation: Gradient.Horizontal
                                GradientStop { position: 0.0; color: wfbSaMa.pressed?"#22903A":wfbSaMa.containsMouse?"#1A7530":parent._active?"#1A6E28":"#0D3D17" }
                                GradientStop { position: 1.0; color: wfbSaMa.pressed?"#1A7830":wfbSaMa.containsMouse?"#155E26":parent._active?"#145820":"#092E11" } }
                            border.color: parent._active ? Qt.rgba(0.2,1.0,0.4,0.9) : Qt.rgba(0.2,0.85,0.4,0.4)
                            border.width: parent._active ? 2 : 1
                            ColumnLayout {
                                anchors.centerIn: parent; spacing: 1
                                QGCLabel { Layout.alignment: Qt.AlignHCenter; text: "◉  Standalone"; color: "white"; font.pointSize: ScreenTools.smallFontPointSize; font.bold: true }
                                QGCLabel { visible: parent.parent._active; Layout.alignment: Qt.AlignHCenter; text: "● active"; color: "#5AFF7A"; font.pointSize: ScreenTools.smallFontPointSize - 1 }
                            }
                            MouseArea { id: wfbSaMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    // wfbModeSwitch carries per-mode RF profiles — both modes
                                    // share one wifibroadcast.cfg, so plain wfbSwitch would let
                                    // cluster inherit standalone's radio settings.
                                    _confirm(qsTr("Radio mode"), qsTr("Switch to Standalone? The radio link may drop."), function() {
                                        const request = Pxlabs.relay.wfbModeSwitch("standalone")
                                        request.succeeded.connect(function() { wfbCheckTimer.restart() })
                                        return request
                                    }, qsTr("Switching to Standalone…"), qsTr("Radio mode changed"))
                                }
                            }
                        }

                        // Cluster
                        Rectangle {
                            Layout.fillWidth: true; height: _btnH; radius: 5
                            property bool _active: _root._wfbMode === "cluster"
                            gradient: Gradient { orientation: Gradient.Horizontal
                                GradientStop { position: 0.0; color: wfbClMa.pressed?"#2264A8":wfbClMa.containsMouse?"#1A5290":parent._active?"#1A4E7A":"#0D2840" }
                                GradientStop { position: 1.0; color: wfbClMa.pressed?"#1A5494":wfbClMa.containsMouse?"#14407A":parent._active?"#15406E":"#092030" } }
                            border.color: parent._active ? Qt.rgba(0.2,0.7,1.0,0.9) : Qt.rgba(0.2,0.6,1.0,0.4)
                            border.width: parent._active ? 2 : 1
                            ColumnLayout {
                                anchors.centerIn: parent; spacing: 1
                                QGCLabel { Layout.alignment: Qt.AlignHCenter; text: "⬡  Cluster"; color: "white"; font.pointSize: ScreenTools.smallFontPointSize; font.bold: true }
                                QGCLabel { visible: parent.parent._active; Layout.alignment: Qt.AlignHCenter; text: "● active"; color: "#5AB4FF"; font.pointSize: ScreenTools.smallFontPointSize - 1 }
                            }
                            MouseArea { id: wfbClMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    _confirm(qsTr("Radio mode"), qsTr("Switch to Cluster? The radio link may drop."), function() {
                                        const request = Pxlabs.relay.wfbModeSwitch("cluster")
                                        request.succeeded.connect(function() { wfbCheckTimer.restart() })
                                        return request
                                    }, qsTr("Switching to Cluster…"), qsTr("Radio mode changed"))
                                }
                            }
                        }
                    }

                    Rectangle { Layout.fillWidth: true; height: 1; color: Qt.rgba(1,1,1,0.08) }

                    // ── Status ──────────────────────────────────────────
                    QGCLabel {
                        visible: _panelBusy || _panelStatus !== ""
                        text:    _panelBusy ? "Running…" : _panelStatus
                        color:   _panelBusy ? QGroundControl.globalPalette.colorOrange :
                                 _panelStatus.startsWith("✓") ? "#5AD65A" : "#FF7070"
                        font.pointSize: ScreenTools.smallFontPointSize
                        Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter
                    }
                }
            }
        }

        // ── Left-edge resize handle (right-side only — drag left to grow) ──
        MouseArea {
            id:              leftResizeHandle
            z:               6
            visible:         _rightPanelOpen
            width:           8
            preventStealing: true
            anchors { left: parent.left; top: parent.top; topMargin: _rpHdrH + 1; bottom: parent.bottom; bottomMargin: 10 }
            hoverEnabled: true
            cursorShape:  Qt.SizeHorCursor

            property real _pressGlobalX: 0
            property real _pressW:       0

            onPressed:  (mouse) => {
                var g       = mapToItem(_root, mouse.x, mouse.y)
                _pressGlobalX = g.x
                _pressW       = _root._rpContentW
            }
            onPositionChanged: (mouse) => {
                if (!pressed) return
                var gx    = mapToItem(_root, mouse.x, mouse.y).x
                var delta = gx - _pressGlobalX
                _root._rpContentW = Math.max(_root._rpMinW, Math.min(_pressW - delta, _root.width * 0.75))
                _root._updateRpX()
            }
            onReleased: { _root._saveRpLayout() }
        }

        // ── Bottom-edge resize handle ──────────────────────────────────────
        MouseArea {
            id:              bottomResizeHandle
            z:               6
            visible:         _rightPanelOpen
            height:          8
            preventStealing: true
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: 10 }
            hoverEnabled: true
            cursorShape:  Qt.SizeVerCursor

            property real _pressGlobalY: 0
            property real _pressH:       0

            onPressed:  (mouse) => {
                var g       = mapToItem(_root, mouse.x, mouse.y)
                _pressGlobalY = g.y
                _pressH       = rightPanel.height
            }
            onPositionChanged: (mouse) => {
                if (!pressed) return
                var gy   = mapToItem(_root, mouse.x, mouse.y).y
                var newH = Math.max(_root._rpMinH,
                           Math.min(_pressH + (gy - _pressGlobalY),
                                    _root.height - rightPanel.y))
                rightPanel.height = newH
            }
            onReleased: { _root._clampRpY(); _root._saveRpLayout() }
        }

        // ── Top-edge resize handle — drag up/down to move top edge ──────────
        MouseArea {
            id:              topResizeHandle
            z:               6
            visible:         _rightPanelOpen
            height:          8
            preventStealing: true
            anchors { left: parent.left; right: parent.right; top: parent.top; rightMargin: _tabW }
            hoverEnabled: true
            cursorShape:  Qt.SizeVerCursor

            property real _pressGlobalY: 0
            property real _pressH:       0
            property real _pressY:       0

            onPressed: (mouse) => {
                var g       = mapToItem(_root, mouse.x, mouse.y)
                _pressGlobalY = g.y
                _pressH       = rightPanel.height
                _pressY       = rightPanel.y
            }
            onPositionChanged: (mouse) => {
                if (!pressed) return
                var gy   = mapToItem(_root, mouse.x, mouse.y).y
                var dy   = gy - _pressGlobalY
                var newH = _pressH - dy
                var newY = _pressY + dy
                // clamp: height >= minimum
                if (newH < _root._rpMinH) {
                    newH = _root._rpMinH
                    newY = _pressY + _pressH - newH
                }
                // clamp: top edge stays below the camera buttons
                if (newY < _root._rpTop) {
                    newY = _root._rpTop
                    newH = _pressY + _pressH - newY
                }
                rightPanel.y      = newY
                rightPanel.height = newH
            }
            onReleased: { _root._saveRpLayout() }
        }

        // ── Bottom-left corner resize handle (right-side only) ────────────
        Rectangle {
            id:      cornerHandle
            z:       6
            visible: _rightPanelOpen
            width:   12; height: 12
            anchors { left: parent.left; bottom: parent.bottom }
            color:   cornerMa.containsMouse ? Qt.rgba(0.3,0.6,1.0,0.5)
                                            : Qt.rgba(0.3,0.6,1.0,0.18)
            radius:  2

            QGCLabel {
                anchors.centerIn: parent
                text:           "⤡"
                color:          Qt.rgba(0.6, 0.85, 1.0, 0.9)
                font.pointSize: ScreenTools.smallFontPointSize - 1
            }

            MouseArea {
                id:           cornerMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape:  Qt.SizeBDiagCursor

                property real _pressGlobalX: 0
                property real _pressGlobalY: 0
                property real _pressW:       0
                property real _pressH:       0
                property real _pressPanelX:  0

                onPressed:  (mouse) => {
                    var g       = mapToItem(_root, mouse.x, mouse.y)
                    _pressGlobalX = g.x
                    _pressGlobalY = g.y
                    _pressW       = _root._rpContentW
                    _pressH       = rightPanel.height
                    _pressPanelX  = rightPanel.x
                }
                onPositionChanged: (mouse) => {
                    if (!pressed) return
                    var g    = mapToItem(_root, mouse.x, mouse.y)
                    var dx   = g.x - _pressGlobalX
                    var dy   = g.y - _pressGlobalY
                    var newW = Math.max(_root._rpMinW, Math.min(_pressW - dx, _root.width * 0.75))
                    var newH = Math.max(_root._rpMinH,
                               Math.min(_pressH + dy, _root.height - rightPanel.y))
                    _root._rpContentW = newW
                    rightPanel.height = newH
                    _root._updateRpX()
                }
                onReleased: { _root._saveRpLayout() }
            }
        }

    }

    // -----------------------------------------------------------------------
    // Draggable camera-switch panel — drag via header label only
    // -----------------------------------------------------------------------
    Rectangle {
        id:      cameraPanel
        z:       5
        visible: !_root._guidedUp
        width:   _camW
        height:  camPanelCol.implicitHeight + _pad * 2
        color:   Qt.rgba(0.04, 0.06, 0.10, 0.88)
        radius:  6
        border.color: Qt.rgba(0.3, 0.7, 1.0, 0.35); border.width: 1

        onXChanged: { _root._clamp(cameraPanel); _root._savePos() }
        onYChanged: { _root._clamp(cameraPanel); _root._savePos() }

        ColumnLayout {
            id:              camPanelCol
            anchors.left:    parent.left
            anchors.right:   parent.right
            anchors.top:     parent.top
            anchors.margins: _pad
            spacing:         _pad * 0.7

            // Drag handle
            Item {
                Layout.fillWidth: true
                height: ScreenTools.defaultFontPixelHeight * 1.6
                QGCLabel {
                    anchors.centerIn: parent
                    text: "⋮⋮  Camera View  ⋮⋮"
                    font.pointSize: ScreenTools.smallFontPointSize; font.bold: true; color: "#8BBFFF"
                }
                MouseArea {
                    anchors.fill: parent
                    drag.target: cameraPanel; drag.axis: Drag.XAndYAxis
                    drag.minimumX: 0; drag.minimumY: 0
                    drag.maximumX: Math.max(0, _root.width  - cameraPanel.width)
                    drag.maximumY: Math.max(0, _root.height - cameraPanel.height)
                    cursorShape: drag.active ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                }
            }

            // Divider + refresh
            RowLayout {
                Layout.fillWidth: true
                spacing: _pad * 0.5

                Rectangle { Layout.fillWidth: true; height: 1; color: Qt.rgba(0.3,0.6,1.0,0.3) }

                Rectangle {
                    width: ScreenTools.defaultFontPixelHeight * 1.3
                    height: width; radius: 3
                    color: camRefMa.pressed ? Qt.rgba(0.3,0.6,1.0,0.5)
                         : camRefMa.containsMouse ? Qt.rgba(0.3,0.6,1.0,0.3) : Qt.rgba(0.3,0.6,1.0,0.12)
                    QGCLabel {
                        anchors.centerIn: parent
                        text: "↻"; color: "#8BBFFF"
                        font.pointSize: ScreenTools.smallFontPointSize
                    }
                    MouseArea {
                        id: camRefMa; anchors.fill: parent
                        hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        enabled: !_camListBusy
                        onClicked: _root._refreshCameras(false)
                    }
                }
            }

            // Dynamic camera list — one row per streamable camera.
            // ● = active primary, ◪ = active secondary (PiP), ⚠ = role_lock.
            Repeater {
                model: _cameras

                delegate: RowLayout {
                    Layout.fillWidth: true
                    spacing: _pad * 0.5

                    property var  cam:    modelData
                    property string camKey: cam.id || cam.dev || ""
                    property bool isPri:  _root._camIsActive(cam, _root._activePrimary)
                    property bool isSec:  _root._camIsActive(cam, _root._activeSecondary)

                    QGCLabel {
                        Layout.fillWidth: true
                        text: (isPri ? "● " : isSec ? "◪ " : "") + _root._camName(cam)
                              + (cam.role_lock ? " ⚠" : "")
                        color: isPri ? "#7CFFB0" : isSec ? "#8BD0FF"
                             : cam.role_lock ? "#FFC078" : "white"
                        font.pointSize: ScreenTools.smallFontPointSize
                        elide: Text.ElideRight
                    }

                    // PRI — make this camera the primary stream (keeps PiP if set)
                    Rectangle {
                        width: _pad * 5; height: _camBtnH * 0.85; radius: 4
                        opacity: isPri ? 0.35 : 1.0
                        gradient: Gradient { orientation: Gradient.Horizontal
                            GradientStop { position:0.0; color:priMa.pressed?"#1DC5D8":priMa.containsMouse?"#17A0B0":"#0C6070" }
                            GradientStop { position:1.0; color:priMa.pressed?"#15A5B5":priMa.containsMouse?"#0E8090":"#084858" } }
                        border.color: Qt.rgba(0.1,0.8,0.9,0.4); border.width: 1
                        QGCLabel { anchors.centerIn:parent; text:"PRI"; color:"white"; font.pointSize:ScreenTools.smallFontPointSize; font.bold:true }
                        MouseArea { id:priMa; anchors.fill:parent; hoverEnabled:true; cursorShape:Qt.PointingHandCursor
                            enabled: !isPri && camKey.length > 0
                            onClicked: {
                                var sec = (!isSec && _root._activeSecondary.length > 0) ? _root._activeSecondary : ""
                                _root._applyCamera(camKey, sec, _root._camName(cam))
                            } }
                    }

                    // PIP — add as secondary over the current primary; ✕ removes it
                    Rectangle {
                        width: _pad * 5; height: _camBtnH * 0.85; radius: 4
                        opacity: (isPri || (!isSec && _root._activePrimary.length === 0)) ? 0.35 : 1.0
                        gradient: Gradient { orientation: Gradient.Horizontal
                            GradientStop { position:0.0; color:pipMa.pressed?"#22B8A0":pipMa.containsMouse?"#1A9880":"#0E6050" }
                            GradientStop { position:1.0; color:pipMa.pressed?"#1A9880":pipMa.containsMouse?"#147860":"#0A4840" } }
                        border.color: Qt.rgba(0.1,0.9,0.7,0.4); border.width: 1
                        QGCLabel { anchors.centerIn:parent; text: isSec ? "✕PIP" : "PIP"; color:"white"; font.pointSize:ScreenTools.smallFontPointSize; font.bold:true }
                        MouseArea { id:pipMa; anchors.fill:parent; hoverEnabled:true; cursorShape:Qt.PointingHandCursor
                            enabled: !isPri && _root._activePrimary.length > 0 && camKey.length > 0
                            onClicked: {
                                if (isSec) _root._applyCamera(_root._activePrimary, "", "PiP off")
                                else       _root._applyCamera(_root._activePrimary, camKey,
                                                              _root._camName(cam) + " PiP")
                            } }
                    }
                }
            }

            // Status line (load errors, guard refusals, apply progress)
            QGCLabel {
                Layout.fillWidth: true
                visible: _camStatus.length > 0
                text: _camStatus
                color: _camStatus.indexOf("✗") === 0 || _camStatus.indexOf("Error") >= 0
                       ? "#FF9090" : _camStatus.indexOf("✓") === 0 ? "#7CFFB0" : "#C0C8D8"
                font.pointSize: ScreenTools.smallFontPointSize
                wrapMode: Text.WordWrap
            }
        }
    }

    // PXLABS: AutoNav STOP (Indoor and Plan view have their own, MainWindow)
    PXLABSNavStop {
        nav: mainWindow.autoNav
        z: 11                               // above the System Control and camera panels
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: (parentToolInsets ? parentToolInsets.bottomEdgeCenterInset : 0) + ScreenTools.defaultFontPixelHeight * 0.5
    }

    // PXLABS: mapping mini window (drive with FPV video, see the recording)
    PXLABSMappingHud {
        z:        6
        recorder: mainWindow.mappingRecorder
        live:     mainWindow.mappingLive
        maxX:     _root.width
        maxY:     _root.height
    }

    // -----------------------------------------------------------------------
    Component.onCompleted: {
        Qt.callLater(function() {
            _restoreRpLayout()
            _restorePos()
            _refreshCameras(true)   // background — silent if companion unreachable
        })
    }
    onWidthChanged:  { _clamp(cameraPanel); _savePos(); _updateRpX() }
    onHeightChanged: { _clamp(cameraPanel); _savePos(); _clampRpY() }
}
