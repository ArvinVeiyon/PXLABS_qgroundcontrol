/****************************************************************************
 *
 * PXLABS G-Control: HOLD button (Fly View).
 *
 * One click sends a MAVLink mode change to PX4 "Hold" (AUTO_LOITER), straight
 * from G-Control to PX4. It does NOT go through SSH or the companion, so it
 * works when the companion command channel is stuck. It DOES need the MAVLink
 * radio link: with no link, only the RC kill switch stops the rover.
 * No confirmation dialog: a stop must be instant.
 *
 * Fail closed (Codex R13-1/R13B): only for a PX4 GROUND ROVER (MAV_TYPE_GROUND_ROVER) whose mode list contains
 * Hold; any other vehicle (e.g. the drone) gets no button, and there is no
 * fallback command (QGC's generic pause would send a reposition, not a stop).
 *
 * Confirmation (Codex R13-2): bound to the vehicle clicked, needs the link up,
 * and a Hold reported AFTER the click. Cleared on vehicle switch, link loss or
 * when the mode leaves Hold. A mode report is not proof the wheels stopped.
 *
 ****************************************************************************/

import QtQuick
import QtQuick.Layouts

import QGroundControl
import QGroundControl.Controls

Rectangle {
    id: _h

    readonly property var  _v: QGroundControl.multiVehicleManager.activeVehicle
    readonly property bool supported: _v !== null && _v.px4Firmware && _v.groundRover === true &&   // not boats (R13B)
                                      _v.flightModes.indexOf(_v.pauseFlightMode) >= 0
    readonly property bool _linkLost: _v !== null && _v.vehicleLinkManager && _v.vehicleLinkManager.communicationLost
    readonly property bool _inHold: _v !== null && _v.flightMode === _v.pauseFlightMode

    property var    _sentTo: null        // vehicle the last click went to
    property string _state:  ""          // "" | sent | confirmed | unconfirmed | already
    readonly property string _statusText:
        _state === "sent"        ? qsTr("Hold sent…")
      : _state === "confirmed"   ? qsTr("✓ PX4 reports Hold (check the wheels stopped)")
      : _state === "already"     ? qsTr("Already in Hold")
      : _state === "unconfirmed" ? qsTr("✗ Hold NOT confirmed: use the RC kill switch")
      : ""

    // Shown only when it matters (Vinoth 2026-12-24): ARMED and in a non-manual mode
    // (AutoNav, Mission, Return, Hold, ...). Disarmed or in a stick mode the RC is in control.
    // A pending/failed result stays visible until it resolves.
    readonly property var _manualModes: ["Manual", "Acro", "Stabilized", "Position", "Altitude", "Rattitude"]
    readonly property bool needed: supported && _v.armed && _manualModes.indexOf(_v.flightMode) < 0
    visible: needed || (supported && (_state === "sent" || _state === "unconfirmed"))
    width:  col.implicitWidth + ScreenTools.defaultFontPixelWidth * 2
    height: col.implicitHeight + ScreenTools.defaultFontPixelHeight * 0.6
    radius: ScreenTools.defaultFontPixelHeight * 0.4
    color: _linkLost ? "#4A4A4A" : _inHold ? "#5A1010" : "#C62828"
    border.color: "#FFFFFF"
    border.width: mouse.pressed ? 3 : 1

    function _reset() { confirm.stop(); _state = ""; _sentTo = null }
    // The target is fixed when the button is PRESSED; any change before release cancels (R13B).
    property var _pressTarget: null
    function _cancelPress() { _pressTarget = null }
    on_VChanged:       { _reset(); _cancelPress() }        // vehicle switch: old result and press are void
    onSupportedChanged: _cancelPress()
    on_LinkLostChanged: if (_linkLost) { _reset(); _cancelPress() }
    on_InHoldChanged: {
        if (!_inHold) { if (_state === "confirmed" || _state === "already") _reset(); return }
        // Hold reported after our click, by the vehicle we clicked, with the link up.
        if (_state === "sent" && _sentTo === _v && !_linkLost) { confirm.stop(); _state = "confirmed" }
    }

    function sendHold(target) {
        if (!supported || _linkLost || target !== _v) return   // fail closed: no fallback command
        _sentTo = _v
        if (_inHold) { _state = "already"; return }
        _state = "sent"
        _v.flightMode = _v.pauseFlightMode
        confirm.restart()
    }

    Timer {
        id: confirm
        interval: 3000
        onTriggered: if (_h._state === "sent") _h._state = "unconfirmed"
    }

    ColumnLayout {
        id: col
        anchors.centerIn: parent
        spacing: 0
        QGCLabel {
            Layout.alignment: Qt.AlignHCenter
            text: qsTr("■ HOLD")
            font.bold: true
            font.pointSize: ScreenTools.largeFontPointSize
            color: "#FFFFFF"
        }
        QGCLabel {
            Layout.alignment: Qt.AlignHCenter
            Layout.maximumWidth: ScreenTools.defaultFontPixelWidth * 40
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignHCenter
            font.pointSize: ScreenTools.smallFontPointSize
            color: _h._state === "unconfirmed" ? "#FFD0D0" : "#FFE8E8"
            text: _h._linkLost ? qsTr("No MAVLink link: use the RC kill switch")
                : _h._statusText.length ? _h._statusText
                : _h._v ? qsTr("Mode: %1").arg(_h._v.flightMode) : ""
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        enabled: _h.supported && !_h._linkLost
        onPressed:  _h._pressTarget = _h._v
        onCanceled: _h._cancelPress()
        onClicked: { const t = _h._pressTarget; _h._cancelPress(); if (t !== null) _h.sendHold(t) }
    }
}
