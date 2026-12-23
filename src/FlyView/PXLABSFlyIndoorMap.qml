/****************************************************************************
 *
 * PXLABS G-Control: indoor map in the Fly View map area.
 *
 * Covers the outdoor (satellite) map with an indoor picture when the vehicle
 * has no GPS, or when the operator picks Indoor:
 *   Live      = live lidar + odometry path around the rover (PXLABSLiveCanvas).
 *   Saved map = the map last opened in Indoor → Maps → View. The rover and its
 *               scan are drawn on it ONLY when the companion reports a pose on
 *               that map (live "map_pose", needs relocalisation); otherwise the
 *               map is a reference picture and says so.
 * Map mode: Auto (indoor when GPS < 3D fix for 5 s, outdoor when ≥ 3D for 5 s,
 * outdoor with no vehicle) / Indoor / Outdoor. Remembered.
 * Display only: nothing here commands the vehicle.
 *
 ****************************************************************************/

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

import QGroundControl
import QGroundControl.Controls

Item {
    id: _root

    property var   recorder:  null         // PXLABSMappingRecorder (MainWindow)
    property var   live:      null         // PXLABSMapLive (MainWindow)
    property var   places:    null         // PXLABSPlaces (MainWindow): shown here, edited in Indoor
    property Item  mapItem:   null         // FlyViewMap, the area we cover
    property bool  pipMode:   false        // map shown small (picture-in-picture)
    property real  topInset:  0            // toolbar height when the map is full window

    // ---- map mode ----------------------------------------------------------
    property string mode: QGroundControl.loadGlobalSetting("pxlabs_fly_map_mode", "auto")   // auto|indoor|outdoor
    property bool   _autoIndoor: false
    readonly property bool indoorActive: mode === "indoor" || (mode === "auto" && _autoIndoor)
    readonly property var  _vehicle: QGroundControl.multiVehicleManager.activeVehicle
    readonly property int  _gpsLock: _vehicle && _vehicle.gps && _vehicle.gps.lock ? _vehicle.gps.lock.rawValue : -1
    property double _catSinceMs: 0         // when the current fix category (fix / no fix) began
    property int    _cat:        -1        // 1 = 3D fix, 0 = no fix, -1 = unknown
    readonly property int _hysteresisMs: 5000
    on_VehicleChanged: { _cat = -1; _catSinceMs = 0; _autoIndoor = false }   // Codex R10-4
    // Any category change restarts the 5 s window at once, even between ticks (R10B).
    on_GpsLockChanged: {
        const cat = _gpsLock >= 3 ? 1 : 0
        if (_vehicle && cat !== _cat) { _cat = cat; _catSinceMs = Date.now() }
    }

    function cycleMode() {
        mode = mode === "auto" ? "indoor" : mode === "indoor" ? "outdoor" : "auto"
        QGroundControl.saveGlobalSetting("pxlabs_fly_map_mode", mode)
    }
    function _modeText() {
        if (mode === "indoor")  return qsTr("Map: Indoor")
        if (mode === "outdoor") return qsTr("Map: Outdoor")
        return _autoIndoor ? qsTr("Map: Auto · Indoor (no GPS fix)") : qsTr("Map: Auto · Outdoor")
    }

    Timer {
        interval: 500; repeat: true; running: true; triggeredOnStart: true
        onTriggered: {
            if (!_root._vehicle) { _root._cat = -1; _root._autoIndoor = false; return }
            const now = Date.now()
            const cat = _root._gpsLock >= 3 ? 1 : 0
            if (cat !== _root._cat) { _root._cat = cat; _root._catSinceMs = now; return }
            if (now - _root._catSinceMs < _root._hysteresisMs) return      // 5 s continuous
            _root._autoIndoor = (cat === 0)
        }
    }

    // ---- view inside indoor mode -------------------------------------------
    property string view: QGroundControl.loadGlobalSetting("pxlabs_fly_indoor_view", "live")   // live|map
    function setView(v) { view = v; QGroundControl.saveGlobalSetting("pxlabs_fly_indoor_view", v) }
    property bool cleanMap: QGroundControl.loadGlobalSetting("pxlabs_map_clean", "1") !== "0"
    function setClean(v) { cleanMap = v; QGroundControl.saveGlobalSetting("pxlabs_map_clean", v ? "1" : "0") }
    readonly property bool headingUp: QGroundControl.loadGlobalSetting("pxlabs_indoor_heading_up", "1") !== "0"

    // The live stream also carries map_pose, so it runs in both views while indoor is shown.
    Binding {
        target: _root.recorder; property: "flyIndoorLive"
        value: _root.indoorActive && _root.visible &&
               (_root.view === "live" || _root.pipMode || (_root._mapReady && _root._originOk))   // R10-3, R10B
        when: _root.recorder !== null
    }

    // Remember the last viewed saved map across restarts (its PNG stays in the local cache).
    Connections {
        target: _root.recorder
        function onMapViewChanged() {
            const mv = _root.recorder.mapView
            if (mv) QGroundControl.saveGlobalSetting("pxlabs_fly_indoor_mapview", JSON.stringify(mv))
        }
    }
    Component.onCompleted: {
        if (!recorder || recorder.mapView) return
        try {
            const mv = JSON.parse(QGroundControl.loadGlobalSetting("pxlabs_fly_indoor_mapview", ""))
            if (mv && typeof mv.name === "string" && typeof mv.url === "string" && typeof mv.resolution === "number" &&
                    Array.isArray(mv.origin) && typeof mv.width === "number" && typeof mv.height === "number")
                recorder.mapView = mv
        } catch (e) { }
    }

    readonly property var  _mv: recorder ? recorder.mapView : null
    readonly property bool _mapReady: _mv !== null && mapImg.status === Image.Ready
    // Rotated map origins are not supported: never place the rover on one (Codex R10-5).
    readonly property bool _originOk: _mv !== null && (_mv.origin.length < 3 || Math.abs(_mv.origin[2]) < 1e-6)
    readonly property bool _poseOnMap: live !== null && live.mapPoseFresh && _mapReady && _originOk &&
                                       live.mapPose.map === _mv.name
    property string _mapError: ""
    // Gestures on the hidden outdoor map are switched off while it is covered (R10B).
    Binding { target: _root.mapItem; property: "pxlabsCovered"; value: _root.indoorActive; when: _root.mapItem !== null }
    on_PoseOnMapChanged: overlay.requestPaint()
    on_MvChanged: _mapError = ""

    // ---- indoor cover ------------------------------------------------------
    Rectangle {
        id: cover
        anchors.fill: parent
        visible: _root.indoorActive
        color: "#0B0F16"
        clip: true

        // swallow pointer input so the outdoor map underneath never pans or zooms
        MouseArea {
            anchors.fill: parent
            enabled: !_root.pipMode
            acceptedButtons: Qt.AllButtons
            property point _last
            onPressed: (m) => { _last = Qt.point(m.x, m.y) }
            onPositionChanged: (m) => {
                if (_root.view === "map") { savedMap.panBy(m.x - _last.x, m.y - _last.y) }
                _last = Qt.point(m.x, m.y)
            }
            onWheel: (w) => {
                const f = w.angleDelta.y > 0 ? 1.2 : 1 / 1.2
                if (_root.view === "map") savedMap.zoomAt(w.x, w.y, f)
                else liveCanvas.pxPerM = Math.max(5, Math.min(400, liveCanvas.pxPerM * f))
                w.accepted = true
            }
        }

        PXLABSLiveCanvas {
            id: liveCanvas
            anchors.fill: parent
            visible: _root.view === "live" || _root.pipMode
            live: _root.live
            headingUp: _root.headingUp
            pxPerM: _root.pipMode ? Math.min(width, height) / 12 : 40
        }

        // Saved map (nav2 map PNG: top row = max y, origin = bottom-left pixel)
        Item {
            id: savedMap
            anchors.fill: parent
            visible: _root.view === "map" && !_root.pipMode

            property real zoom: 2              // screen px per map pixel
            property real offX: 0              // screen position of map pixel (0,0)
            property real offY: 0
            property bool follow: true         // keep the rover centred when it is on the map
            property string _fittedFor: ""
            property bool   _userMoved: false      // drag/zoom by the operator: stop auto-fitting

            function fit() {
                const mv = _root._mv
                if (!mv || width <= 0 || height <= 0) return
                zoom = Math.max(0.05, Math.min(width / mv.width, height / mv.height) * 0.95)
                offX = (width - mv.width * zoom) / 2
                offY = (height - mv.height * zoom) / 2
                _fittedFor = mv.name + "|" + mv.sha256
                _userMoved = false
            }
            function panBy(dx, dy) { follow = false; _userMoved = true; offX += dx; offY += dy }
            function zoomAt(x, y, f) {
                _userMoved = true
                const nz = Math.max(0.05, Math.min(40, zoom * f))
                offX = x - (x - offX) * nz / zoom
                offY = y - (y - offY) * nz / zoom
                zoom = nz
                overlay.requestPaint()
            }
            // map metres -> map pixel
            function px(x) { const mv = _root._mv; return (x - mv.origin[0]) / mv.resolution }
            function py(y) { const mv = _root._mv; return mv.height - (y - mv.origin[1]) / mv.resolution }

            onZoomChanged:    overlay.requestPaint()   // Codex R10-2: repaint on every transform
            onOffXChanged:    overlay.requestPaint()
            onOffYChanged:    overlay.requestPaint()
            onVisibleChanged: overlay.requestPaint()
            // Refit on resize until the operator moves the map (first fit can run before layout).
            onWidthChanged:  if (!_userMoved) fit()
            onHeightChanged: if (!_userMoved) fit()
            Connections {
                target: _root
                function on_MvChanged() { savedMap._fittedFor = ""; savedMap.fit() }
            }

            Image {
                id: mapImg
                source: _root._mv ? _root._mv.url : ""
                smooth: false
                cache: false
                x: savedMap.offX
                y: savedMap.offY
                width:  _root._mv ? _root._mv.width  * savedMap.zoom : 0
                height: _root._mv ? _root._mv.height * savedMap.zoom : 0
                opacity: _root.cleanMap && flyClean.ready ? 0 : 1   // raw until clean is ready (Codex R11-4)
                onStatusChanged: {
                    if (status === Image.Error) {                // cache file gone (Codex R10-3)
                        const n = _root._mv ? _root._mv.name : ""
                        QGroundControl.saveGlobalSetting("pxlabs_fly_indoor_mapview", "")
                        if (_root.recorder) _root.recorder.mapView = null
                        _root._mapError = qsTr("Map file %1 is missing on this PC. Open it again in Indoor → Maps → View.").arg(n)
                    }
                    overlay.requestPaint()
                }
            }

            PXLABSCleanMap {
                id: flyClean
                visible: _root.cleanMap && _root._mapReady && ready
                mapView: _root._mapReady ? _root._mv : null
                x: mapImg.x; y: mapImg.y; width: mapImg.width; height: mapImg.height
            }

            // named places (read-only here; edit them in Indoor → Places)
            Item {
                x: savedMap.offX; y: savedMap.offY
                visible: _root._mapReady && _root._originOk
                Repeater {
                    model: _root.places && _root._mv && _root.places.mapName === _root._mv.name ? _root.places.places : []
                    delegate: PXLABSPlaceMarker {
                        place: modelData
                        mapView: _root._mv
                        pxScale: savedMap.zoom
                    }
                }
            }

            // rover + scan on the map (only with a map pose for THIS map)
            Canvas {
                id: overlay
                anchors.fill: parent
                renderStrategy: Canvas.Threaded
                Connections {
                    target: _root.live
                    function onUpdated() {
                        if (!savedMap.visible) return
                        if (savedMap.follow && _root._poseOnMap) {
                            const p = _root.live.mapPose
                            savedMap.offX = savedMap.width  / 2 - savedMap.px(p.x) * savedMap.zoom
                            savedMap.offY = savedMap.height / 2 - savedMap.py(p.y) * savedMap.zoom
                        }
                        overlay.requestPaint()
                    }
                }
                onPaint: {
                    const ctx = getContext("2d")
                    ctx.reset()
                    if (!_root._poseOnMap) return
                    const mv = _root._mv, z = savedMap.zoom, p = _root.live.mapPose
                    const rx = savedMap.offX + savedMap.px(p.x) * z
                    const ry = savedMap.offY + savedMap.py(p.y) * z
                    const k = z / mv.resolution              // screen px per metre
                    if (_root.live.fresh) {
                        ctx.fillStyle = "#FF6A4A"
                        const d = Math.max(2, k * 0.04)
                        const sc = _root.live.scan
                        for (let i = 0; i < sc.length; ++i) {
                            const q = _root.live.project(sc[i], p.yaw, false)
                            ctx.fillRect(rx + q.e * k - d / 2, ry - q.n * k - d / 2, d, d)
                        }
                    }
                    ctx.save()
                    ctx.translate(rx, ry)
                    ctx.rotate(-p.yaw + Math.PI / 2)
                    const s = Math.max(8, k * 0.25)
                    ctx.fillStyle = "#7CFFB0"
                    ctx.beginPath()
                    ctx.moveTo(0, -s); ctx.lineTo(s * 0.6, s * 0.7); ctx.lineTo(-s * 0.6, s * 0.7)
                    ctx.closePath()
                    ctx.fill()
                    ctx.restore()
                }
            }

            QGCLabel {
                anchors.centerIn: parent
                visible: !_root._mv
                horizontalAlignment: Text.AlignHCenter
                text: _root._mapError.length ? _root._mapError : qsTr("No saved map selected.\nOpen one in Indoor → Maps → View.")
                color: "#5A6A82"
            }
        }

        QGCLabel {
            anchors.centerIn: parent
            visible: liveCanvas.visible && !(_root.live && _root.live.fresh)
            horizontalAlignment: Text.AlignHCenter
            text: _root.live && _root.live.error.length ? qsTr("Live lidar: no data\n") + _root.live.error
                                                         : qsTr("Live lidar: connecting…")
            color: "#5A6A82"
        }
    }

    // ---- controls (top centre, below the toolbar) ------------------------------
    Rectangle {
        id: bar
        visible: !_root.pipMode
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        anchors.topMargin: _root.topInset + ScreenTools.defaultFontPixelHeight * 0.4
        width: row.implicitWidth + ScreenTools.defaultFontPixelWidth
        height: row.implicitHeight + ScreenTools.defaultFontPixelHeight * 0.3
        radius: ScreenTools.defaultFontPixelHeight * 0.3
        color: Qt.rgba(0.07, 0.10, 0.15, 0.85)

        RowLayout {
            id: row
            anchors.centerIn: parent
            spacing: ScreenTools.defaultFontPixelWidth * 0.5

            QGCButton {
                text: _root._modeText()
                onClicked: _root.cycleMode()
            }
            QGCButton {
                visible: _root.indoorActive
                text: qsTr("Live")
                checkable: true
                checked: _root.view === "live"
                onClicked: _root.setView("live")
            }
            QGCButton {
                visible: _root.indoorActive
                text: _root._mv ? qsTr("Map: %1").arg(_root._mv.name) : qsTr("Saved map")
                checkable: true
                checked: _root.view === "map"
                onClicked: { _root.setView("map"); if (savedMap._fittedFor === "") savedMap.fit() }
            }
            QGCButton {
                visible: _root.indoorActive && _root.view === "map" && _root._poseOnMap && !savedMap.follow
                text: qsTr("Centre rover")
                onClicked: savedMap.follow = true
            }
            QGCCheckBox {
                visible: _root.indoorActive && _root.view === "map" && _root._mv !== null
                text: qsTr("Clean")
                checked: _root.cleanMap
                onClicked: _root.setClean(checked)
            }
            QGCButton {
                visible: _root.indoorActive && _root.view === "map" && _root._mv !== null
                text: qsTr("Fit")
                onClicked: { savedMap.follow = false; savedMap.fit() }
            }
        }
    }

    // honest note: where the rover is (or is not) on the saved map
    QGCLabel {
        visible: _root.indoorActive && !_root.pipMode
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: bar.bottom
        anchors.topMargin: ScreenTools.defaultFontPixelHeight * 0.3
        font.pointSize: ScreenTools.smallFontPointSize
        color: _root.view === "map" && !_root._poseOnMap ? "#FFB020" : "#8090A8"
        text: _root.view === "live"
              ? qsTr("Live lidar around the rover · odometry (drifts) · display only")
              : !_root._mv ? ""
              : !_root._originOk ? qsTr("⚠ This map has a rotated origin: rover position not shown")
              : _root.cleanMap && flyClean.fallback.length ? flyClean.fallback
              : _root._poseOnMap ? qsTr("Rover localised on %1").arg(_root._mv.name)
              : qsTr("⚠ Rover position on this map not available (relocalisation not running) · reference picture only")
              + (_root.cleanMap && flyClean.ready ? qsTr(" · Clean = filtered, obstacles may be hidden") : "")
    }
}
