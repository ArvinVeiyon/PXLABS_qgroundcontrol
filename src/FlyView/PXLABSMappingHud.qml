/****************************************************************************
 *
 * PXLABS G-Control: mapping mini window in Fly View
 *
 * Lets the operator drive with the full FPV video and still see the mapping
 * recording: REC time, size, free space, sensor health, Stop. Movable and
 * closable. It opens by itself when a recording starts; the "● MAP REC"
 * toolbar chip opens and closes it. Position is saved.
 * State comes from the shared recorder (mainWindow.mappingRecorder).
 *
 ****************************************************************************/

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

import QGroundControl
import QGroundControl.Controls

Rectangle {
    id: _hud

    property var  recorder: null
    property var  live:     null
    property real maxX: parent ? parent.width : 0
    property real maxY: parent ? parent.height : 0

    readonly property real _pad:   ScreenTools.defaultFontPixelWidth
    readonly property real _small: ScreenTools.smallFontPointSize
    readonly property bool _rec:   recorder && recorder.recState === "recording"
    readonly property bool _unk:   recorder && recorder.recState === "unknown" && recorder.maybeRecording
    property bool _posReady: false

    visible: recorder !== null && recorder.hudOpen
    width:   ScreenTools.defaultFontPixelWidth * 30
    height:  col.implicitHeight + _pad * 1.2
    radius:  6
    color:   Qt.rgba(0.04, 0.06, 0.10, 0.96)   // near-opaque: labels behind must not show through (bench 2026-12-23)
    border.width: 1
    border.color: !recorder ? "grey" : recorder.healthBad ? "#FF5050" : _rec ? "#FFB040" : Qt.rgba(0.3, 0.7, 1.0, 0.4)

    function _clamp() {
        x = Math.max(0, Math.min(x, maxX - width))
        y = Math.max(0, Math.min(y, maxY - height))
    }
    function _save() {
        if (!_posReady) return
        QGroundControl.saveGlobalSetting("pxlabs_maphud_x", Math.round(x).toString())
        QGroundControl.saveGlobalSetting("pxlabs_maphud_y", Math.round(y).toString())
    }
    Component.onCompleted: Qt.callLater(function() {
        const sx = parseInt(QGroundControl.loadGlobalSetting("pxlabs_maphud_x", "-1"))
        const sy = parseInt(QGroundControl.loadGlobalSetting("pxlabs_maphud_y", "-1"))
        x = sx >= 0 ? sx : _pad * 2
        y = sy >= 0 ? sy : maxY * 0.35
        _clamp()
        _posReady = true
    })
    onMaxXChanged: _clamp()
    onMaxYChanged: _clamp()

    function _deadCount() { return recorder ? recorder.dead.length : 0 }
    function _measured()  { return recorder && Object.keys(recorder.topics).length > 0 }

    ColumnLayout {
        id: col
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: _pad * 0.6 }
        spacing: _pad * 0.4

        // Title bar: drag to move, ✕ to close
        Item {
            Layout.fillWidth: true
            implicitHeight: ScreenTools.defaultFontPixelHeight * 1.5
            MouseArea {
                anchors.fill: parent
                drag.target: _hud
                drag.axis: Drag.XAndYAxis
                cursorShape: drag.active ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                onReleased: { _hud._clamp(); _hud._save() }
            }
            QGCLabel {
                id: titleLbl
                anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                text: recorder && recorder.stopping ? qsTr("■ MAP STOPPING…") : _hud._rec ? qsTr("● MAP REC") : _hud._unk ? qsTr("● MAP REC ?") : qsTr("Mapping")
                color: recorder && recorder.healthBad ? "#FF8080" : _hud._rec ? "#FFC060" : "#8BBFFF"
                font.bold: true
                font.pointSize: _small
                SequentialAnimation on opacity {
                    running: _hud._rec
                    loops: Animation.Infinite
                    onRunningChanged: if (!running) titleLbl.opacity = 1
                    NumberAnimation { to: 0.45; duration: 700 }
                    NumberAnimation { to: 1.0;  duration: 700 }
                }
            }
            QGCLabel {
                anchors { right: closeBtn.left; rightMargin: _pad; verticalCenter: parent.verticalCenter }
                visible: recorder && recorder.minutes >= 0 && (_hud._rec || _hud._unk)
                text: recorder ? recorder.minutes.toFixed(1) + " min" : ""
                color: recorder && recorder.minutes >= recorder.warnMinutes ? "#FFC060" : "white"
                font.bold: true
                font.pointSize: _small
            }
            QGCLabel {
                id: closeBtn
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                text: "✕"
                font.pointSize: _small
                color: closeMa.containsMouse ? "white" : "#8090A8"
                MouseArea {
                    id: closeMa
                    anchors.fill: parent
                    anchors.margins: -_pad * 0.5
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: recorder.hudOpen = false
                }
            }
        }

        // State line (persistent instruction, shortened)
        QGCLabel {
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            visible: !_hud._rec
            text: recorder ? recorder.instruction : ""
            color: recorder && (recorder.died || _hud._unk) ? "#FF9090" : "#C0C8D8"
            font.pointSize: _small
        }

        // Size / free
        RowLayout {
            Layout.fillWidth: true
            visible: recorder && (_hud._rec || recorder.sizeGb >= 0)
            QGCLabel {
                text: recorder && recorder.sizeGb >= 0 ? recorder.sizeGb.toFixed(1) + " GB" : "— GB"
                font.pointSize: _small
            }
            Item { Layout.fillWidth: true }
            QGCLabel {
                text: recorder && recorder.freeGb >= 0 ? qsTr("free %1 GB").arg(recorder.freeGb.toFixed(0)) : ""
                color: recorder && recorder.freeGb >= 0 && recorder.freeGb < recorder.lowFreeGb ? "#FF8080" : "#A0A8B8"
                font.pointSize: _small
            }
        }

        // Mini lidar: rover at the centre, heading up (live stream, ~5 Hz)
        RowLayout {
            Layout.fillWidth: true
            visible: _hud._rec || _hud._unk
            QGCCheckBox {
                text: qsTr("Lidar")
                checked: recorder && recorder.hudLidar
                onClicked: recorder.hudLidar = checked
            }
            Item { Layout.fillWidth: true }
            QGCLabel {
                visible: recorder && recorder.hudLidar
                text: live && live.fresh ? qsTr("live") : live && live.error.length ? qsTr("no data") : qsTr("connecting…")
                color: live && live.fresh ? "#7CFFB0" : "#A0A8B8"
                font.pointSize: _small
            }
        }
        PXLABSLiveCanvas {
            Layout.fillWidth: true
            Layout.preferredHeight: width * 0.75
            visible: (_hud._rec || _hud._unk) && recorder && recorder.hudLidar
            live: _hud.live
            robotFrame: true
        }

        // Sensor health: one line when all good, red list when not
        QGCLabel {
            Layout.fillWidth: true
            visible: _hud._rec
            wrapMode: Text.WordWrap
            // Same rule as the Indoor rows (recorder.topicState / sensorsAllOk).
            readonly property var deadNames: recorder ? recorder.topicNames.filter(function(t) { return recorder.topicState(t) === "dead" }) : []
            readonly property int unmeasured: recorder ? recorder.topicNames.filter(function(t) { return recorder.topicState(t) === "unmeasured" }).length : 0
            text: deadNames.length ? qsTr("✗ Dead: ") + deadNames.map(function(t) { return t.split("/").pop() }).join(", ")
                : recorder && recorder.sensorsAllOk ? qsTr("✓ All sensors OK")
                : unmeasured > 0 ? qsTr("Sensors: %1 not measured yet").arg(unmeasured)
                : qsTr("Sensors: checking…")
            color: deadNames.length ? "#FF8080" : recorder && recorder.sensorsAllOk ? "#7CFFB0" : "#A0A8B8"
            font.pointSize: _small
        }

        QGCLabel {
            Layout.fillWidth: true
            visible: _hud._rec && recorder && (recorder.minutes >= recorder.warnMinutes ||
                                               (recorder.freeGb >= 0 && recorder.freeGb < recorder.lowFreeGb))
            wrapMode: Text.WordWrap
            text: qsTr("Return to the start point and stop.")
            color: "#FFC060"
            font.pointSize: _small
        }

        // Last command result (e.g. "✓ Saved …")
        QGCLabel {
            Layout.fillWidth: true
            visible: recorder && recorder.feedback.length > 0 && !_hud._rec
            wrapMode: Text.WordWrap
            text: recorder ? recorder.feedback : ""
            color: recorder && recorder.feedbackError ? "#FF9090" : "#7CFFB0"
            font.pointSize: _small
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: _pad * 0.5
            QGCButton {
                Layout.fillWidth: true
                text: recorder && recorder.stopping ? qsTr("Stopping…") : qsTr("Stop & save")
                enabled: recorder && recorder.canStop
                visible: recorder && (_hud._rec || _hud._unk || recorder.stopping)
                onClicked: QGroundControl.showMessageDialog(_hud, qsTr("Stop mapping recording"),
                    recorder.recState === "unknown"
                        ? qsTr("Recorder status is unknown. Send Stop anyway? (Safe: if nothing is recording, the rover says so.)")
                        : qsTr("Stop the recording and save it on the rover?"),
                    Dialog.Yes | Dialog.No, function() { recorder.stop() })
            }
            QGCButton {
                Layout.fillWidth: true
                text: qsTr("Indoor ▸")
                onClicked: if (mainWindow.allowViewSwitch()) mainWindow.showIndoorView()
            }
        }
    }
}
