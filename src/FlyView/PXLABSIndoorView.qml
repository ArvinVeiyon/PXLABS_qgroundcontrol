/****************************************************************************
 *
 * PXLABS G-Control: Indoor view (next to Fly / Plan in the view selector)
 *
 * Left panel: Mapping (record) · Maps (list, reloc status) · Mission (later).
 * Centre: map canvas. It shows a placeholder until the companion provides
 * live lidar + odom (request R2) and map export (R4).
 *
 * This view never moves the rover. There is no goal, no Go button and no
 * "localised" claim unless a map's reloc_check passed.
 * Recorder state is shared: mainWindow.mappingRecorder.
 *
 ****************************************************************************/

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

import QGroundControl
import QGroundControl.Controls

Rectangle {
    id: _root
    color: "#0B0F16"

    required property var recorder
    property var  live:   null          // PXLABSMapLive (shared, owned by MainWindow)
    property var  create:  null         // PXLABSMapCreate (MainWindow): making a new map
    property var  locator: null         // PXLABSLocator (shared, owned by MainWindow): live position on / off
    property var  nav:    null          // PXLABSNav (shared, owned by MainWindow): rover position on the map
    property var  places: null          // PXLABSPlaces (shared, owned by MainWindow)
    property var  zones:  null          // PXLABSZones (shared, owned by MainWindow)
    property string _selZone: ""
    readonly property bool _drawing: zones !== null && zones.draft !== null && _section === "zones"
    property var  missions: null        // PXLABSMissions (shared, owned by MainWindow)
    // Places editing on the saved map: "" | "add" | "move" | "face" (applies to _selPlace)
    property string _placeMode: ""
    property string _selPlace:  ""
    readonly property bool _originOk: recorder.mapView !== null &&
                                      (recorder.mapView.origin.length < 3 || Math.abs(recorder.mapView.origin[2]) < 1e-6)
    function _placeById(id) { return places ? places.places.find(function(p) { return p.id === id }) : undefined }
    function _mapClick(px, py) {
        const mv = recorder.mapView
        if (_drawing && mv && places) {
            const c = places.toMap(mv, px, py), d = zones.draft
            // A click on the first corner closes the area.
            if (d.length >= 3 && Math.hypot(c.x - d[0][0], c.y - d[0][1]) * _mapScale / mv.resolution < 10) {
                const id = zones.finishDraft()
                if (id.length) _selZone = id
            } else zones.addPoint(c.x, c.y)
            return
        }
        if (!places || !mv || _placeMode === "") return
        const m = places.toMap(mv, px, py)
        if (_placeMode === "add") {
            const id = places.add(places.suggestName(), m.x, m.y, null)
            if (id.length) _selPlace = id
            _placeMode = ""
        } else if (_placeMode === "move" && _selPlace.length) {
            places.move(_selPlace, m.x, m.y); _placeMode = ""
        } else if (_placeMode === "face" && _selPlace.length) {
            const p = _placeById(_selPlace)
            if (p && Math.hypot(m.x - p.x, m.y - p.y) > mv.resolution) places.setYaw(_selPlace, Math.atan2(m.y - p.y, m.x - p.x))
            _placeMode = ""
        }
    }
    // Live view orientation: rover arrow always up (default) or fixed odom axes. Remembered.
    property bool showWeak: QGroundControl.loadGlobalSetting("pxlabs_map_weak", "0") === "1"     // orange circles of the test drives
    property bool cleanMap: QGroundControl.loadGlobalSetting("pxlabs_map_clean", "1") !== "0"
    property bool headingUp: QGroundControl.loadGlobalSetting("pxlabs_indoor_heading_up", "1") !== "0"

    // One view: the saved map with the live lidar on it; the lidar alone without a map or while recording.
    readonly property bool   _recordingNow: recorder !== null && recorder.showChip
    readonly property string _canvasMode: recorder !== null && recorder.mapView && !_recordingNow ? "map" : "live"
    property real   _livePxPerM: 40
    property real   _mapScale:   6      // screen px per map cell

    function _zoom(f) {
        if (_canvasMode === "live") _livePxPerM = Math.max(5, Math.min(400, _livePxPerM * f))
        else _mapScale = Math.max(1, Math.min(40, _mapScale * f))
    }
    function _lastBag() {
        const d = recorder.dir || ""
        const parts = d.split("/").filter(function(x) { return x.length > 0 })
        return parts.length ? parts[parts.length - 1] : ""
    }
    // "20261223_102407_map_20261223_1023" -> "map_20261223_1023"
    // Relocalisation test recordings (label reloc_…) prove a map; they are not mapping drives.
    function _isTestBag(bag) { return /^([0-9]{8}_[0-9]{6}_)?reloc_/i.test(bag || "") }
    function _mapNameFor(bag) {
        let n = (bag || "").replace(/^[0-9]{8}_[0-9]{6}_/, "").replace(/[^A-Za-z0-9_-]/g, "")
        n = n.replace(/^[^A-Za-z0-9]+/, "")
        return n.substring(0, _maxLabel)
    }
    function _buildText(b) {
        const name = b.map_name || "?"
        switch (b.stage) {
        case "starting": return qsTr("Building %1: starting…").arg(name)
        case "playing":  return qsTr("Building %1: %2% · about %3 min left").arg(name)
                                .arg(typeof b.progress === "number" ? Math.round(b.progress * 100) : "?")
                                .arg(typeof b.eta_s === "number" ? Math.ceil(b.eta_s / 60) : "?")
        case "saving":   return qsTr("Building %1: saving the map (up to ~3 min)…").arg(name)
        case "done":     if (typeof b.nodes !== "number") return qsTr("⚠ %1 finished, but the node count is missing. Check it in the list before use.").arg(name)
                         return b.nodes === 0 ? qsTr("✗ %1 is EMPTY (0 nodes): not usable. Check the recording had camera images and the rover moved.").arg(name)
                                              : qsTr("✓ %1 built: %2 nodes%3.").arg(name).arg(b.nodes)
                                                .arg(b.stopped === true ? qsTr(" (partial, build was stopped)") : "")
        case "stopped":  return qsTr("Build of %1 stopped before playback: no usable map.").arg(name)
        case "refused":  return qsTr("✗ Build refused: %1").arg(b.result || "?")
        case "died":     return qsTr("✗ Build of %1 died on the rover.").arg(name)
        default:         return ""
        }
    }
    function _buildColor(b) {
        if (b.stage === "done") return typeof b.nodes !== "number" ? "#FFC060" : b.nodes === 0 ? "#FF8080" : "#7CFFB0"
        if (b.stage === "refused" || b.stage === "died") return "#FF8080"
        if (b.stage === "stopped") return "#FFC060"
        return "#FFD080"
    }

    property bool   _moreMaps: false          // Maps tab: build by hand, pass value, old maps
    property string _section: "mapping"     // mapping | maps | mission
    readonly property real _pad:    ScreenTools.defaultFontPixelWidth
    readonly property real _small:  ScreenTools.smallFontPointSize
    readonly property real _maxLabel: 40     // contract v1: 1-40 of [A-Za-z0-9_-]

    // Opening the view asks for fresh status and the map list.
    Binding { target: recorder; property: "viewActive"; value: _root.visible }
    onVisibleChanged: if (visible) { recorder.refresh(true); recorder.refreshBuild(false); if (_section === "maps") recorder.listMaps() }

    function _hint(topic) {
        if (topic.indexOf("manual_control_setpoint") >= 0) return qsTr("RC transmitter off?")
        if (topic.indexOf("esc_status") >= 0)               return qsTr("ESCs unpowered?")
        return ""
    }
    function _unionKeys(a, b) {
        const out = Object.keys(a || {})
        for (const k in (b || {})) if (out.indexOf(k) < 0) out.push(k)
        return out
    }
    function _defaultLabel() { return "map_" + Qt.formatDateTime(new Date(), "yyyyMMdd_HHmm") }
    function _feedbackColor(t, isErr) {
        if (isErr || t.indexOf("✗") === 0) return "#FF9090"
        if (t.indexOf("⚠") === 0)          return "#FFC060"
        if (t.indexOf("✓") === 0)          return "#7CFFB0"
        return "#C0C8D8"
    }
    function _relocText(rc) {
        if (!rc || typeof rc !== "object") return qsTr("no test result saved")
        if (rc.passed === true)  return qsTr("✓ reloc passed") + (typeof rc.accepted === "number" && typeof rc.total === "number"
                                                                 ? " (" + rc.accepted + "/" + rc.total + ")" : "")
        if (rc.passed === false) return qsTr("✗ reloc failed")
        return rc.passed === null ? qsTr("not tested") : qsTr("reloc: unknown format")
    }
    // With a stage only the stage counts: it goes back to "ready" when the areas change (companion 2026-12-25).
    function _accepted(m) { return m.stage ? m.stage === "accepted" : !!(m.reloc_check && m.reloc_check.operator_accepted_utc) }
    function _onRover(name) { return _root.locator !== null && _root.locator.state_ === "running" && _root.locator.runningMap === name }
    function _mapState(m) {
        if (_accepted(m)) return qsTr("✓ accepted")
        if (m.stage === "ready") return qsTr("ready to accept")
        return m.stage ? qsTr("not finished") : _relocText(m.reloc_check)
    }

    // ---- header ----------------------------------------------------------------
    Rectangle {
        id: header
        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: ScreenTools.defaultFontPixelHeight * 2.6
        color: "#121A26"

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: _pad
            anchors.rightMargin: _pad
            spacing: _pad

            QGCButton {
                text: qsTr("◀ Fly")
                onClicked: if (mainWindow.allowViewSwitch()) mainWindow.showFlyView()
            }
            QGCLabel {
                text: qsTr("Indoor")
                font.pointSize: ScreenTools.mediumFontPointSize
                font.bold: true
            }
            QGCLabel {
                text: qsTr("rover · sensor recording only · no autonomous motion from this view")
                color: "#8090A8"
                font.pointSize: _small
                Layout.fillWidth: true
                elide: Text.ElideRight
            }
            Rectangle {
                visible: recorder.showChip
                radius: implicitHeight * 0.3
                implicitHeight: ScreenTools.defaultFontPixelHeight * 1.6
                implicitWidth: recLbl.implicitWidth + _pad * 2
                color: recorder.healthBad ? "#5A1414" : "#4A3008"
                border.color: recorder.healthBad ? "#FF5050" : "#FFB040"
                QGCLabel {
                    id: recLbl
                    anchors.centerIn: parent
                    text: recorder.stopping ? qsTr("■ MAP STOPPING…") : recorder.recState === "recording" ? qsTr("● MAP REC") : qsTr("● MAP REC ?")
                    font.bold: true
                    font.pointSize: _small
                }
            }
        }
    }

    // ---- left panel ------------------------------------------------------------
    Rectangle {
        id: leftPanel
        anchors { left: parent.left; top: header.bottom; bottom: parent.bottom }
        width: ScreenTools.defaultFontPixelWidth * 44
        color: "#0F1520"
        border.color: "#1E2A3C"

        ColumnLayout {
            id: tabs
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: _pad }
            spacing: _pad * 0.6

            RowLayout {
                Layout.fillWidth: true
                spacing: _pad * 0.5
                Repeater {
                    model: [
                        { key: "mapping", text: qsTr("Mapping"), enabled: true },
                        { key: "maps",    text: qsTr("Maps"),    enabled: true },
                        { key: "places",  text: qsTr("Places"),  enabled: true },
                        { key: "zones",   text: qsTr("Blocked"), enabled: true },
                        { key: "mission", text: qsTr("Mission"), enabled: true }
                    ]
                    delegate: QGCButton {
                        Layout.fillWidth: true
                        text: modelData.text
                        enabled: modelData.enabled
                        checkable: true
                        checked: _root._section === modelData.key
                        onClicked: {
                            _root._section = modelData.key
                            if (modelData.key === "maps") { recorder.listMaps(); recorder.refreshBuild(true) }
                            if (modelData.key === "places" || modelData.key === "mission") {
                                if (_root.places && !_root.places.loaded) _root.places.reload()
                            }
                            if (modelData.key !== "places") _root._placeMode = ""
                            if (modelData.key === "zones" && _root.zones && !_root.zones.loaded) _root.zones.reload()
                        }
                    }
                }
            }
            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: "#1E2A3C" }
        }

        Flickable {
            anchors { left: parent.left; right: parent.right; top: tabs.bottom; bottom: parent.bottom; margins: _pad }
            contentHeight: sections.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            ColumnLayout {
                id: sections
                width: parent.width
                spacing: _pad * 0.6

                // ======== Mapping ========
                ColumnLayout {
                    visible: _root._section === "mapping"
                    Layout.fillWidth: true
                    spacing: _pad * 0.6

                    QGCLabel {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        text: recorder.instruction
                        color: recorder.died || (recorder.recState === "unknown" && recorder.maybeRecording) ? "#FF9090"
                             : recorder.recState === "recording" ? (recorder.dead.length ? "#FFC060" : "#FFD080")
                             : "#C0C8D8"
                        font.pointSize: _small
                        font.bold: recorder.recState !== "idle"
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        QGCLabel { text: qsTr("Map name"); font.pointSize: _small }
                        Connections {
                            target: recorder
                            function onNameTaken(name) { const n = _root.create ? _root.create.freeName(name) : ""; if (n.length && labelField.text.trim() === name) labelField.text = n }
                        }
                        QGCTextField {
                            id: labelField
                            Layout.fillWidth: true
                            enabled: recorder.canStart
                            text: _root._defaultLabel()
                            maximumLength: _root._maxLabel
                            validator: RegularExpressionValidator { regularExpression: /[A-Za-z0-9][A-Za-z0-9_-]{0,39}/ }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        QGCButton {
                            Layout.fillWidth: true
                            text: qsTr("Record a new map")
                            enabled: recorder.canStart && labelField.acceptableInput
                            onClicked: QGroundControl.showMessageDialog(_root, qsTr("Start mapping recording"),
                                qsTr("Start recording sensors for a mapping drive?\n\nThe rover will NOT move by itself. Drive it in Manual by RC:\n• slow speed, gentle arcs, no spins\n• cover each room, pass doorways slowly\n• finish where you started\n• about 15 minutes, ~1 GB per minute\n\nAfter Stop the rover makes the map by itself."),
                                Dialog.Yes | Dialog.No, function() { recorder.start(labelField.text.trim(), "map") })
                        }
                        QGCButton {
                            Layout.fillWidth: true
                            text: qsTr("Stop & save")
                            enabled: recorder.canStop
                            onClicked: QGroundControl.showMessageDialog(_root, qsTr("Stop mapping recording"),
                                recorder.recState === "unknown"
                                    ? qsTr("Recorder status is unknown. Send Stop anyway? (Safe: if nothing is recording, the rover says so.)")
                                    : qsTr("Stop the recording and save it on the rover?"),
                                Dialog.Yes | Dialog.No, function() { recorder.stop() })
                        }
                    }
                    QGCButton {
                        Layout.fillWidth: true
                        text: qsTr("Check status")
                        enabled: !recorder.busy
                        onClicked: recorder.refresh(true)
                    }

                    // ---- New map, step by step (job on the rover) ----
                    Rectangle {
                        id: jobCard
                        readonly property var mc: _root.create
                        Layout.fillWidth: true
                        visible: mc !== null && (mc.stage.length > 0 || mc.feedback.length > 0) && recorder.recState !== "recording"
                        implicitHeight: jobCol.implicitHeight + _pad
                        color: "#141C2A"; radius: 4
                        ColumnLayout {
                            id: jobCol
                            anchors { left: parent.left; right: parent.right; top: parent.top; margins: _pad * 0.5 }
                            spacing: _pad * 0.4
                            QGCLabel {
                                Layout.fillWidth: true
                                elide: Text.ElideRight
                                visible: jobCard.mc !== null && jobCard.mc.mapName.length > 0
                                text: jobCard.mc ? qsTr("New map: %1").arg(jobCard.mc.mapName) : ""
                                font.bold: true; font.pointSize: _small
                            }
                            Repeater {
                                model: jobCard.mc && jobCard.mc.step > 0
                                       ? [qsTr("Record"), qsTr("Build"), qsTr("Blocked areas"), qsTr("Accept")] : []
                                delegate: QGCLabel {
                                    readonly property int n: index + 1
                                    readonly property bool bad: n === jobCard.mc.step && (jobCard.mc.stage === "failed" || jobCard.mc.stage === "stopped")
                                    text: (n < jobCard.mc.step ? "✓ " : bad ? "✗ " : n === jobCard.mc.step ? "▶ " : "· ") + n + "  " + modelData
                                    color: n < jobCard.mc.step ? "#7CFFB0" : bad ? "#FF8080" : n === jobCard.mc.step ? "#FFD080" : "#8090A8"
                                    font.pointSize: _small
                                }
                            }
                            QGCLabel {
                                Layout.fillWidth: true
                                wrapMode: Text.WordWrap
                                font.pointSize: _small
                                readonly property string onRover: jobCard.mc && jobCard.mc.stage === "accepted" && _root.locator && _root.locator.state_ === "running" ? _root.locator.runningMap : ""
                                text: !jobCard.mc ? "" : jobCard.mc.stageText()
                                      + (!onRover.length ? "" : onRover === jobCard.mc.mapName ? qsTr(" The rover uses this map.")
                                         : qsTr(" The rover still uses %1: open this map and press \"Switch rover to this map\".").arg(onRover))
                                color: jobCard.mc && jobCard.mc.stage === "failed" ? "#FF8080" : jobCard.mc && jobCard.mc.stage === "accepted" ? "#7CFFB0" : "#FFD080"
                            }
                            QGCLabel {
                                Layout.fillWidth: true
                                visible: text.length > 0
                                wrapMode: Text.WordWrap
                                font.pointSize: _small
                                text: jobCard.mc ? jobCard.mc.warningText() : ""
                                color: jobCard.mc && jobCard.mc.warning === "not_tested" ? "#8090A8" : "#FFB020"
                            }
                            ProgressBar {
                                Layout.fillWidth: true
                                visible: jobCard.mc !== null && jobCard.mc.running
                                from: 0; to: 1
                                value: jobCard.mc && jobCard.mc.job && typeof jobCard.mc.job.progress === "number" ? jobCard.mc.job.progress : 0
                                indeterminate: !(jobCard.mc && jobCard.mc.job && typeof jobCard.mc.job.progress === "number")
                            }
                            Repeater {
                                model: jobCard.mc && jobCard.mc.step >= 4 ? jobCard.mc.tests : []
                                delegate: QGCLabel {
                                    Layout.fillWidth: true
                                    wrapMode: Text.WordWrap
                                    font.pointSize: _small
                                    text: (modelData.passed === true ? "✓ " : "✗ ") + qsTr("Test %1").arg(index + 1)
                                          + (typeof modelData.accepted === "number" && typeof modelData.total === "number" ? qsTr(" · place recognised %1 of %2 times").arg(modelData.accepted).arg(modelData.total) : "")
                                          + (modelData.passed !== true && modelData.reason ? " · " + jobCard.mc.reasonText(modelData.reason) : "")
                                    color: modelData.passed === true ? "#7CFFB0" : "#FF8080"
                                }
                            }
                            QGCButton {
                                Layout.fillWidth: true
                                visible: jobCard.mc !== null && jobCard.mc.step >= 3 && !jobCard.mc.pictureOpen
                                enabled: visible && recorder.canMapOps && !recorder.mapLoading
                                text: recorder.mapLoading ? qsTr("Opening…") : qsTr("Open this map")
                                onClicked: recorder.viewMap(jobCard.mc.mapName)
                            }
                            QGCButton {
                                Layout.fillWidth: true
                                visible: jobCard.mc !== null && jobCard.mc.stage === "needs_zones" && jobCard.mc.pictureOpen
                                text: qsTr("Mark blocked areas")
                                onClicked: { _root._section = "zones"; if (_root.zones && !_root.zones.loaded) _root.zones.reload() }
                            }
                            QGCButton {
                                Layout.fillWidth: true
                                visible: jobCard.mc !== null && jobCard.mc.step >= 4 && !jobCard.mc.running
                                enabled: visible && jobCard.mc.canTest
                                text: qsTr("Record a test drive (optional)")
                                onClicked: QGroundControl.showMessageDialog(_root, qsTr("Test drive"),
                                    qsTr("Record a test drive on %1?\n\nThe rover will NOT move by itself. Drive it in Manual by RC:\n• start at another place, turned another way\n• drive slowly for 1 to 2 minutes, then press Stop & save\n\nThe result only shows where the rover does not know the map well.").arg(jobCard.mc.mapName),
                                    Dialog.Yes | Dialog.No, function() { jobCard.mc.startTest() })
                            }
                            QGCButton {
                                Layout.fillWidth: true
                                visible: jobCard.mc !== null && jobCard.mc.brokenTest !== null
                                enabled: visible && jobCard.mc.canCheckAgain
                                text: qsTr("Check again")
                                onClicked: jobCard.mc.checkAgain()
                            }
                            QGCButton {
                                Layout.fillWidth: true
                                visible: jobCard.mc !== null && jobCard.mc.stage === "ready" && jobCard.mc.pictureOpen
                                enabled: visible && jobCard.mc.canAccept
                                text: qsTr("Accept this map")
                                onClicked: QGroundControl.showMessageDialog(_root, qsTr("Accept map"),
                                    qsTr("Accept %1?\n\nThe rover will use it to find its position. Check that the walls are straight, nothing is drawn twice, and all glass is marked. If the map or its blocked areas change later, accept it again.").arg(jobCard.mc.mapName),
                                    Dialog.Yes | Dialog.No, function() { jobCard.mc.accept() })
                            }
                            QGCButton {
                                Layout.fillWidth: true
                                visible: jobCard.mc !== null && (jobCard.mc.stage === "failed" || jobCard.mc.stage === "stopped")
                                enabled: visible && jobCard.mc.canRetry && recorder.canStart
                                text: qsTr("Try again with the same recording")
                                onClicked: jobCard.mc.retry()
                            }
                            QGCButton {
                                Layout.fillWidth: true
                                visible: jobCard.mc !== null && jobCard.mc.running
                                enabled: visible && !jobCard.mc.busy
                                text: qsTr("Stop making this map")
                                onClicked: QGroundControl.showMessageDialog(_root, qsTr("Stop"),
                                    qsTr("Stop making %1? The recording is kept.").arg(jobCard.mc.mapName),
                                    Dialog.Yes | Dialog.No, function() { jobCard.mc.stop() })
                            }
                            QGCLabel {
                                Layout.fillWidth: true
                                visible: text.length > 0
                                wrapMode: Text.WordWrap
                                font.pointSize: _small
                                text: jobCard.mc ? jobCard.mc.acceptHint() : ""
                                color: "#FFB020"
                            }
                            QGCLabel {
                                Layout.fillWidth: true
                                visible: jobCard.mc !== null && jobCard.mc.feedback.length > 0
                                wrapMode: Text.WordWrap
                                font.pointSize: _small
                                text: jobCard.mc ? jobCard.mc.feedback : ""
                                color: jobCard.mc && jobCard.mc.feedbackError ? "#FF9090" : "#C0C8D8"
                            }
                        }
                    }

                    GridLayout {
                        visible: recorder.recState === "recording" || recorder.sizeGb >= 0 || recorder.freeGb >= 0
                        Layout.fillWidth: true
                        columns: 2
                        columnSpacing: _pad
                        rowSpacing: 2
                        readonly property bool rec: recorder.recState === "recording"
                        QGCLabel { visible: parent.rec; text: qsTr("Elapsed"); font.pointSize: _small }
                        QGCLabel {
                            visible: parent.rec
                            text: recorder.minutes >= 0 ? recorder.minutes.toFixed(1) + " min" : "—"
                            color: recorder.minutes >= recorder.warnMinutes ? "#FFC060" : "white"
                            font.pointSize: _small
                        }
                        QGCLabel { visible: parent.rec; text: qsTr("Size"); font.pointSize: _small }
                        QGCLabel { visible: parent.rec; text: recorder.sizeGb >= 0 ? recorder.sizeGb.toFixed(1) + " GB" : "—"; font.pointSize: _small }
                        QGCLabel { text: qsTr("Free on rover"); font.pointSize: _small }
                        QGCLabel {
                            text: recorder.freeGb >= 0 ? recorder.freeGb.toFixed(1) + " GB" : "—"
                            color: (recorder.freeGb >= 0 && recorder.freeGb < recorder.lowFreeGb) ? "#FF8080" : "white"
                            font.pointSize: _small
                        }
                        QGCLabel { visible: parent.rec; text: qsTr("Folder"); font.pointSize: _small }
                        QGCLabel { visible: parent.rec; text: recorder.dir || "—"; font.pointSize: _small; elide: Text.ElideLeft; Layout.fillWidth: true }
                    }

                    QGCLabel {
                        visible: recorder.recState === "recording"
                                 && (recorder.minutes >= recorder.warnMinutes || (recorder.freeGb >= 0 && recorder.freeGb < recorder.lowFreeGb))
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        text: recorder.freeGb >= 0 && recorder.freeGb < recorder.lowFreeGb
                              ? qsTr("Less than 5 GB free on the rover. Return to the start point and stop.")
                              : qsTr("15 minutes reached. Return to the start point and stop.")
                        color: "#FFC060"
                        font.pointSize: _small
                    }

                    // Per-topic measured rates, only from fresh, valid status. Red = dead or no data.
                    Repeater {
                        model: recorder.recState === "recording" ? recorder.topicNames : []
                        delegate: RowLayout {
                            Layout.fillWidth: true
                            property var  raw:  recorder.topics[modelData]
                            property real rate: (typeof raw === "number") ? raw : 0
                            property real exp:  Number(recorder.expected[modelData] || 0)
                            // Shared rule with the Fly View mini window (recorder.topicState).
                            property string st: recorder.topicState(modelData)
                            property bool unmeasured: st === "unmeasured"
                            property bool bad:  st === "dead"
                            QGCLabel {
                                Layout.fillWidth: true
                                text: (unmeasured ? "· " : bad ? "✗ " : "✓ ") + modelData
                                color: unmeasured ? "#8090A8" : bad ? "#FF8080" : "#7CFFB0"
                                elide: Text.ElideMiddle
                                font.pointSize: _small
                            }
                            QGCLabel {
                                visible: bad && _root._hint(modelData).length > 0
                                text: _root._hint(modelData)
                                color: "#FFC060"
                                font.pointSize: _small
                            }
                            QGCLabel {
                                text: (unmeasured ? qsTr("not measured") : rate > 0 ? rate.toFixed(1) : qsTr("no data"))
                                      + (exp > 0 ? " / " + exp.toFixed(0) + " Hz" : (rate > 0 ? " Hz" : ""))
                                color: unmeasured ? "#8090A8" : bad ? "#FF8080" : "white"
                                font.pointSize: _small
                            }
                        }
                    }
                }

                // ======== Maps ========
                ColumnLayout {
                    visible: _root._section === "maps"
                    Layout.fillWidth: true
                    spacing: _pad * 0.6

                    // ---- Build a map from a recording (companion R3) ----
                    Rectangle {
                        visible: _root._moreMaps || recorder.building || recorder.buildMaybe
                        Layout.fillWidth: true
                        implicitHeight: buildCol.implicitHeight + _pad
                        color: "#141C2A"
                        radius: 4
                        ColumnLayout {
                            id: buildCol
                            anchors { left: parent.left; right: parent.right; top: parent.top; margins: _pad * 0.5 }
                            spacing: _pad * 0.4

                            QGCLabel { text: qsTr("Build a map"); font.bold: true; font.pointSize: _small }

                            // Running / last build
                            ColumnLayout {
                                Layout.fillWidth: true
                                visible: (recorder.buildKnown && recorder.build && recorder.build.stage !== null) || recorder.buildMaybe
                                spacing: 2
                                QGCLabel {
                                    Layout.fillWidth: true
                                    wrapMode: Text.WordWrap
                                    font.pointSize: _small
                                    text: recorder.build ? _root._buildText(recorder.build) : ""
                                    color: recorder.build ? _root._buildColor(recorder.build) : "white"
                                }
                                ProgressBar {
                                    Layout.fillWidth: true
                                    visible: recorder.building
                                    from: 0; to: 1
                                    value: recorder.build && typeof recorder.build.progress === "number" ? recorder.build.progress : 0
                                    indeterminate: !(recorder.build && typeof recorder.build.progress === "number")
                                }
                                QGCLabel {
                                    Layout.fillWidth: true
                                    visible: recorder.buildMaybe && !recorder.building
                                    wrapMode: Text.WordWrap
                                    text: qsTr("Build status unknown: a build may be running. Checking…")
                                    color: "#FFC060"
                                    font.pointSize: _small
                                }
                                QGCButton {
                                    Layout.fillWidth: true
                                    visible: recorder.building || recorder.buildMaybe
                                    enabled: !recorder.buildBusy
                                    text: qsTr("Stop build")
                                    onClicked: QGroundControl.showMessageDialog(_root, qsTr("Stop map build"),
                                        qsTr("Stop the map build?\n\nDuring playback a PARTIAL map is saved. During start-up there is no usable map and the name stays taken."),
                                        Dialog.Yes | Dialog.No, function() { recorder.stopBuild() })
                                }
                            }

                            // New build
                            GridLayout {
                                Layout.fillWidth: true
                                visible: !recorder.building && !recorder.buildMaybe
                                columns: 2
                                columnSpacing: _pad * 0.5
                                rowSpacing: 2
                                QGCLabel { text: qsTr("Recording"); font.pointSize: _small }
                                QGCTextField {
                                    id: bagField
                                    Layout.fillWidth: true
                                    text: _root._isTestBag(_root._lastBag()) ? "" : _root._lastBag()   // never offer a test recording
                                    maximumLength: 80
                                    validator: RegularExpressionValidator { regularExpression: /[A-Za-z0-9_-]{1,80}/ }
                                }
                                QGCLabel { text: qsTr("Map name"); font.pointSize: _small }
                                QGCTextField {
                                    id: mapNameField
                                    Layout.fillWidth: true
                                    text: _root._mapNameFor(bagField.text)
                                    maximumLength: _root._maxLabel
                                    validator: RegularExpressionValidator { regularExpression: /[A-Za-z0-9][A-Za-z0-9_-]{0,39}/ }
                                }
                            }
                            QGCButton {
                                Layout.fillWidth: true
                                visible: !recorder.building && !recorder.buildMaybe
                                text: qsTr("Build map")
                                enabled: _root.create !== null && _root.create.canCommand && recorder.canMapOps && !recorder.buildBusy && !recorder.mapLoading &&
                                         bagField.acceptableInput && mapNameField.acceptableInput && !_root._isTestBag(bagField.text)
                                onClicked: QGroundControl.showMessageDialog(_root, qsTr("Build map"),
                                    qsTr("Build map \"%1\" from recording\n%2?\n\nThe build runs on the rover (about 3.3 × the drive time). Recording is not possible while it runs.")
                                        .arg(mapNameField.text).arg(bagField.text),
                                    Dialog.Yes | Dialog.No, function() { _root.create.create(bagField.text, mapNameField.text) })
                            }
                            QGCLabel {
                                Layout.fillWidth: true
                                visible: !recorder.building && !recorder.buildMaybe && !recorder.canMapOps
                                wrapMode: Text.WordWrap
                                text: qsTr("Needs a fresh \"Ready\" status and no recording (press Check status).")
                                color: "#8090A8"
                                font.pointSize: _small
                            }
                        }
                    }

                    // ---- Saved maps ----
                    RowLayout {
                        Layout.fillWidth: true
                        QGCLabel {
                            Layout.fillWidth: true
                            text: recorder.mapsLoading ? qsTr("Loading maps…")
                                : recorder.mapsStale   ? qsTr("⚠ List may be out of date")
                                : recorder.mapsTimeMs > 0 ? qsTr("Saved maps on the rover")
                                : qsTr("No list loaded yet")
                            color: recorder.mapsStale ? "#FFC060" : "#C0C8D8"
                            font.pointSize: _small
                        }
                        QGCButton {
                            text: qsTr("Refresh")
                            enabled: !recorder.mapsLoading
                            onClicked: recorder.listMaps()
                        }
                    }
                    QGCLabel {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        font.pointSize: _small
                        color: "#8090A8"
                        text: qsTr("View only shows a map to you. The rover stays on its own map until you press \"Switch rover to this map\".")
                    }
                    QGCCheckBox {
                        text: qsTr("More options (build from a recording, test value)")
                        checked: _root._moreMaps
                        onClicked: _root._moreMaps = checked
                    }
                    QGCCheckBox {
                        visible: _root._moreMaps
                        text: qsTr("Show all maps (older experiments too)")
                        checked: recorder.mapsAll
                        onClicked: recorder.listMaps(checked)
                    }
                    // Advanced: share of the pictures a test drive must match (kept on the rover; only a warning)
                    RowLayout {
                        Layout.fillWidth: true
                        visible: _root.create !== null && _root._moreMaps
                        QGCLabel {
                            Layout.fillWidth: true
                            wrapMode: Text.WordWrap
                            font.pointSize: _small
                            color: "#C0C8D8"
                            text: _root.create && _root.create.rule ? qsTr("Test drive passes at (%, normal %1)").arg(_root.create.rule["default"]) : qsTr("Test drive pass value")
                        }
                        QGCTextField {
                            id: ruleField
                            visible: _root.create !== null && _root.create.rule !== null
                            Layout.preferredWidth: ScreenTools.defaultFontPixelWidth * 6
                            text: _root.create && _root.create.rule ? String(_root.create.rule.min_percent) : ""
                            validator: RegularExpressionValidator { regularExpression: /[0-9]{1,3}/ }
                        }
                        QGCButton {
                            text: ruleField.visible ? qsTr("Set") : qsTr("Read")
                            enabled: _root.create !== null && _root.create._ruleReq === null && (!ruleField.visible || ruleField.acceptableInput)
                            onClicked: ruleField.visible ? _root.create.setRule(parseInt(ruleField.text)) : _root.create.loadRule()
                        }
                    }
                    QGCLabel {
                        Layout.fillWidth: true
                        visible: text.length > 0
                        wrapMode: Text.WordWrap
                        font.pointSize: _small
                        text: _root.create ? _root.create.ruleText : ""
                    }
                    Repeater {
                        // Normally only maps that count: accepted or in work, the rover's one, the open one.
                        model: recorder.maps.filter(function(m) {
                            if (_root._moreMaps) return recorder.mapsAll || m.nodes !== 0
                            return m.nodes !== 0 && (_root._accepted(m) || !!m.stage || _root._onRover(m.name) || (recorder.mapView !== null && recorder.mapView.name === m.name))
                        })
                        delegate: Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: mapRow.implicitHeight + _pad
                            color: recorder.mapView && recorder.mapView.name === modelData.name ? "#1C2A40" : "#141C2A"
                            radius: 4
                            RowLayout {
                                id: mapRow
                                anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: _pad * 0.5 }
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 0
                                    QGCLabel { text: modelData.name; font.bold: true; font.pointSize: _small; elide: Text.ElideRight; Layout.fillWidth: true }
                                    QGCLabel {
                                        readonly property bool seen: recorder.mapView !== null && recorder.mapView.name === modelData.name
                                        visible: text.length > 0
                                        Layout.fillWidth: true
                                        font.pointSize: _small; font.bold: true
                                        color: _root._onRover(modelData.name) ? "#7CFFB0" : "#7FB8FF"
                                        text: (_root._onRover(modelData.name) ? qsTr("● the rover is on this map") : "")
                                              + (seen ? (_root._onRover(modelData.name) ? " · " : "") + qsTr("you see this map") : "")
                                    }
                                    QGCLabel {
                                        Layout.fillWidth: true
                                        elide: Text.ElideRight
                                        // The rover uses a map only after the operator's Accept; test results only inform.
                                        text: (!_root._moreMaps ? "" : typeof modelData.size_mb === "number" ? modelData.size_mb.toFixed(0) + " MB · " : "")
                                              + (_root._moreMaps && typeof modelData.nodes === "number" ? (modelData.nodes === 0 ? qsTr("EMPTY · ") : modelData.nodes + qsTr(" nodes · ")) : "")
                                              + (modelData.modified_utc ? String(modelData.modified_utc).substring(0, 10) + " · " : "")
                                              + _root._mapState(modelData)
                                        color: modelData.nodes === 0 ? "#FF8080"
                                             : _root._accepted(modelData) ? "#7CFFB0" : "#8090A8"
                                        font.pointSize: _small
                                    }
                                }
                                QGCButton {
                                    text: recorder.mapLoading && recorder.mapLoadingName === modelData.name ? qsTr("…") : qsTr("View")
                                    // map-get is refused during a build; not during a recording either (keeps Stop fast).
                                    // Only on a fresh confirmed idle, no build (Codex R2-1); Start is blocked while it runs.
                                    enabled: !recorder.mapLoading && !recorder.building && !recorder.buildMaybe &&
                                             modelData.nodes !== 0 && recorder.canMapOps
                                    onClicked: { recorder.viewMap(modelData.name) }
                                }
                            }
                        }
                    }
                    QGCLabel {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        visible: !recorder.mapsLoading && recorder.mapsTimeMs > 0 && recorder.maps.length === 0
                        text: qsTr("No saved maps on the rover.")
                        font.pointSize: _small
                    }
                }

                // ======== Places ========
                ColumnLayout {
                    visible: _root._section === "places"
                    Layout.fillWidth: true
                    spacing: _pad * 0.5

                    QGCLabel {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        font.pointSize: _small
                        text: !recorder.mapView ? qsTr("Open a map first: Maps → View.")
                            : qsTr("Named places on %1. Stored on the rover next to the map, shared by every G-Control.").arg(recorder.mapView.name)
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        visible: recorder.mapView !== null && _root.places !== null
                        QGCLabel {
                            Layout.fillWidth: true
                            font.pointSize: _small
                            wrapMode: Text.WordWrap
                            color: !_root.places ? "#8090A8" : _root.places.dirty ? "#FFC060" : _root.places.loaded ? "#7CFFB0" : "#FF8080"
                            text: !_root.places ? ""
                                : _root.places.loading ? qsTr("Loading places…")
                                : _root.places.saving ? qsTr("Saving…")
                                : _root.places.dirty ? qsTr("⚠ Not saved on the rover")
                                : _root.places.loaded ? qsTr("%1 place(s) · saved on the rover").arg(_root.places.places.length)
                                : qsTr("Not loaded: read-only")
                        }
                        QGCButton {
                            visible: _root.places && (_root.places.dirty || !_root.places.loaded)
                            enabled: _root.places && !_root.places.loading && !_root.places.saving
                            text: qsTr("Retry")
                            onClicked: _root.places.dirty ? _root.places.save() : _root.places.reload()
                        }
                    }
                    QGCLabel {
                        visible: _root.places && _root.places.shaMismatch
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        font.pointSize: _small
                        color: "#FFC060"
                        text: qsTr("⚠ These places were saved on an older version of this map. Check each position, then confirm.")
                    }
                    QGCButton {
                        visible: _root.places && _root.places.unsavedCount >= 0
                        Layout.fillWidth: true
                        enabled: _root.places && _root.places.canEdit && _root._originOk
                        text: qsTr("Restore unsaved edits from before (%1 places)").arg(_root.places ? _root.places.unsavedCount : 0)
                        onClicked: _root.places.restoreUnsaved()
                    }
                    QGCButton {
                        visible: _root.places && _root.places.shaMismatch
                        Layout.fillWidth: true
                        enabled: _root.places && _root.places.canEdit && _root._originOk
                        text: qsTr("Positions checked: confirm for this map version")
                        onClicked: _root.places.acceptVersion()
                    }
                    QGCLabel {
                        visible: recorder.mapView !== null && !_root._originOk
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        font.pointSize: _small
                        color: "#FF8080"
                        text: qsTr("This map has a rotated origin: places cannot be edited on it.")
                    }
                    QGCButton {
                        Layout.fillWidth: true
                        text: _root._placeMode === "add" ? qsTr("Click on the map… (Cancel)") : qsTr("＋ Add place (click on the map)")
                        enabled: _root.places && _root.places.canEdit && _root._originOk && recorder.mapView !== null
                        onClicked: { _root._placeMode = _root._placeMode === "add" ? "" : "add" }
                    }
                    Repeater {
                        model: _root.places ? _root.places.places : []
                        delegate: Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: placeCol.implicitHeight + _pad * 0.6
                            radius: 4
                            color: _root._selPlace === modelData.id ? "#1C2A40" : "#141C2A"
                            border.color: _root._selPlace === modelData.id ? "#FFB020" : "transparent"
                            MouseArea { anchors.fill: parent; onClicked: _root._selPlace = modelData.id }
                            ColumnLayout {
                                id: placeCol
                                anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: _pad * 0.4 }
                                spacing: 2
                                RowLayout {
                                    Layout.fillWidth: true
                                    QGCTextField {
                                        Layout.fillWidth: true
                                        text: modelData.name
                                        enabled: _root.places.canEdit && _root._originOk
                                        maximumLength: 40
                                        onEditingFinished: if (text.trim() !== modelData.name) {
                                                               if (!_root.places.rename(modelData.id, text)) text = modelData.name
                                                           }
                                        onActiveFocusChanged: if (activeFocus) _root._selPlace = modelData.id
                                    }
                                    QGCButton {
                                        property bool armedDelete: false
                                        text: armedDelete ? qsTr("Sure?") : qsTr("Delete")
                                        enabled: _root.places.canEdit && _root._originOk
                                        onClicked: { if (armedDelete) _root.places.remove(modelData.id); else { armedDelete = true; disarm.restart() } }
                                        Timer { id: disarm; interval: 3000; onTriggered: parent.armedDelete = false }
                                    }
                                }
                                RowLayout {
                                    Layout.fillWidth: true
                                    QGCLabel {
                                        Layout.fillWidth: true
                                        font.pointSize: _small
                                        color: "#8090A8"
                                        text: qsTr("x %1  y %2 m").arg(modelData.x.toFixed(2)).arg(modelData.y.toFixed(2))
                                              + (typeof modelData.yaw === "number" ? qsTr(" · facing %1°").arg(Math.round(modelData.yaw * 180 / Math.PI)) : qsTr(" · no facing"))
                                    }
                                    QGCButton {
                                        text: _root._placeMode === "move" && _root._selPlace === modelData.id ? qsTr("Click map…") : qsTr("Move")
                                        enabled: _root.places.canEdit && _root._originOk
                                        onClicked: { _root._selPlace = modelData.id; _root._placeMode = "move" }
                                    }
                                    QGCButton {
                                        text: _root._placeMode === "face" && _root._selPlace === modelData.id ? qsTr("Click direction…") : qsTr("Facing")
                                        enabled: _root.places.canEdit && _root._originOk
                                        onClicked: { _root._selPlace = modelData.id; _root._placeMode = "face" }
                                    }
                                }
                            }
                        }
                    }
                    QGCLabel {
                        visible: _root.places && _root.places.feedback.length > 0
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        font.pointSize: _small
                        color: _root.places && _root.places.feedbackError ? "#FF8080" : "#C0C8D8"
                        text: _root.places ? _root.places.feedback : ""
                    }
                }

                // ======== Blocked areas ========
                ColumnLayout {
                    id: zoneCol
                    readonly property var zs: _root.zones
                    readonly property bool edit: zs !== null && zs.canEdit && _root._originOk && recorder.mapView !== null
                    visible: _root._section === "zones"
                    Layout.fillWidth: true
                    spacing: _pad * 0.5

                    QGCLabel {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        font.pointSize: _small
                        text: !recorder.mapView ? qsTr("Open a map first: Maps → View.")
                            : qsTr("Mark what the sensors cannot see: glass, mirrors, steps down. AutoNav must keep out of these areas on %1.").arg(recorder.mapView.name)
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        visible: recorder.mapView !== null && zoneCol.zs !== null
                        QGCLabel {
                            Layout.fillWidth: true
                            font.pointSize: _small
                            wrapMode: Text.WordWrap
                            color: !zoneCol.zs ? "#8090A8" : zoneCol.zs.dirty || zoneCol.zs.shaMismatch ? "#FFC060" : zoneCol.zs.loaded ? "#7CFFB0" : "#FF8080"
                            text: !zoneCol.zs ? "" : zoneCol.zs.loading ? qsTr("Loading…") : zoneCol.zs.saving ? qsTr("Saving…")
                                : !zoneCol.zs.loaded ? qsTr("Not loaded: read-only")
                                : zoneCol.zs.dirty ? qsTr("⚠ Not saved on the rover")
                                : zoneCol.zs.shaMismatch ? qsTr("⚠ Drawn on another version of this map: check each area, then Save")
                                : zoneCol.zs.zones.length ? qsTr("%1 area(s) · saved on the rover").arg(zoneCol.zs.zones.length)
                                : zoneCol.zs.noGlass ? qsTr("Confirmed: nothing to block") : qsTr("Nothing marked yet")
                        }
                        QGCButton {
                            visible: zoneCol.zs !== null && !zoneCol.zs.loaded
                            enabled: visible && !zoneCol.zs.loading
                            text: qsTr("Load")
                            onClicked: zoneCol.zs.reload()
                        }
                    }
                    QGCButton {
                        visible: zoneCol.zs !== null && zoneCol.zs.hasKept && !zoneCol.zs.dirty
                        Layout.fillWidth: true
                        enabled: zoneCol.edit
                        text: qsTr("Restore unsaved changes from before")
                        onClicked: zoneCol.zs.restoreKept()
                    }
                    QGCButton {
                        visible: !_root._drawing
                        Layout.fillWidth: true
                        enabled: zoneCol.edit
                        text: qsTr("＋ Draw an area")
                        onClicked: { _root._placeMode = ""; zoneCol.zs.startDraft() }
                    }
                    QGCButton {                       // only when the rover software knows it
                        visible: !_root._drawing && zoneCol.zs !== null && zoneCol.zs.clearedSupported
                        Layout.fillWidth: true
                        enabled: zoneCol.edit
                        text: qsTr("＋ Obstacle removed")
                        onClicked: { _root._placeMode = ""; zoneCol.zs.startCleared() }
                    }
                    QGCLabel {
                        visible: _root._drawing
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        font.pointSize: _small
                        color: "#FFB020"
                        text: (zoneCol.zs && zoneCol.zs.draftKind === "cleared"
                               ? qsTr("Only for an object you have SEEN is gone, never for a wall. Mark just the spot where it stood (at most 1 m²). ") : "")
                              + qsTr("Click the corners on the map, in order around the area. Then press Finish, or click the first corner again.")
                    }
                    RowLayout {
                        visible: _root._drawing
                        Layout.fillWidth: true
                        QGCButton {
                            Layout.fillWidth: true
                            text: qsTr("Finish (%1)").arg(_root._drawing ? zoneCol.zs.draft.length : 0)
                            enabled: _root._drawing && zoneCol.zs.draft.length >= 3
                            onClicked: { const id = zoneCol.zs.finishDraft(); if (id.length) _root._selZone = id }
                        }
                        QGCButton { text: qsTr("Undo"); enabled: _root._drawing && zoneCol.zs.draft.length > 0; onClicked: zoneCol.zs.undoPoint() }
                        QGCButton { text: qsTr("Cancel"); onClicked: zoneCol.zs.cancelDraft() }
                    }
                    Repeater {
                        model: zoneCol.zs ? zoneCol.zs.all : []
                        delegate: Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: zoneRow.implicitHeight + _pad * 0.6
                            radius: 4
                            color: _root._selZone === modelData.id ? "#1C2A40" : "#141C2A"
                            border.color: zoneCol.zs.badZone === modelData.id ? "#FFB020" : _root._selZone === modelData.id ? "#FF5050" : "transparent"
                            MouseArea { anchors.fill: parent; onClicked: _root._selZone = modelData.id }
                            RowLayout {
                                id: zoneRow
                                anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: _pad * 0.4 }
                                Rectangle { width: _pad; height: _pad; radius: 2; color: modelData.kind === "cleared" ? "#50A8FF" : "#FF5050" }
                                QGCTextField {
                                    Layout.fillWidth: true
                                    text: modelData.name
                                    enabled: zoneCol.edit
                                    maximumLength: 40
                                    onEditingFinished: if (text.trim() !== modelData.name) { if (!zoneCol.zs.rename(modelData.id, text)) text = modelData.name }
                                    onActiveFocusChanged: if (activeFocus) _root._selZone = modelData.id
                                }
                                QGCButton {
                                    property bool armedDelete: false
                                    text: armedDelete ? qsTr("Sure?") : qsTr("Delete")
                                    enabled: zoneCol.edit
                                    onClicked: { if (armedDelete) zoneCol.zs.remove(modelData.id); else { armedDelete = true; zoneDisarm.restart() } }
                                    Timer { id: zoneDisarm; interval: 3000; onTriggered: parent.armedDelete = false }
                                }
                            }
                        }
                    }
                    QGCCheckBox {
                        visible: zoneCol.zs !== null && zoneCol.zs.loaded && zoneCol.zs.zones.length === 0 && !_root._drawing
                        text: qsTr("I checked: no glass, mirrors or steps down here")
                        enabled: zoneCol.edit
                        checked: zoneCol.zs !== null && zoneCol.zs.noGlass
                        onClicked: zoneCol.zs.setNoGlass(checked)
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        visible: zoneCol.zs !== null && zoneCol.zs.loaded
                        QGCButton {
                            Layout.fillWidth: true
                            text: qsTr("Save on the rover")
                            enabled: zoneCol.edit && zoneCol.zs.canSave
                            onClicked: zoneCol.zs.save()
                        }
                        QGCButton {
                            text: qsTr("Discard changes")
                            visible: zoneCol.zs !== null && zoneCol.zs.dirty
                            enabled: visible && !zoneCol.zs.saving
                            onClicked: zoneCol.zs.discard()
                        }
                    }
                    QGCLabel {
                        visible: zoneCol.zs !== null && zoneCol.zs.feedback.length > 0
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        font.pointSize: _small
                        color: zoneCol.zs && zoneCol.zs.feedbackError ? "#FF8080" : "#C0C8D8"
                        text: zoneCol.zs ? zoneCol.zs.feedback : ""
                    }
                }

                // ======== Mission (editor only: no Go) ========
                ColumnLayout {
                    visible: _root._section === "mission"
                    Layout.fillWidth: true
                    spacing: _pad * 0.5
                    readonly property var ms: _root.missions
                    readonly property var cur: ms ? ms.currentMission : null

                    QGCLabel {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        font.pointSize: _small
                        text: !recorder.mapView ? qsTr("Open a map first: Maps → View.")
                            : qsTr("Plan a route through the places of %1. Saved on this PC.").arg(recorder.mapView.name)
                    }
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: noGo.implicitHeight + _pad * 0.6
                        radius: 4
                        color: "#2A1E10"
                        border.color: "#FFB020"
                        QGCLabel {
                            id: noGo
                            anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: _pad * 0.4 }
                            wrapMode: Text.WordWrap
                            font.pointSize: _small
                            color: "#FFC060"
                            text: qsTr("Run a mission from Fly View → Indoor map → AutoNav → Mission: Preview, Send (disarmed), then arm, AutoNav and slide Start. The AutoNav stop test must pass before the first armed drive.")
                        }
                    }
                    QGCLabel {
                        Layout.fillWidth: true
                        visible: recorder.mapView !== null && _root.places !== null && _root.places.loaded && _root.places.places.length === 0
                        wrapMode: Text.WordWrap
                        font.pointSize: _small
                        color: "#FFC060"
                        text: qsTr("This map has no places yet. Add them in the Places tab first.")
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        visible: recorder.mapView !== null
                        QGCComboBox {
                            id: missionPick
                            Layout.fillWidth: true
                            model: parent.parent.ms ? parent.parent.ms.missions.map(function(m) { return m.name }) : []
                            currentIndex: parent.parent.ms ? parent.parent.ms.missions.findIndex(function(m) { return m.id === parent.parent.ms.current }) : -1
                            onActivated: (i) => { parent.parent.ms.current = parent.parent.ms.missions[i].id }
                        }
                        QGCButton {
                            text: qsTr("New")
                            enabled: parent.parent.ms && parent.parent.ms.canEdit
                            onClicked: parent.parent.ms.create(parent.parent.ms.suggestName())
                        }
                    }
                    QGCButton {
                        visible: parent.ms && parent.ms.readOnly
                        Layout.fillWidth: true
                        text: qsTr("Discard bad data (keep valid missions)")
                        onClicked: parent.ms.discardBad()
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        visible: parent.cur !== null
                        QGCTextField {
                            Layout.fillWidth: true
                            text: parent.parent.cur ? parent.parent.cur.name : ""
                            maximumLength: 40
                            onEditingFinished: if (parent.parent.cur && text.trim() !== parent.parent.cur.name) {
                                                   if (!parent.parent.ms.rename(text)) text = parent.parent.cur.name
                                               }
                        }
                        QGCButton {
                            // "Sure?" is bound to ONE mission of ONE map and cleared before removal (R13-3)
                            property string armedFor: ""
                            readonly property string _key: parent.parent.ms ? parent.parent.ms.mapName + "/" + parent.parent.ms.current : ""
                            on_KeyChanged: armedFor = ""
                            enabled: parent.parent.ms && parent.parent.ms.canEdit
                            text: armedFor === _key && _key.length ? qsTr("Sure?") : qsTr("Delete")
                            onClicked: {
                                if (armedFor === _key) { armedFor = ""; disarmM.stop(); parent.parent.ms.removeMission() }
                                else { armedFor = _key; disarmM.restart() }
                            }
                            Timer { id: disarmM; interval: 3000; onTriggered: parent.armedFor = "" }
                        }
                    }
                    // steps
                    Repeater {
                        model: parent.cur ? parent.cur.steps : []
                        delegate: Rectangle {
                            required property var modelData
                            required property int index
                            readonly property var ms: _root.missions
                            readonly property var pl: ms ? ms.placeOf(modelData.place) : null
                            Layout.fillWidth: true
                            implicitHeight: stepRow.implicitHeight + _pad * 0.5
                            radius: 4
                            color: pl ? "#141C2A" : "#3A1414"
                            RowLayout {
                                id: stepRow
                                anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: _pad * 0.4 }
                                QGCLabel { text: (index + 1) + "."; font.bold: true; color: "#FFB020" }
                                QGCLabel {
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                    text: pl ? pl.name : qsTr("(deleted place)")
                                    color: pl ? "#E6EEF8" : "#FF8080"
                                }
                                QGCLabel { text: qsTr("wait"); font.pointSize: _small; color: "#8090A8" }
                                QGCTextField {
                                    Layout.preferredWidth: ScreenTools.defaultFontPixelWidth * 6
                                    text: String(modelData.wait_s)
                                    inputMethodHints: Qt.ImhDigitsOnly
                                    validator: IntValidator { bottom: 0; top: 600 }
                                    onEditingFinished: { const v = parseInt(text); if (!isNaN(v) && v !== modelData.wait_s) ms.setWait(index, v) }
                                }
                                QGCLabel { text: qsTr("s"); font.pointSize: _small; color: "#8090A8" }
                                QGCButton { text: "▲"; enabled: index > 0; onClicked: ms.moveStep(index, -1) }
                                QGCButton { text: "▼"; enabled: index < ms.currentMission.steps.length - 1; onClicked: ms.moveStep(index, 1) }
                                QGCButton { text: "✕"; onClicked: ms.removeStep(index) }
                            }
                        }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        visible: parent.cur !== null
                        QGCComboBox {
                            id: stepPlace
                            Layout.fillWidth: true
                            model: _root.places ? _root.places.places.map(function(p) { return p.name }) : []
                        }
                        QGCButton {
                            text: qsTr("＋ Add step")
                            enabled: _root.places && stepPlace.currentIndex >= 0 && stepPlace.currentIndex < _root.places.places.length
                            onClicked: _root.missions.addStep(_root.places.places[stepPlace.currentIndex].id, 0)
                        }
                    }
                    QGCLabel {
                        visible: parent.cur !== null
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        font.pointSize: _small
                        readonly property var problems: parent.ms && parent.cur ? parent.ms.check(parent.cur) : []
                        color: problems.length ? "#FFC060" : "#8090A8"
                        text: parent.cur ? (problems.length ? "⚠ " + problems.join(" ")
                              : qsTr("%1 steps · about %2 m in straight lines (the planner's real path is longer)")
                                    .arg(parent.cur.steps.length).arg(parent.ms.lengthM(parent.cur).toFixed(1))) : ""
                    }
                    QGCLabel {
                        visible: parent.ms && parent.ms.feedback.length > 0
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        font.pointSize: _small
                        color: parent.ms && parent.ms.feedbackError ? "#FF8080" : "#C0C8D8"
                        text: parent.ms ? parent.ms.feedback : ""
                    }
                }

                // Transient command feedback (separate from the persistent instruction).
                QGCLabel {
                    visible: recorder.feedback.length > 0
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    text: recorder.feedback
                    color: _root._feedbackColor(recorder.feedback, recorder.feedbackError)
                    font.pointSize: _small
                }
            }
        }
    }

    // ---- centre: Live lidar / Saved map ------------------------------------------
    Item {
        id: canvasArea
        anchors { left: leftPanel.right; right: parent.right; top: header.bottom; bottom: parent.bottom }
        clip: true

        PXLABSLiveCanvas {
            anchors.fill: parent
            visible: _root._canvasMode === "live"
            live: _root.live
            pxPerM: _root._livePxPerM
            headingUp: _root.headingUp
        }

        // Saved map (nav2_map_server PNG: top row = max y, origin = bottom-left pixel)
        Rectangle {
            anchors.fill: parent
            visible: _root._canvasMode === "map"
            color: "#0B0F16"
            Flickable {
                id: mapFlick
                anchors.fill: parent
                clip: true
                contentWidth:  Math.max(width,  mapImg.width)
                contentHeight: Math.max(height, mapImg.height)
                Image {
                    id: mapImg
                    readonly property var mv: recorder.mapView
                    source: mv ? mv.url : ""
                    smooth: false
                    cache: false
                    width:  mv ? mv.width  * _root._mapScale : 0
                    height: mv ? mv.height * _root._mapScale : 0
                    PXLABSCleanMap {
                        id: indoorClean
                        anchors.fill: parent
                        unknownColor: "#0B0F16"          // opaque: covers the raw image underneath
                        visible: _root.cleanMap && mapImg.status === Image.Ready && ready
                        mapView: _root.cleanMap && mapImg.status === Image.Ready ? mapImg.mv : null   // filter runs only when Clean is on
                    }
                    x: Math.max(0, (mapFlick.width - width) / 2)
                    y: Math.max(0, (mapFlick.height - height) / 2)
                    // map frame origin (0,0): where the mapping drive started, NOT the rover
                    Rectangle {
                        id: originMark
                        readonly property var mv: recorder.mapView
                        visible: mv !== null
                        width: 10; height: 10; radius: 5
                        color: "transparent"; border.color: "#3A8DFF"; border.width: 2
                        x: mv ? (-mv.origin[0] / mv.resolution) * _root._mapScale - 5 : 0
                        y: mv ? (mv.height - (-mv.origin[1] / mv.resolution)) * _root._mapScale - 5 : 0
                        QGCLabel {
                            anchors { left: parent.right; leftMargin: 4; verticalCenter: parent.verticalCenter }
                            text: qsTr("map start (0,0)")
                            color: "#3A8DFF"
                            font.pointSize: _small
                        }
                    }
                    PXLABSSafety { id: safety; mapView: _root._originOk && mapImg.status === Image.Ready ? recorder.mapView : null; zones: _root.zones; nav: _root.nav }
                    // Rover at true size, arrow = front. Only with a confirmed position on THIS map.
                    Canvas {
                        id: roverMark
                        readonly property var  mv:   recorder.mapView
                        readonly property var  onMap: mv !== null && _root.live !== null ? _root.live.onMap(mv.name, mv.sha256 || "", _root.nav)
                                                                                         : ({ state: "none", pose: null, live: false, problem: "" })
                        readonly property bool shown: _root._originOk && mapImg.status === Image.Ready && onMap.pose !== null
                        readonly property var  pose: shown ? onMap.pose : null
                        readonly property real perM: mv ? _root._mapScale / mv.resolution : 0     // screen px per metre
                        visible: shown
                        width:  Math.max(40, Math.min(1200, perM * 2)); height: width
                        x: pose ? (pose.x - mv.origin[0]) * perM - width / 2 : 0
                        y: pose ? mv.height * _root._mapScale - (pose.y - mv.origin[1]) * perM - height / 2 : 0
                        onPoseChanged: requestPaint()
                        onPerMChanged: requestPaint()
                        Connections { target: safety; function onReadyChanged() { roverMark.requestPaint() } }
                        Connections { target: _root.live; function onUpdated() { if (roverMark.visible) roverMark.requestPaint() } }
                        onPaint: {
                            const ctx = getContext("2d")
                            ctx.reset()
                            if (!pose) return
                            ctx.translate(width / 2, height / 2)
                            ctx.rotate(-pose.yaw + Math.PI / 2)
                            const safe = onMap.state === "matched" ? safety.check(pose, _root.live.scanPoints()) : null
                            _root.live.drawRover(ctx, perM, onMap.state === "matched", safe !== null)   // grey = estimated
                            if (safe) safety.drawLine(ctx, perM, safe)
                        }
                    }
                    // Click on the map to add / move / set facing (only while a place mode is on)
                    MouseArea {
                        anchors.fill: parent
                        enabled: _root._placeMode !== "" || _root._drawing
                        cursorShape: enabled ? Qt.CrossCursor : Qt.ArrowCursor
                        onClicked: (m) => _root._mapClick(m.x / _root._mapScale, m.y / _root._mapScale)
                    }
                    // Places where the rover often did not know the map (test drives): information only
                    Repeater {
                        model: _root.create && _root.create.pictureOpen && _root._originOk && _root.showWeak ? _root.create.weakSpots : []
                        delegate: Rectangle {
                            readonly property var  mv: recorder.mapView
                            readonly property real perM: mv ? _root._mapScale / mv.resolution : 0
                            width: Math.max(14, perM * 0.6); height: width; radius: width / 2
                            color: "#40FFB020"; border.color: "#FFB020"; border.width: 2
                            x: mv ? (modelData.x - mv.origin[0]) * perM - width / 2 : 0
                            y: mv ? mv.height * _root._mapScale - (modelData.y - mv.origin[1]) * perM - height / 2 : 0
                            QGCLabel {
                                anchors { left: parent.right; leftMargin: 3; verticalCenter: parent.verticalCenter }
                                text: typeof modelData.missed === "number" && typeof modelData.seen === "number"
                                      ? qsTr("lost %1 of %2").arg(modelData.missed).arg(modelData.seen) : ""
                                color: "#FFB020"; font.pointSize: _small
                            }
                        }
                    }
                    PXLABSZoneCanvas {
                        anchors.fill: parent
                        visible: _root._originOk && _root.zones !== null
                        mapView: recorder.mapView
                        zones: _root.zones
                        selected: _root._section === "zones" ? _root._selZone : ""
                        pxScale: _root._mapScale
                    }
                    PXLABSRouteCanvas {
                        anchors.fill: parent
                        visible: _root._section === "mission" && _root._originOk
                        mapView: recorder.mapView
                        missions: _root.missions
                        mission: _root.missions ? _root.missions.currentMission : null
                        pxScale: _root._mapScale
                    }
                    Repeater {
                        model: _root.places && recorder.mapView && _root.places.mapName === recorder.mapView.name && _root._originOk
                               ? _root.places.places : []
                        delegate: PXLABSPlaceMarker {
                            place: modelData
                            mapView: recorder.mapView
                            pxScale: _root._mapScale
                            selected: _root._selPlace === modelData.id
                            warn: { safety.ready; safety.pad; safety._polys; safety._gone; return safety.placeProblem(modelData.x, modelData.y) }
                            onClicked: { _root._selPlace = modelData.id; _root._section = "places" }
                        }
                    }
                }
            }
            // Position on the map not known: the live lidar cannot be placed on it, so it is shown beside it.
            Rectangle {                         // what the orange circles are
                visible: _root.showWeak && _root._originOk && _root.create !== null && _root.create.pictureOpen && _root.create.weakSpots.length > 0
                anchors { left: parent.left; bottom: parent.bottom; margins: ScreenTools.defaultFontPixelWidth }
                width: weakText.implicitWidth + _pad; height: weakText.implicitHeight + _pad * 0.5
                z: 6; color: "#E0121A26"; radius: 4
                QGCLabel {
                    id: weakText
                    anchors.centerIn: parent
                    font.pointSize: _small; color: "#FFB020"
                    text: qsTr("Orange circle = the rover often did not recognise this place in the test drives. Not an obstacle, nothing is blocked.")
                }
            }
            Rectangle {
                visible: recorder.mapView && !roverMark.onMap.live && _root.live !== null && _root.live.fresh
                anchors { right: parent.right; bottom: parent.bottom; margins: ScreenTools.defaultFontPixelWidth }
                width: ScreenTools.defaultFontPixelWidth * 34; height: width
                z: 6
                color: "#0B0F16"; border.color: "#2A3A52"; border.width: 1; radius: 4
                clip: true
                PXLABSLiveCanvas {
                    anchors.fill: parent; anchors.margins: 1
                    live: _root.live
                    pxPerM: width / 10          // about 5 m around the rover
                    headingUp: true
                }
                QGCLabel {
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 4 }
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    font.pointSize: ScreenTools.smallFontPointSize
                    color: "#FFB020"
                    text: qsTr("Lidar now · %1").arg((_root.locator && _root.locator.wanted ? _root.locator.statusText(roverMark.onMap) : "")
                                                     || roverMark.onMap.problem || qsTr("place on the map not known yet"))
                }
            }
            PXLABSPlaceRover {
                anchors.fill: mapFlick
                z: 7
                visible: recorder.mapView !== null && mapImg.status === Image.Ready && _root.locator !== null && _root.locator.wanted
                locator: _root.locator; live: _root.live; mapView: recorder.mapView; originOk: _root._originOk
                ox: mapImg.x - mapFlick.contentX; oy: mapImg.y - mapFlick.contentY; pxScale: _root._mapScale
            }
            // Live lidar drawn ON the map at the rover's position: the points must lie on the walls.
            Canvas {
                id: mapScan
                anchors.fill: mapFlick
                visible: roverMark.shown && roverMark.onMap.live
                readonly property real ox: mapImg.x - mapFlick.contentX
                readonly property real oy: mapImg.y - mapFlick.contentY
                onOxChanged: requestPaint()
                onOyChanged: requestPaint()
                onVisibleChanged: requestPaint()
                Connections {
                    target: _root.live
                    function onUpdated() { if (mapScan.visible) mapScan.requestPaint() }
                }
                onPaint: {
                    const ctx = getContext("2d")
                    ctx.reset()
                    const p = roverMark.pose, mv = recorder.mapView, k = roverMark.perM
                    if (!p || !mv || !roverMark.onMap.live || !_root.live.fresh) return
                    const rx = ox + (p.x - mv.origin[0]) * k, ry = oy + mapImg.height - (p.y - mv.origin[1]) * k
                    const d = Math.max(2, k * 0.04), sc = _root.live.scan
                    ctx.fillStyle = roverMark.onMap.state === "matched" ? "#FF6A4A" : "#8090A0"
                    for (let i = 0; i < sc.length; ++i) {
                        const q = _root.live.project(sc[i], p.yaw, false)
                        ctx.fillRect(rx + q.e * k - d / 2, ry - q.n * k - d / 2, d, d)
                    }
                }
            }
            QGCLabel {
                anchors.centerIn: parent
                visible: !recorder.mapView
                horizontalAlignment: Text.AlignHCenter
                text: recorder.mapLoading ? qsTr("Fetching map…") : qsTr("No saved map selected.\nMaps → View.")
                color: "#4A5A72"
            }
        }

        // Live placeholder when not streaming
        QGCLabel {
            anchors.centerIn: parent
            visible: _root._canvasMode === "live" && !(_root.live && _root.live.fresh)
            horizontalAlignment: Text.AlignHCenter
            text: _root.live && _root.live.error.length ? qsTr("Live lidar: no data\n") + _root.live.error
                : qsTr("Live lidar: connecting…")
            color: "#5A6A82"
        }

        // Top bar: mode + zoom + info
        Rectangle {
            anchors { left: parent.left; right: parent.right; top: parent.top }
            height: topRow.implicitHeight + _pad
            color: Qt.rgba(0.07, 0.10, 0.15, 0.85)
            RowLayout {
                id: topRow
                anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: _pad * 0.5 }
                spacing: _pad * 0.5
                QGCLabel {
                    text: _root._canvasMode === "map" ? qsTr("You see: %1").arg(recorder.mapView.name)
                          : _root._recordingNow ? qsTr("Live lidar (recording)") : qsTr("Live lidar (no map open)")
                }
                QGCLabel {
                    readonly property string on: _root.locator && _root.locator.wanted && _root.locator.state_ === "running" ? _root.locator.runningMap : ""
                    visible: _root._canvasMode === "map" && on.length > 0
                    font.bold: true
                    color: recorder.mapView && on === recorder.mapView.name ? "#7CFFB0" : "#FFB020"
                    text: recorder.mapView && on === recorder.mapView.name ? qsTr("✓ rover is on this map") : qsTr("⚠ Rover is on: %1").arg(on)
                }
                QGCButton {
                    visible: _root._section !== "maps"
                    text: qsTr("Choose map…")
                    onClicked: _root._section = "maps"
                }
                QGCCheckBox {
                    visible: _root._canvasMode === "map" && _root.create !== null && _root.create.pictureOpen && _root.create.weakSpots.length > 0
                    text: visible ? qsTr("Weak spots (%1)").arg(_root.create.weakSpots.length) : ""
                    checked: _root.showWeak
                    onClicked: { _root.showWeak = checked; QGroundControl.saveGlobalSetting("pxlabs_map_weak", checked ? "1" : "0") }
                }
                QGCCheckBox {
                    visible: _root._canvasMode === "map"
                    text: qsTr("Clean")
                    checked: _root.cleanMap
                    onClicked: {
                        _root.cleanMap = checked
                        QGroundControl.saveGlobalSetting("pxlabs_map_clean", checked ? "1" : "0")
                    }
                }
                QGCCheckBox {
                    visible: _root._canvasMode === "live"
                    text: qsTr("Heading up")
                    checked: _root.headingUp
                    onClicked: {
                        _root.headingUp = checked
                        QGroundControl.saveGlobalSetting("pxlabs_indoor_heading_up", checked ? "1" : "0")
                    }
                }
                QGCButton {
                    visible: _root._canvasMode === "live"
                    text: qsTr("Clear path")
                    onClicked: if (_root.live) _root.live.clearPath()
                }
                QGCButton {
                    visible: _root.locator !== null && _root.locator.wanted
                    enabled: visible && _root.locator.canPress
                    text: _root.locator ? _root.locator.buttonText : ""
                    onClicked: _root.locator.press()
                }
                QGCButton {
                    visible: _root.locator !== null && _root.locator.offerUseMap
                    enabled: visible && _root.locator.canUseMap && recorder.recState !== "recording"
                    text: qsTr("Switch rover to this map")
                    onClicked: QGroundControl.showMessageDialog(_root, qsTr("Change the rover's map"), _root.locator.useMapQuestion,
                                                                Dialog.Yes | Dialog.No, function() { _root.locator.useMap() })
                }
                Repeater {                      // two saved maps fit this place: the operator picks
                    model: _root.locator !== null && _root.locator.wanted ? _root.locator.choices : []
                    delegate: QGCButton { text: modelData; onClicked: _root.locator.choose(modelData) }
                }
                Item { Layout.fillWidth: true }
                QGCLabel {
                    font.pointSize: _small
                    color: "#8090A8"
                    text: _root._canvasMode === "live"
                          ? (_root.live && _root.live.fresh ? (_root.headingUp ? qsTr("heading up · ") : qsTr("odom axes · "))
                             + qsTr("odom (drifts) · %1 pts").arg(_root.live.scan.length) : "")
                          : (recorder.mapView ? qsTr("%1 × %2 m · %3 m/cell").arg((recorder.mapView.width * recorder.mapView.resolution).toFixed(1))
                                                  .arg((recorder.mapView.height * recorder.mapView.resolution).toFixed(1)).arg(recorder.mapView.resolution)
                             + (!_root.cleanMap ? "" : indoorClean.fallback.length ? " · " + indoorClean.fallback
                                : qsTr(" · Clean = filtered, obstacles may be hidden"))
                             + (_root.zones && _root.zones.notShown ? (_root.zones.loading ? qsTr(" · reading the blocked areas…") : qsTr(" · ⚠ BLOCKED AREAS NOT SHOWN: not read yet")) : "")
                             + (roverMark.shown ? "" : qsTr(" · rover not shown: %1")
                                .arg(roverMark.onMap.problem || qsTr("no position")))
                             + (roverMark.shown && roverMark.onMap.state === "estimated" ? qsTr(" · ⚠ position estimated from the wheels") : "")
                             + (roverMark.shown && roverMark.onMap.state === "matched" ? qsTr(" · ✓ position matches this map") : "") : "")
                }
                QGCButton { text: "−"; onClicked: _root._zoom(1 / 1.4) }
                QGCButton { text: "+"; onClicked: _root._zoom(1.4) }
            }
        }
    }
}
