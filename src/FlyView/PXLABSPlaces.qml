/****************************************************************************
 *
 * PXLABS G-Control: named places of a saved map (one instance, MainWindow).
 *
 * The rover is the source of truth: ~/rover_data/maps/<map>.places.json on
 * ROZ-NAV2 (companion 2026-12-24, rover-map places-get / places-put, atomic,
 * put replaces the whole set). Coordinates are in the map frame of that map's
 * YAML (same frame as map-get), metres; yaw in rad (CCW from +x) or null.
 *
 * Safety of the data:
 *  - Editing is allowed only after this map's places were READ from the rover
 *    in this session, with an exact map match and a fully valid set (unique ids).
 *    A file with any bad entry is shown read-only: never overwrite it (Codex R12-1).
 *  - Every edit saves the whole set. Each save carries its own map name and
 *    snapshot; saves are serialised (one in flight, the latest snapshot next).
 *    Switching maps never drops or misroutes a pending save (Codex R12-2).
 *  - A failed save keeps the edit and offers Retry.
 *  - Places stored for another map version (sha256 differs) are flagged and keep
 *    their stored sha until the operator confirms them (acceptVersion, R12-3).
 *  - Single writer assumed: the companion has no revision check yet.
 * Display / annotation only: nothing here moves the vehicle.
 *
 ****************************************************************************/

import QtQuick

import QGroundControl
import QGroundControl.PXLABS

