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
 * The AutoNav panel (map view) sends plans and Start / Stop / Cancel through
 * the shared controller (PXLABSNav, mainWindow.autoNav). Only Start can make
 * the rover drive, and the rover itself refuses it unless PX4 is armed AND in
 * AutoNav AND its position is good.
 *
 ****************************************************************************/

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

import QGroundControl
import QGroundControl.Controls
import QGroundControl.PXLABS

Item {
    id: _root

    property var   recorder:  null         // PXLABSMappingRecorder (MainWindow)
    property var   live:      null         // PXLABSMapLive (MainWindow)
    property var   zones:     null         // PXLABSZones (MainWindow): blocked areas, shown here, edited in Indoor
    property var   places:    null         // PXLABSPlaces (MainWindow): shown here, edited in Indoor
    property var   missions:  null         // PXLABSMissions (MainWindow): selected route shown here
    property var   nav:       null         // PXLABSNav (MainWindow): AutoNav controller
    property var   locator:   null         // PXLABSLocator (MainWindow): live position on / off
    property Item  mapItem:   null         // FlyViewMap, the area we cover
    property bool  pipMode:   false        // map shown small (picture-in-picture)
    property rect  avoid: Qt.rect(0, 0, 0, 0)       // Camera View window, same coordinates
    property real  topInset:  0            // toolbar height when the map is full window

    // ---- map mode ----------------------------------------------------------
    property string mode: QGroundControl.loadGlobalSetting("pxlabs_fly_map_mode", "auto")   // auto|indoor|outdoor
    property bool   _autoIndoor: false
    // Never over the map of a drone or boat, also not with "Indoor" picked earlier (the choice is remembered):
    // the native map carries its position, geofence, trajectory and obstacle display.
    readonly property bool _otherVehicle: _vehicle !== null && _vehicle !== undefined && _vehicle.groundRover !== true
    readonly property bool indoorActive: !_otherVehicle && (mode === "indoor" || (mode === "auto" && _autoIndoor))
    readonly property var  _vehicle: QGroundControl.multiVehicleManager.activeVehicle
    readonly property int  _gpsLock: _vehicle && _vehicle.gps && _vehicle.gps.lock ? _vehicle.gps.lock.rawValue : -1
    property double _catSinceMs: 0         // when the current fix category (fix / no fix) began
    property int    _cat:        -1        // 1 = 3D fix, 0 = no fix, -1 = unknown
    readonly property int _hysteresisMs: 5000
    on_VehicleChanged: { _cat = -1; _catSinceMs = 0; _autoIndoor = false }   // Codex R10-4
    // Any category change restarts the 5 s window at once, even between ticks (R10B).
    on_GpsLockChanged: {
        const cat = _gpsLock >= 3 ? 1 : 0
        if (_vehicle && _vehicle.groundRover === true && cat !== _cat) { _cat = cat; _catSinceMs = Date.now() }
    }

    function cycleMode() {
        mode = mode === "auto" ? "indoor" : mode === "indoor" ? "outdoor" : "auto"
        QGroundControl.saveGlobalSetting("pxlabs_fly_map_mode", mode)
    }
    function _modeText() {
        if (mode === "outdoor") return qsTr("Map: Outdoor")
        if (_otherVehicle)      return qsTr("Map: Outdoor (not a rover)")
        if (mode === "indoor")  return qsTr("Map: Indoor")
        return _autoIndoor ? qsTr("Map: Auto · Indoor (no GPS fix)") : qsTr("Map: Auto · Outdoor")
    }

    Timer {
        interval: 500; repeat: true; running: true; triggeredOnStart: true
        onTriggered: {
            // Auto applies to the GROUND ROVER only: a drone waiting for its GPS fix (or on the
            // bench) keeps the normal outdoor map (Vinoth 2026-12-24: drone flies outdoor only).
            if (!_root._vehicle || _root._vehicle.groundRover !== true) { _root._cat = -1; _root._autoIndoor = false; return }
            const now = Date.now()
            const cat = _root._gpsLock >= 3 ? 1 : 0
            if (cat !== _root._cat) { _root._cat = cat; _root._catSinceMs = now; return }
            if (now - _root._catSinceMs < _root._hysteresisMs) return      // 5 s continuous
            _root._autoIndoor = (cat === 0)
        }
    }

    // ---- view inside indoor mode -------------------------------------------
    // One view (Vinoth 2026-12-25): the saved map with the live lidar on it. The lidar alone fills the
    // view only without a saved map or while a new one is being recorded.
    readonly property bool   _recording: recorder !== null && recorder.showChip
    readonly property string view: _mv !== null && !_recording ? "map" : "live"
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
                    Array.isArray(mv.origin) && mv.origin.length >= 2 && mv.origin.every(function(v) { return typeof v === "number" && isFinite(v) }) && mv.resolution > 0 && mv.sha256 && mv.url.indexOf(mv.sha256) >= 0 && typeof mv.width === "number" && typeof mv.height === "number" &&
                    Pxlabs.fileSha256(mv.url) === String(mv.sha256).toLowerCase())     // the picture itself, not only its name
                recorder.mapView = mv
        } catch (e) { }
    }

    readonly property var  _mv: recorder ? recorder.mapView : null
    readonly property bool _mapReady: _mv !== null && mapImg.status === Image.Ready &&
                                      mapImg.implicitWidth === _mv.width && mapImg.implicitHeight === _mv.height
    // Rotated map origins are not supported: never place the rover on one (Codex R10-5).
    readonly property bool _originOk: _mv !== null && (_mv.origin.length < 3 || Math.abs(_mv.origin[2]) < 1e-6)
    // Rover on THIS map (exact version), from the live position line, else the AutoNav status.
    readonly property var _onMap: live !== null && _mv !== null ? live.onMap(_mv.name, _mv.sha256 || "", nav)
                                                                : ({ state: "none", pose: null, live: false, problem: qsTr("no position") })
    // Nothing is drawn until the rover confirms a map match: before that a pose can be metres wrong.
    readonly property var _roverPose: _onMap.pose
    readonly property bool _poseOnMap: _roverPose !== null && _mapReady && _originOk
    property string _mapError: ""

    // ---- AutoNav: Go here / Mission ------------------------------------------------
    // Goal in the map frame of the open map: {x, y, place: id|"", name}. Cleared on map change.
    property var goal: null
    property string navTab: "goto"          // goto | mission
    function setGoalAtScreen(sx, sy) {
        if (!_mapReady || !_originOk || !_mv) return
        const px = (sx - savedMap.offX) / savedMap.zoom, py = (sy - savedMap.offY) / savedMap.zoom
        if (px < 0 || py < 0 || px > _mv.width || py > _mv.height) return
        goal = { x: _mv.origin[0] + px * _mv.resolution, y: _mv.origin[1] + (_mv.height - py) * _mv.resolution,
                 place: "", name: "" }
    }
    function setGoalPlace(p) { if (p) goal = { x: p.x, y: p.y, place: p.id, name: p.name } }
    readonly property var _mission: missions ? missions.currentMission : null
    // The plan the panel is about: its key decides whether a preview / Send belongs to it.
    readonly property string _curKey: !nav || !_mv ? "" : navTab === "goto" ? nav.gotoKey(_mv.name, goal)
                                                                            : nav.missionKey(_mv.name, _mission)
    function previewNow() {
        if (!nav || !_mv) return
        if (navTab === "goto") nav.previewGoto(_mv.name, goal)
        else nav.previewMission(_mv.name, _mission, function(id) { return _root.missions.placeOf(id) })
    }
    function sendNow() {
        if (!nav || !_mv) return
        if (navTab === "goto") nav.sendGoto(_mv.name, goal)
        else nav.sendMission(_mv.name, _mission)
    }
    // Gestures on the hidden outdoor map are switched off while it is covered (R10B).
    Binding { target: _root.mapItem; property: "pxlabsCovered"; value: _root.indoorActive; when: _root.mapItem !== null }
    on_PoseOnMapChanged: overlay.requestPaint()
    on_MvChanged: { _mapError = ""; goal = null; if (nav) nav.clearPreview() }     // a goal belongs to one map
    Connections {
        target: _root.nav
        function onStatusUpdated() { if (_root._roverPose !== null && !_root._onMap.live) overlay.requestPaint() }
    }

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
            property point _down
            property bool  _dragged: false
            onPressed: (m) => { _last = Qt.point(m.x, m.y); _down = _last; _dragged = false }
            onPositionChanged: (m) => {
                if (Math.hypot(m.x - _down.x, m.y - _down.y) > 6) _dragged = true
                if (_root.view === "map") { savedMap.panBy(m.x - _last.x, m.y - _last.y) }
                _last = Qt.point(m.x, m.y)
            }
            // A click (not a drag) on the saved map drops the "Go here" goal marker.
            onClicked: (m) => { if (!_dragged && _root.view === "map" && m.button === Qt.LeftButton) _root.setGoalAtScreen(m.x, m.y) }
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
            visible: _root.view === "live"
            live: _root.live
            headingUp: _root.headingUp
            pxPerM: _root.pipMode ? Math.min(width, height) / 12 : 40
        }

        // Saved map (nav2 map PNG: top row = max y, origin = bottom-left pixel)
        Item {
            id: savedMap
            anchors.fill: parent
            visible: _root.view === "map"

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
            // Small panel: the whole map, rover and lidar on it. The operator's big view comes back afterwards.
            property var _bigView: null
            function pipChanged() {
                if (_root.pipMode) {
                    _bigView = { zoom: zoom, offX: offX, offY: offY, follow: follow, moved: _userMoved }
                    follow = false
                    fit()
                } else if (_bigView !== null) {
                    const b = _bigView
                    _bigView = null
                    follow = b.follow
                    if (b.moved) { zoom = b.zoom; offX = b.offX; offY = b.offY; _userMoved = true } else fit()
                }
            }
            Connections { target: _root; function onPipModeChanged() { savedMap.pipChanged() } }
            QGCLabel {
                visible: _root.pipMode && _root._mv !== null && !_root._poseOnMap
                anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 4 }
                z: 6
                font.pointSize: ScreenTools.smallFontPointSize
                color: "#FFB020"
                text: qsTr("Rover position not known yet")
            }
            QGCLabel {
                visible: _root.pipMode && _root._poseOnMap && _root._onMap.state === "estimated"
                anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 4 }
                z: 6
                font.pointSize: ScreenTools.smallFontPointSize
                color: "#FFB020"
                text: qsTr("Position estimated")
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
                mapView: _root.cleanMap && _root._mapReady ? _root._mv : null   // filter runs only when Clean is on
                x: mapImg.x; y: mapImg.y; width: mapImg.width; height: mapImg.height
            }

            PXLABSSafety { id: safety; mapView: _root._mapReady && _root._originOk ? _root._mv : null; zones: _root.zones; nav: _root.nav }

            // named places + selected mission route (read-only here; edit them in Indoor)
            Item {
                x: savedMap.offX; y: savedMap.offY
                visible: _root._mapReady && _root._originOk
                width: _root._mv ? _root._mv.width * savedMap.zoom : 0
                height: _root._mv ? _root._mv.height * savedMap.zoom : 0
                PXLABSZoneCanvas {
                    anchors.fill: parent
                    visible: _root.zones !== null
                    mapView: _root._mv
                    zones: _root.zones
                    pxScale: savedMap.zoom
                }
                PXLABSRouteCanvas {
                    anchors.fill: parent
                    mapView: _root._mv
                    missions: _root.missions
                    mission: _root.missions ? _root.missions.currentMission : null
                    pxScale: savedMap.zoom
                }
                Repeater {
                    model: _root.places && _root._mv && _root.places.mapName === _root._mv.name ? _root.places.places : []
                    delegate: PXLABSPlaceMarker {
                        place: modelData
                        mapView: _root._mv
                        pxScale: savedMap.zoom
                        warn: { safety.ready; safety.pad; safety._polys; safety._gone; return safety.placeProblem(modelData.x, modelData.y) }
                    }
                }
            }

            // AutoNav planned path (preview), map frame -> screen
            Canvas {
                id: pathCanvas
                anchors.fill: parent
                visible: _root._mapReady && _root._originOk
                readonly property var pv: _root.nav ? _root.nav.preview : null
                readonly property string curKey: _root._curKey
                onPvChanged: requestPaint()
                onCurKeyChanged: requestPaint()
                Connections {
                    target: savedMap
                    function onZoomChanged() { pathCanvas.requestPaint() }
                    function onOffXChanged() { pathCanvas.requestPaint() }
                    function onOffYChanged() { pathCanvas.requestPaint() }
                }
                onPaint: {
                    const ctx = getContext("2d")
                    ctx.reset()
                    const p0 = pathCanvas.pv, mv = _root._mv
                    if (!p0 || !mv || p0.map !== mv.name || !p0.legs) return
                    const cur = p0.key === pathCanvas.curKey
                    ctx.lineWidth = 3
                    ctx.strokeStyle = cur ? (p0.ok ? "#3AB0FF" : "#FF9040") : "#56657A"
                    p0.legs.forEach(function(leg) {
                        if (!leg || leg.length < 1) return
                        ctx.beginPath()
                        for (let i = 0; i < leg.length; ++i) {
                            const X = savedMap.offX + savedMap.px(leg[i][0]) * savedMap.zoom
                            const Y = savedMap.offY + savedMap.py(leg[i][1]) * savedMap.zoom
                            if (i === 0) ctx.moveTo(X, Y); else ctx.lineTo(X, Y)
                        }
                        ctx.stroke()
                    })
                }
            }

            // "Go here" goal marker
            Item {
                visible: _root.goal !== null && _root._mapReady
                x: _root.goal && _root._mv ? savedMap.offX + savedMap.px(_root.goal.x) * savedMap.zoom : 0
                y: _root.goal && _root._mv ? savedMap.offY + savedMap.py(_root.goal.y) * savedMap.zoom : 0
                z: 5
                Rectangle { width: 26; height: 26; radius: 13; x: -13; y: -13; color: "transparent"; border.color: "#3AB0FF"; border.width: 3 }
                Rectangle { width: 2; height: 34; x: -1; y: -17; color: "#3AB0FF" }
                Rectangle { width: 34; height: 2; x: -17; y: -1; color: "#3AB0FF" }
            }

            // rover + scan on the map (only with a map pose for THIS map)
            Canvas {
                id: overlay
                anchors.fill: parent
                property var safe: null          // last result of the safety line
                function look() { safe = _root._poseOnMap && _root._onMap.state === "matched" ? safety.check(_root._roverPose, _root.live.scanPoints()) : null }
                Connections { target: safety; function onReadyChanged() { overlay.look(); overlay.requestPaint() } }
                renderStrategy: Canvas.Threaded
                Connections {
                    target: _root.live
                    function onUpdated() {
                        if (!savedMap.visible) return
                        if (savedMap.follow && _root._poseOnMap) {
                            const p = _root._roverPose
                            savedMap.offX = savedMap.width  / 2 - savedMap.px(p.x) * savedMap.zoom
                            savedMap.offY = savedMap.height / 2 - savedMap.py(p.y) * savedMap.zoom
                        }
                        overlay.look()
                        overlay.requestPaint()
                    }
                }
                onPaint: {
                    const ctx = getContext("2d")
                    ctx.reset()
                    if (!_root._poseOnMap) return
                    const mv = _root._mv, z = savedMap.zoom, p = _root._roverPose
                    const rx = savedMap.offX + savedMap.px(p.x) * z
                    const ry = savedMap.offY + savedMap.py(p.y) * z
                    const k = z / mv.resolution              // screen px per metre
                    if (_root._onMap.live && _root.live.fresh) {
                        ctx.fillStyle = _root._onMap.state === "matched" ? "#FF6A4A" : "#8090A0"
                        const d = Math.max(2, k * 0.04)
                        const sc = _root.live.scan
                        for (let i = 0; i < sc.length; ++i) {
                            const q = _root.live.project(sc[i], p.yaw, false)
                            ctx.fillRect(rx + q.e * k - d / 2, ry - q.n * k - d / 2, d, d)
                        }
                    }
                    if (safe) {                                 // what is inside the line
                        ctx.fillStyle = "#FF2020"
                        const h = Math.max(4, k * mv.resolution)
                        safe.hits.forEach(function(q) { ctx.fillRect(savedMap.offX + savedMap.px(q[0]) * z - h / 2, savedMap.offY + savedMap.py(q[1]) * z - h / 2, h, h) })
                    }
                    ctx.save()
                    ctx.translate(rx, ry)
                    ctx.rotate(-p.yaw + Math.PI / 2)
                    _root.live.drawRover(ctx, k, _root._onMap.state === "matched", safe !== null)   // true size; grey = estimated
                    if (safe) safety.drawLine(ctx, k, safe)
                    ctx.restore()
                }
            }

            Rectangle {                         // what the red side means and what to do
                visible: safeText.text.length > 0 && !_root.pipMode
                anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: ScreenTools.defaultFontPixelHeight * 2 }
                width: safeText.implicitWidth + ScreenTools.defaultFontPixelWidth * 2; height: safeText.implicitHeight + ScreenTools.defaultFontPixelHeight * 0.5
                z: 6; radius: 4; color: "#E0121A26"; border.color: "#FF4040"
                QGCLabel {
                    id: safeText
                    anchors.centerIn: parent
                    font.pointSize: ScreenTools.smallFontPointSize; color: "#FFB0B0"
                    text: overlay.safe ? safety.hint(overlay.safe) : ""
                }
            }

            PXLABSPlaceRover {
                anchors.fill: parent
                z: 7
                visible: _root._mapReady && !_root.pipMode && _root.locator !== null && _root.locator.wanted
                locator: _root.locator; live: _root.live; mapView: _root._mv; originOk: _root._originOk
                ox: savedMap.offX; oy: savedMap.offY; pxScale: savedMap.zoom
            }

            // Position on the map not known: the live lidar cannot be placed on it, so it is shown beside it.
            Rectangle {
                visible: !_root._onMap.live && !_root.pipMode && _root.live !== null && _root.live.fresh
                anchors { right: parent.right; bottom: parent.bottom; margins: ScreenTools.defaultFontPixelWidth * 14 }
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
                    text: qsTr("Lidar now · place on the map not known yet")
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
            QGCLabel {
                visible: _root.indoorActive
                text: _root.view === "map" ? _root._mv.name : _root._recording ? qsTr("Live lidar (recording)") : qsTr("Live lidar (no map open)")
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
            QGCButton {
                visible: _root.indoorActive && _root.locator !== null && _root.locator.wanted
                enabled: visible && _root.locator.canPress
                text: _root.locator ? _root.locator.buttonText : ""
                onClicked: _root.locator.press()
            }
            QGCButton {
                visible: _root.indoorActive && _root.view === "map" && _root.locator !== null && _root.locator.offerUseMap
                enabled: visible && _root.locator.canUseMap && !_root._recording
                text: qsTr("Switch rover to this map")
                onClicked: QGroundControl.showMessageDialog(_root, qsTr("Change the rover's map"), _root.locator.useMapQuestion,
                                                            Dialog.Yes | Dialog.No, function() { _root.locator.useMap() })
            }
            Repeater {                      // two saved maps fit this place: the operator picks
                model: _root.indoorActive && _root.locator !== null && _root.locator.wanted ? _root.locator.choices : []
                delegate: QGCButton { text: modelData; onClicked: _root.locator.choose(modelData) }
            }
        }
    }

    // ---- AutoNav panel (map view) ----------------------------------------------------
    // Go here (click the map or pick a place) or Mission; Preview -> Send -> (arm, AutoNav) -> slide Start.
    // Stop keeps the plan (Start = continue); Cancel drops it. Never resumes by itself.
    Rectangle {
        id: goPanel
        visible: _root.indoorActive && !_root.pipMode && _root.view === "map" && _root._mapReady && _root.nav !== null
        width: ScreenTools.defaultFontPixelWidth * 38
        // Movable by its title; the place and the small form are remembered. Always kept inside the window.
        property real px: parseFloat(QGroundControl.loadGlobalSetting("pxlabs_autonav_x", "-1"))      // 0..1 of the free width
        property real py: parseFloat(QGroundControl.loadGlobalSetting("pxlabs_autonav_y", "-1"))
        property bool small: QGroundControl.loadGlobalSetting("pxlabs_autonav_small", "0") === "1"
        readonly property real freeW: Math.max(1, _root.width - width)
        readonly property real freeH: Math.max(1, _root.height - height)
        x: spot.x
        y: spot.y
        // The chosen place, but never under the Camera View window: below it, else above it, else beside it.
        readonly property point spot: {
            const X = px >= 0 && px <= 1 ? px * freeW : Math.min(freeW, ScreenTools.defaultFontPixelWidth * 8)
            const Y = py >= 0 && py <= 1 ? py * freeH : freeH / 2
            const a = _root.avoid, g = ScreenTools.defaultFontPixelHeight * 0.4
            if (a.width <= 0 || X >= a.x + a.width || X + width <= a.x || Y >= a.y + a.height || Y + height <= a.y) return Qt.point(X, Y)
            if (a.y + a.height + g <= freeH) return Qt.point(X, a.y + a.height + g)
            if (a.y - g - height >= _root.topInset) return Qt.point(X, a.y - g - height)
            if (a.x + a.width + g <= freeW) return Qt.point(a.x + a.width + g, Y)
            return a.x - g - width >= 0 ? Qt.point(a.x - g - width, Y) : Qt.point(X, Y)
        }
        height: goCol.implicitHeight + ScreenTools.defaultFontPixelHeight * 0.8
        radius: ScreenTools.defaultFontPixelHeight * 0.3
        color: Qt.rgba(0.07, 0.10, 0.15, 0.92)
        border.color: _root.nav && _root.nav.driving ? "#2E9E5B" : "#1E2A3C"
        border.width: _root.nav && _root.nav.driving ? 2 : 1

        readonly property var  nv: _root.nav
        readonly property var  sendWhy:  nv ? nv.sendBlockers(_root._curKey, _root.navTab) : []
        readonly property var  startWhy: nv ? nv.startBlockers() : []
        readonly property bool wrongMap: nv !== null && nv.fresh && typeof nv.status.map === "string" && nv.status.map.length > 0 &&
                                         _root._mv !== null && nv.status.map !== _root._mv.name
        readonly property bool work: !small && !wrongMap         // goal, preview, send, start
        // The one thing to do next first; the full list only when nothing bigger is in the way.
        readonly property string whyText: wrongMap && _root.locator && _root.locator.searchesOther && !_root.locator.otherMap
              ? qsTr("The rover is still looking for its place, on the map %1. To use %2, press \"Switch rover to this map\" above the map.").arg(_root.locator.roverMap).arg(_root._mv.name)
              : wrongMap && _root.locator && _root.locator.otherMap
              ? qsTr("You see the map %1, but the rover is on %2. Choose one of the two buttons above the map.").arg(_root._mv.name).arg(nv.status.map)
              : wrongMap ? qsTr("You see the map %1, but the rover is on %2.").arg(_root._mv.name).arg(nv.status.map)
              : nv && nv.fresh && nv.status.setup_problem === "display_only" ? qsTr("Self-driving is locked on the rover until the stop test has passed. You see only the position.")
              : qsTr("Start not available:") + "\n• " + startWhy.join("\n• ")
        readonly property bool sentThis: nv !== null && nv.sentKey === _root._curKey && _root._curKey !== "" && nv.planLoaded

        ColumnLayout {
            id: goCol
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: ScreenTools.defaultFontPixelWidth }
            spacing: ScreenTools.defaultFontPixelHeight * 0.3

            RowLayout {
                Layout.fillWidth: true
                QGCLabel {
                    text: "⠿ " + qsTr("AutoNav"); font.bold: true; Layout.fillWidth: true
                    MouseArea {                     // drag the title = move the window
                        anchors { fill: parent; margins: -ScreenTools.defaultFontPixelHeight * 0.5 }
                        cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                        property point from
                        onPressed: (m) => { from = Qt.point(m.x, m.y) }
                        onPositionChanged: (m) => {
                            if (!pressed) return
                            const p = mapToItem(_root, m.x - from.x, m.y - from.y), o = mapToItem(goPanel, 0, 0)
                            goPanel.px = Math.max(0, Math.min(1, (p.x - o.x) / goPanel.freeW))
                            goPanel.py = Math.max(0, Math.min(1, (p.y - o.y) / goPanel.freeH))
                        }
                        onReleased: {
                            QGroundControl.saveGlobalSetting("pxlabs_autonav_x", goPanel.px.toFixed(4))
                            QGroundControl.saveGlobalSetting("pxlabs_autonav_y", goPanel.py.toFixed(4))
                        }
                    }
                }
                QGCButton {
                    text: goPanel.small ? qsTr("Open") : "–"
                    onClicked: { goPanel.small = !goPanel.small; QGroundControl.saveGlobalSetting("pxlabs_autonav_small", goPanel.small ? "1" : "0") }
                }
                QGCButton {
                    visible: !goPanel.small
                    text: qsTr("Go here"); checkable: true; checked: _root.navTab === "goto"
                    onClicked: _root.navTab = "goto"
                }
                QGCButton {
                    visible: !goPanel.small
                    text: qsTr("Mission"); checkable: true; checked: _root.navTab === "mission"
                    onClicked: _root.navTab = "mission"
                }
            }

            // Where the mission drives: the operator's choice (Vinoth 2026-12-25), never automatic and
            // independent of the map DISPLAY button. Outdoor stays off until the companion supports it.
            RowLayout {
                visible: !goPanel.small
                Layout.fillWidth: true
                QGCLabel { text: qsTr("Drive:"); font.pointSize: ScreenTools.smallFontPointSize; color: "#C0C8D8" }
                QGCButton { text: qsTr("Indoor (saved map)"); checkable: true; checked: true; onClicked: checked = true }
                QGCButton { text: qsTr("Outdoor: not yet"); enabled: false }
            }

            // rover status (nav-status keep-alive stream)
            QGCLabel {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                font.pointSize: ScreenTools.smallFontPointSize
                text: qsTr("Rover: ") + goPanel.nv.statusLine()
                color: goPanel.nv.motionUnknown || goPanel.nv.unresolvedStopSeq !== null ? "#FF9090"
                     : !goPanel.nv.fresh ? "#8090A8"
                     : goPanel.nv.driving ? "#7CFFB0"
                     : (goPanel.nv.navState === "stopped" || goPanel.nv.navState === "holding" ||
                        goPanel.nv.navState === "waiting_position" || goPanel.nv.navState === "aborted") ? "#FFC060"
                     : "#C0C8D8"
            }

            // ---- Go here
            QGCLabel {
                visible: goPanel.work && _root.navTab === "goto"
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                font.pointSize: ScreenTools.smallFontPointSize
                color: "#C0C8D8"
                text: _root.goal === null ? qsTr("Click the map, or pick a place:")
                    : (_root.goal.name.length ? _root.goal.name + " · " : "")
                      + qsTr("x %1  y %2 m").arg(_root.goal.x.toFixed(2)).arg(_root.goal.y.toFixed(2)) + (warn.length ? "\n⚠ " + warn : "")
                readonly property string warn: { safety.ready; safety.pad; safety._polys; safety._gone
                                                 return _root.goal ? safety.placeProblem(_root.goal.x, _root.goal.y) : "" }
            }
            QGCComboBox {
                id: goPlace
                visible: goPanel.work && _root.navTab === "goto"
                Layout.fillWidth: true
                readonly property var list: _root.places && _root._mv && _root.places.mapName === _root._mv.name ? _root.places.places : []
                model: [qsTr("Pick a place…")].concat(list.map(function(p) { return p.name }))
                onActivated: (i) => { if (i > 0) _root.setGoalPlace(list[i - 1]); currentIndex = 0 }
            }

            // ---- Mission
            QGCComboBox {
                visible: goPanel.work && _root.navTab === "mission"
                Layout.fillWidth: true
                readonly property var ms: _root.missions
                model: ms && ms.missions.length ? ms.missions.map(function(m) { return m.name }) : [qsTr("No missions: make one in Indoor → Mission")]
                currentIndex: ms && ms.missions.length ? Math.max(0, ms.missions.findIndex(function(m) { return m.id === ms.current })) : 0
                onActivated: (i) => { if (ms && ms.missions.length) ms.current = ms.missions[i].id }
            }
            QGCLabel {
                visible: goPanel.work && _root.navTab === "mission" && _root._mission !== null
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                font.pointSize: ScreenTools.smallFontPointSize
                readonly property var probs: _root.missions && _root._mission ? _root.missions.check(_root._mission) : []
                color: probs.length ? "#FFC060" : "#C0C8D8"
                text: _root._mission ? qsTr("%1 steps").arg(_root._mission.steps.length) +
                      (probs.length ? "\n⚠ " + probs.join("\n⚠ ") : "") : ""
            }

            RowLayout {
                visible: goPanel.work
                Layout.fillWidth: true
                QGCButton {
                    Layout.fillWidth: true
                    text: goPanel.nv.previewing ? qsTr("Planning…") : qsTr("Preview path")
                    enabled: !goPanel.nv.previewing && _root._curKey !== "" &&
                             (_root.navTab === "goto" || (_root._mission !== null && _root._mission.steps.length > 0))
                    onClicked: _root.previewNow()
                }
                QGCButton {
                    visible: _root.navTab === "goto"
                    text: qsTr("Clear")
                    enabled: _root.goal !== null
                    onClicked: { _root.goal = null; _root.nav.clearPreview() }
                }
            }
            QGCButton {
                visible: goPanel.work
                Layout.fillWidth: true
                text: goPanel.sentThis ? qsTr("✓ Sent: send again") : qsTr("Send to rover")
                enabled: goPanel.sendWhy.length === 0
                onClicked: _root.sendNow()
            }
            QGCLabel {
                visible: goPanel.work && goPanel.sendWhy.length > 0 && _root._curKey !== ""
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                font.pointSize: ScreenTools.smallFontPointSize
                color: "#8090A8"
                text: qsTr("Send: ") + goPanel.sendWhy.join(" · ")
            }

            // The operator's word "Terra is on the floor": once for each loaded plan, never remembered, own question.
            QGCLabel {
                visible: goPanel.nv !== null && goPanel.nv.bridgeText.length > 0 && (goPanel.work || goPanel.nv.bridgeFault)
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                font.pointSize: ScreenTools.smallFontPointSize
                color: goPanel.nv && goPanel.nv.bridgeFault ? "#FF9090" : goPanel.nv && goPanel.nv.bridgeReady ? "#7CFFB0" : "#FFC060"
                text: goPanel.nv ? goPanel.nv.bridgeText : ""
            }
            ColumnLayout {
                id: floorAsk
                Layout.fillWidth: true
                visible: goPanel.work && plan.length > 0
                readonly property string plan: goPanel.nv ? goPanel.nv.floorPlan : ""
                property string asked: ""                    // plan on the screen when the question was opened
                onPlanChanged: asked = ""
                onVisibleChanged: asked = ""
                QGCButton {
                    visible: floorAsk.asked === ""
                    Layout.fillWidth: true
                    text: goPanel.nv && goPanel.nv.confirmingFloor ? qsTr("Asking the rover…") : qsTr("Terra is on the floor")
                    enabled: goPanel.nv !== null && !goPanel.nv.confirmingFloor && !goPanel.nv.stopping
                    onClicked: floorAsk.asked = floorAsk.plan
                }
                QGCLabel {
                    visible: floorAsk.asked !== ""
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    color: "#FFC060"
                    text: qsTr("All wheels on the ground? With a wheel in the air the motors can swing.")
                }
                RowLayout {
                    visible: floorAsk.asked !== ""
                    Layout.fillWidth: true
                    QGCButton { Layout.fillWidth: true; text: qsTr("No"); onClicked: floorAsk.asked = "" }
                    QGCButton {
                        Layout.fillWidth: true
                        text: qsTr("Yes, all on the ground")
                        onClicked: { const p = floorAsk.asked; floorAsk.asked = ""; goPanel.nv.confirmFloor(p) }
                    }
                }
            }

            // Start: the ONLY control that makes the rover drive. Slide the knob to the right end.
            // The rover plan + stop counter are captured when the slide BEGINS; if either changes
            // during the slide, it is cancelled and nothing is sent (Codex R14B-4).
            Rectangle {
                id: startSlide
                Layout.fillWidth: true
                Layout.preferredHeight: ScreenTools.defaultFontPixelHeight * 2.4
                visible: goPanel.work && goPanel.startWhy.length === 0
                radius: height / 2
                color: "#163024"
                border.color: "#2E9E5B"
                property var snap: null
                readonly property var guard: goPanel.nv.startGuard()
                readonly property string guardKey: guard ? guard.plan_id + "|" + guard.stop_seq + "|" + guard.epoch : ""
                function cancelSlide() { snap = null; slideMa.active = false; knob.x = 3 }
                onGuardKeyChanged: if (snap !== null) cancelSlide()
                onVisibleChanged: cancelSlide()
                QGCLabel {
                    anchors.centerIn: parent
                    anchors.horizontalCenterOffset: knob.width / 2
                    font.bold: true
                    color: "#BFF5D2"
                    // Names the plan the ROVER holds (what Start runs), not the panel selection (Codex R14-4).
                    text: goPanel.nv.navState === "running" ? qsTr("Slide ▶ NEW goal %1").arg(goPanel.nv.roverPlanName)
                        : goPanel.nv.resumable && !goPanel.nv.newPlanOverJob
                          ? qsTr("Slide ▶ CONTINUE %1 (step %2)").arg(goPanel.nv.roverPlanName).arg(goPanel.nv.job ? (goPanel.nv.job.step || 0) + 1 : 1)
                        : qsTr("Slide ▶ START %1").arg(goPanel.nv.roverPlanName)
                }
                Rectangle {
                    id: knob
                    x: 3; y: 3
                    width: parent.height - 6; height: width; radius: width / 2
                    color: slideMa.active ? "#7CFFB0" : "#2E9E5B"
                    QGCLabel { anchors.centerIn: parent; text: "▶"; color: "#0B0F16"; font.bold: true }
                }
                MouseArea {
                    id: slideMa
                    anchors.fill: parent
                    property bool active: false
                    property real grab: 0
                    readonly property real endX: startSlide.width - knob.width - 3
                    onPressed: (m) => {
                        active = m.x >= knob.x - 4 && m.x <= knob.x + knob.width + 4
                        if (active) { startSlide.snap = startSlide.guard; grab = m.x - knob.x }
                        if (!startSlide.snap) active = false
                    }
                    onPositionChanged: (m) => { if (active) knob.x = Math.max(3, Math.min(endX, m.x - grab)) }
                    onReleased: {
                        const go = active && startSlide.snap !== null && knob.x >= endX - 2
                        const snap = startSlide.snap
                        startSlide.cancelSlide()
                        if (go) _root.nav.start(snap)
                    }
                    onCanceled: startSlide.cancelSlide()
                }
            }
            QGCLabel {
                visible: goPanel.work && goPanel.startWhy.length === 0 && _root._curKey !== "" &&
                         (goPanel.nv.sentKey !== _root._curKey || startSlide.guard === null || goPanel.nv.sentPlanId !== startSlide.guard.plan_id)
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                font.pointSize: ScreenTools.smallFontPointSize
                color: "#FFC060"
                text: qsTr("⚠ Start runs the plan on the rover (%1), not the selection above. Send the selection first to change it.")
                      .arg(goPanel.nv.roverPlanName.length ? goPanel.nv.roverPlanName : qsTr("unnamed"))
            }
            QGCLabel {
                visible: !goPanel.small && goPanel.startWhy.length > 0
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                font.pointSize: ScreenTools.smallFontPointSize
                color: "#FFC060"
                text: goPanel.whyText
            }

            RowLayout {
                Layout.fillWidth: true
                // Stop: always available, idempotent. Plan kept.
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: ScreenTools.defaultFontPixelHeight * 2.4
                    radius: ScreenTools.defaultFontPixelHeight * 0.3
                    color: !_root.nav.wanted ? "#4A4A4A" : stopMa.pressed ? "#8E1B1B" : "#C62828"
                    QGCLabel { anchors.centerIn: parent; text: _root.nav.stopping ? qsTr("■ STOP (sent)") : qsTr("■ STOP"); font.bold: true; color: "white" }
                    MouseArea {
                        id: stopMa
                        anchors.fill: parent
                        enabled: _root.nav.wanted
                        onClicked: _root.nav.stop()
                    }
                }
                QGCButton {
                    text: qsTr("Cancel plan")
                    enabled: _root.nav.wanted
                    onClicked: _root.nav.cancel()
                }
            }

            QGCLabel {
                visible: goPanel.nv.feedback.length > 0
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                font.pointSize: ScreenTools.smallFontPointSize
                color: goPanel.nv.feedbackError ? "#FF9090" : "#7CFFB0"
                text: goPanel.nv.feedback
            }
            QGCLabel {
                visible: !goPanel.small
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                font.pointSize: ScreenTools.smallFontPointSize
                color: "#8090A8"
                text: qsTr("Stop by hand: RC kill switch, or RC to MANUAL with the sticks in the middle. Hold does NOT stop the rover without GPS.")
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
        color: _root.view === "map" && _root._onMap.state !== "matched" ? "#FFB020" : "#8090A8"
        // Base message first, then the draft-route warning in EVERY map case (Codex R13B).
        readonly property string _base: _root.view === "live"
              ? qsTr("Live lidar around the rover · odometry (drifts) · display only")
                + (_root.locator && _root.locator.wanted && _root.locator.statusText(null) ? " · " + _root.locator.statusText(null) : "")
              : !_root._mv ? ""
              : !_root._originOk ? qsTr("⚠ This map has a rotated origin: rover position not shown")
              : _root.cleanMap && flyClean.fallback.length ? flyClean.fallback
              : (_root._poseOnMap ? (_root._onMap.state === "matched" ? qsTr("✓ Rover position matches %1").arg(_root._mv.name)
                                        : qsTr("⚠ Position estimated from the wheels, last map match %1 s ago")
                                              .arg(_root.live.position && _root.live.position.fixAge >= 0 ? _root.live.position.fixAge.toFixed(0) : "?"))
                 : qsTr("⚠ Rover not shown: %1 · reference picture only")
                       .arg((_root.locator && _root.locator.wanted ? _root.locator.statusText(_root._onMap) : "")
                            || _root._onMap.problem || qsTr("no position")))
                + (_root.cleanMap && flyClean.ready ? qsTr(" · Clean = filtered, obstacles may be hidden") : "")
        text: (_root.view === "map" && _root._mv && _root.zones && _root.zones.notShown
               ? (_root.zones.loading ? qsTr("Reading the blocked areas… · ") : qsTr("⚠ BLOCKED AREAS NOT SHOWN: not read yet · ")) : "")
              + _base + (_root.view === "map" && _root._mv && _root.missions && _root.missions.currentMission
                       ? qsTr(" · Route %1 (straight lines = order only)").arg(_root.missions.currentMission.name) : "")
    }
}