Item {
    id: _pl
    visible: false

    property string mapName:   ""
    property string mapSha:    ""          // sha256 of the map PNG currently open
    property var    places:    []          // [{id, name, x, y, yaw|null}]
    property bool   loaded:    false       // read from the rover for this map in this session
    property bool   writable:  false       // loaded AND the rover's set was fully valid
    property bool   loading:   false
    property bool   saving:    false
    property bool   dirty:     false       // local edits not yet confirmed by the rover
    property string storedSha: ""          // sha256 the rover's set was saved with ("" = none)
    property string updatedUtc: ""
    property string feedback:  ""
    property bool   feedbackError: false
    readonly property bool canEdit: loaded && writable && !loading && mapName.length > 0
    readonly property bool shaMismatch: loaded && storedSha.length > 0 && mapSha.length > 0 && storedSha !== mapSha
    readonly property int  maxPlaces: 200

    property var  _getReq:   null
    property var  _putReq:   null
    property var  _pending:  null          // {gen, name, sha, list}: the next snapshot to send
    property bool _acceptSha: false        // operator confirmed places for the current map version
    property bool _reloadAfterSave: false
    property string _putName: ""           // map of the save in flight
    // Edits not confirmed by the rover, kept per map across map switches (Codex R12B):
    // {mapName: {list, sha}}. Offered back with restoreUnsaved() when that map is open again.
    property var    _unsaved: ({})
    property bool   _keptNow: false          // kept in this session (asked about when G-Control closes)
    readonly property bool hasUnsaved: dirty || (_keptNow && Object.keys(_unsaved).length > 0)
    function _allUnsaved() {
        if (!dirty || !loaded || !mapName.length) return _unsaved
        const u = Object.assign({}, _unsaved); u[mapName] = { list: places, sha: storedSha }; return u
    }
    Component.onCompleted: {
        if (loadFn === null) return
        let o = null
        _written = loadFn("pxlabs_unsaved_places", "{}")        // what the file holds now
        try { o = JSON.parse(_written) } catch (e) { }
        if (!o || typeof o !== "object" || Array.isArray(o)) return
        const k = {}
        Object.keys(o).slice(-20).forEach(function(name) {
            const u = o[name]
            if (u && Array.isArray(u.list) && u.list.length <= maxPlaces && u.list.every(validPlace))
                k[name] = { list: u.list, sha: typeof u.sha === "string" ? u.sha : "" }
        })
        _unsaved = Object.assign(k, _unsaved)
    }

    // ---- copy on this PC (crash protection) ----------------------------------
    // Edits the rover has not confirmed are written to the settings within half a second and offered again
    // on the same map after a crash or restart. They are never sent by themselves.
    property var    loadFn: null             // function(key, default) -> string
    property var    saveFn: null             // function(key, value)
    readonly property string _copy: JSON.stringify(_allUnsaved())
    property string _written: "{}"
    on_CopyChanged: writeCopy.restart()
    function _writeCopy() {
        writeCopy.stop()
        if (saveFn === null || _copy === _written) return
        saveFn("pxlabs_unsaved_places", _copy); _written = _copy
    }
    Timer { id: writeCopy; interval: 400; onTriggered: _pl._writeCopy() }
    Component.onDestruction: _writeCopy()
    readonly property int unsavedCount: loaded && _unsaved[mapName] ? _unsaved[mapName].list.length : -1
    function _keepUnsaved(name, list, sha) { const u = Object.assign({}, _unsaved); u[name] = { list: list, sha: sha }; _unsaved = u }
    function _dropUnsaved(name) { if (!_unsaved[name]) return; const u = Object.assign({}, _unsaved); delete u[name]; _unsaved = u }
    function restoreUnsaved() {
        const u = _unsaved[mapName]
        if (!u || !canEdit) return
        _dropUnsaved(mapName)
        _commit(u.list, qsTr("Restoring unsaved edits…"))
    }
    property int  _gen:      0             // bumps when the map changes: late replies are ignored

    function _json(t) {
        const lines = (t || "").trim().split("\n")
        for (let i = lines.length - 1; i >= 0; --i) {
            try { const o = JSON.parse(lines[i]); if (o && typeof o === "object") return o } catch (e) { }
        }
        return null
    }
    function _say(t, err) { feedback = t; feedbackError = err === true }
    function _errText(req, errorText) {
        const o = _json(req.output)
        if (o && typeof o.error === "string" && o.error.length) return "✗ " + o.error
        const m = /exit (\d+)/.exec(errorText || "")
        const code = m ? parseInt(m[1]) : -1
        if (code === 3) return qsTr("✗ ROZ-NAV2 not reachable from the companion.")
        if (code === 4) return qsTr("✗ Companion not reachable (SSH). Outcome unknown.")
        return "✗ " + (errorText || qsTr("Places command failed"))
    }
    function validPlace(p) {
        return p && typeof p.id === "string" && p.id.length > 0 && typeof p.name === "string" &&
               p.name.trim().length > 0 && typeof p.x === "number" && isFinite(p.x) &&
               typeof p.y === "number" && isFinite(p.y) &&
               (p.yaw === null || p.yaw === undefined || (typeof p.yaw === "number" && isFinite(p.yaw)))
    }

    // Open the places of a map (call when a saved map is shown).
    function open(name, sha) {
        // Same map and same version, already read: keep. A new version re-reads (Codex R12-3).
        if (name === mapName && loaded && (sha || "") === mapSha) return
        // A pending save of the previous map is NOT dropped: it carries its own name and
        // snapshot and is still sent (Codex R12-2). Unconfirmed edits are also kept (R12B).
        if (dirty && loaded && mapName.length) { _keepUnsaved(mapName, places, storedSha); _keptNow = true }
        _gen++
        mapName = name || ""
        mapSha = sha || ""
        places = []
        loaded = false
        writable = false
        dirty = false
        storedSha = ""
        updatedUtc = ""
        _acceptSha = false
        _say("", false)
        if (mapName.length) reload()
    }

    function reload() {
        if (!mapName.length || _getReq !== null) return
        if (dirty) { _say(qsTr("Unsaved place edits: save (Retry) first."), true); return }
        // Never read while our own save for this map is queued or in flight: the read could
        // return the old set. Re-read when the save finishes.
        if ((_pending && _pending.name === mapName) || (_putReq !== null && _putName === mapName)) {
            _reloadAfterSave = true; return
        }
        const gen = _gen, name = mapName
        const req = Pxlabs.companion.mapPlacesGet(name)
        _getReq = req
        loading = true
        writable = false          // only a fully valid reply restores editing (Codex R12B)
        loaded = false
        req.succeeded.connect(function() {
            if (gen !== _pl._gen) return
            const o = _pl._json(req.output)
            if (!o || o.ok !== true || !Array.isArray(o.places) || o.map !== name) {   // exact map (R12-1)
                _pl._say(qsTr("✗ Unexpected places reply."), true); return
            }
            const good = o.places.filter(_pl.validPlace)
            const ids = {}
            let dup = false
            good.forEach(function(p) { if (ids[p.id]) dup = true; ids[p.id] = true })
            _pl.places = good.map(function(p) { return { id: p.id, name: p.name, x: p.x, y: p.y,
                                                         yaw: typeof p.yaw === "number" ? p.yaw : null } })
            _pl.storedSha = typeof o.sha256 === "string" ? o.sha256 : ""
            _pl.updatedUtc = typeof o.updated_utc === "string" ? o.updated_utc : ""
            _pl.loaded = true
            _pl.dirty = false
            // Any bad or duplicate entry: show what is valid, but READ-ONLY (a save would delete the rest).
            _pl.writable = good.length === o.places.length && !dup
            // The last save did arrive although its answer was lost: nothing to restore.
            const flat = function(l) { return JSON.stringify(l.map(function(p) { return [p.id, p.name, p.x, p.y, typeof p.yaw === "number" ? p.yaw : null] }).sort()) }
            if (_pl._unsaved[name] && flat(_pl._unsaved[name].list) === flat(_pl.places)) _pl._dropUnsaved(name)
            _pl._say(_pl.writable ? "" : qsTr("⚠ The rover's places file has invalid or duplicate entries: read-only. Fix it on the rover."),
                     !_pl.writable)
        })
        req.failed.connect(function(errorText) {
            if (gen !== _pl._gen) return
            _pl._say(_pl._errText(req, errorText) + qsTr(" Places are read-only until loaded."), true)
        })
        req.completeChanged.connect(function() {
            if (!req.complete || _pl._getReq !== req) return
            _pl._getReq = null
            _pl.loading = false
            // The map changed while this read ran: read the current map now (Codex R12-4).
            if (gen !== _pl._gen && !_pl.loaded) Qt.callLater(function() { _pl.reload() })
        })
    }

    // Operator confirms the places fit this map version: later saves stamp the current sha.
    function acceptVersion() {
        if (!canEdit || !shaMismatch) return
        _acceptSha = true
        dirty = true
        _say(qsTr("Saving: places confirmed for this map version…"), false)
        save()
    }

    function _newId() { return "p" + Date.now().toString(36) + Math.floor(Math.random() * 1e6).toString(36) }
    function _commit(list, msg) {
        places = list
        dirty = true
        _say(msg, false)
        save()
    }
    function nameTaken(n, exceptId) {
        const k = n.trim().toLowerCase()
        return places.some(function(p) { return p.id !== exceptId && p.name.trim().toLowerCase() === k })
    }
    function suggestName() {
        for (let i = 1; ; ++i) { const n = qsTr("Place %1").arg(i); if (!nameTaken(n, "")) return n }
    }

    // Returns the new id, or "" when refused (feedback says why).
    function add(name, x, y, yaw) {
        if (!canEdit) { _say(qsTr("Places not loaded from the rover yet."), true); return "" }
        if (places.length >= maxPlaces) { _say(qsTr("Too many places (max %1).").arg(maxPlaces), true); return "" }
        const n = (name || "").trim()
        if (!n.length || nameTaken(n, "")) { _say(qsTr("Give the place a new, unique name."), true); return "" }
        const p = { id: _newId(), name: n.substring(0, 40), x: x, y: y, yaw: typeof yaw === "number" ? yaw : null }
        if (!validPlace(p)) { _say(qsTr("Invalid position."), true); return "" }
        _commit(places.concat([p]), qsTr("Saving %1…").arg(p.name))
        return p.id
    }
    function _update(id, fn, msg) {
        if (!canEdit) { _say(qsTr("Places not loaded from the rover yet."), true); return false }
        let found = false
        const list = places.map(function(p) {
            if (p.id !== id) return p
            found = true
            const q = { id: p.id, name: p.name, x: p.x, y: p.y, yaw: p.yaw }
            fn(q)
            return q
        })
        if (!found) return false
        const q = list.find(function(p) { return p.id === id })
        if (!validPlace(q)) { _say(qsTr("Invalid place."), true); return false }
        _commit(list, msg)
        return true
    }
    function rename(id, name) {
        const n = (name || "").trim()
        if (!n.length || nameTaken(n, id)) { _say(qsTr("Give the place a new, unique name."), true); return false }
        return _update(id, function(q) { q.name = n.substring(0, 40) }, qsTr("Saving name…"))
    }
    function move(id, x, y)  { return _update(id, function(q) { q.x = x; q.y = y }, qsTr("Saving position…")) }
    function setYaw(id, yaw) { return _update(id, function(q) { q.yaw = typeof yaw === "number" ? yaw : null }, qsTr("Saving facing…")) }
    function remove(id) {
        if (!canEdit) return false
        const p = places.find(function(q) { return q.id === id })
        if (!p) return false
        _commit(places.filter(function(q) { return q.id !== id }), qsTr("Deleting %1…").arg(p.name))
        return true
    }

    // Queue the CURRENT map's set; the snapshot keeps its own name/version (Codex R12-2).
    function save() {
        if (!mapName.length || !loaded || !writable) return
        // Keep the stored sha on a version mismatch until the operator confirms (R12-3).
        const sha = (shaMismatch && !_acceptSha) ? storedSha : (mapSha.length ? mapSha : null)
        _pending = { gen: _gen, name: mapName, sha: sha, list: places }
        if (_putReq === null) _sendPending()
    }
    function _sendPending() {
        const job = _pending
        if (!job) return
        _pending = null
        const doc = { map: job.name, sha256: job.sha,
                      places: job.list.map(function(p) { return { id: p.id, name: p.name, x: p.x, y: p.y, yaw: p.yaw } }) }
        const req = Pxlabs.companion.mapPlacesPut(job.name, JSON.stringify(doc))
        _putName = job.name
        _putReq = req
        saving = true
        req.succeeded.connect(function() {
            const o = _pl._json(req.output)
            const current = job.gen === _pl._gen && job.name === _pl.mapName
            if (!o || o.ok !== true) {
                _pl._say(current ? qsTr("✗ Unexpected save reply. Press Retry.")
                                 : qsTr("✗ Places of %1 may NOT be saved (unexpected reply).").arg(job.name), true)
                return
            }
            if (!current) {
                _pl._dropUnsaved(job.name)
                _pl._say(qsTr("✓ Places of %1 saved on the rover.").arg(job.name), false); return
            }
            if (_pl.places === job.list && _pl._pending === null) {
                _pl.dirty = false
                _pl._dropUnsaved(job.name)
                if (job.sha !== null) _pl.storedSha = job.sha
                _pl.updatedUtc = typeof o.updated_utc === "string" ? o.updated_utc : _pl.updatedUtc
                _pl._say(qsTr("✓ Places saved on the rover (%1).").arg(job.list.length), false)
            }
        })
        req.failed.connect(function(errorText) {
            const current = job.gen === _pl._gen && job.name === _pl.mapName
            if (!current) _pl._keepUnsaved(job.name, job.list, job.sha)
            _pl._say(current ? _pl._errText(req, errorText) + qsTr(" Not saved: press Retry.")
                             : qsTr("✗ Places of %1 NOT saved (map was switched): %2").arg(job.name).arg(_pl._errText(req, errorText)), true)
        })
        req.completeChanged.connect(function() {
            if (!req.complete || _pl._putReq !== req) return
            _pl._putReq = null
            _pl.saving = _pl._pending !== null
            if (_pl._pending !== null) { Qt.callLater(function() { if (_pl._putReq === null) _pl._sendPending() }); return }
            if (_pl._reloadAfterSave) { _pl._reloadAfterSave = false; Qt.callLater(function() { _pl.reload() }) }
        })
    }

    // map frame <-> map PNG pixel (nav2: origin = bottom-left pixel, y up)
    function toPixel(mv, x, y) {
        return { px: (x - mv.origin[0]) / mv.resolution, py: mv.height - (y - mv.origin[1]) / mv.resolution }
    }
    function toMap(mv, px, py) {
        return { x: mv.origin[0] + px * mv.resolution, y: mv.origin[1] + (mv.height - py) * mv.resolution }
    }
}
