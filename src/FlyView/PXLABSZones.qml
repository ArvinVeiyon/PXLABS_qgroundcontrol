/****************************************************************************
 *
 * PXLABS G-Control: blocked areas (glass, drop-offs, no-go) of a saved map.
 *
 * rover-map zones-get / zones-put <map> (companion contract 2026-12-25, final):
 *   get: "sha256" = present picture, "zones_sha256" / "other_image" = the picture they were drawn on.
 *   {"sha256", "zones": [{"id", "name", "polygon": [[x, y], ...]}], "no_glass": bool}
 * Polygon in map metres, 3-50 points, open (last point not equal to the first), not
 * self-crossing. An empty list needs no_glass = true. Put replaces the whole set.
 *
 * Safety of the data (same rules as PXLABSPlaces):
 *  - Editing only after a complete, valid read of exactly this map in this session.
 *  - Nothing is saved by itself: the operator presses Save, and sees "not saved" until
 *    the rover has confirmed. A lost reply counts as NOT saved.
 *  - A set drawn on another version of the map (sha256) is shown but must be confirmed.
 *  - Edits not saved are kept per map when another map is opened.
 * "cleared": [{id, name, polygon}] = "obstacle removed": saved-map obstacles in it no longer count (contract 2026-12-25).
 *   Only a rover that returns the key gets it back; blocked areas and the live sensors always win.
 * The zones are a rule for the rover's planner. Drawing them here moves nothing.
 *
 ****************************************************************************/

import QtQuick

import QGroundControl
import QGroundControl.PXLABS

Item {
    id: _z
    visible: false

    property string mapName: ""
    property string mapSha:  ""
    property var    zones:   []              // [{id, name, polygon: [[x, y], ...]}]
    property var    cleared: []              // same form: the operator saw that the object is gone
    property bool   clearedSupported: false  // the rover returned "cleared"
    property string draftKind: "zone"        // what is being drawn: "zone" | "cleared"
    readonly property int  maxCleared: 10
    readonly property real maxClearedArea: 1.0
    readonly property var  all: zones.map(function(z) { return { id: z.id, name: z.name, polygon: z.polygon, kind: "zone" } })
        .concat(cleared.map(function(z) { return { id: z.id, name: z.name, polygon: z.polygon, kind: "cleared" } }))
    property var    bounds:  null            // {x0, y0, x1, y1} of the map picture, metres; null = unknown
    property bool   noGlass: false           // operator: "no glass or drop-off in this place"
    property string zonesId: ""              // the rover's name for exactly the saved set shown; "" = not reported
    property bool   loaded:  false           // valid set of this map read in this session
    property bool   loading: false
    property bool   saving:  false
    property bool   dirty:   false
    property bool   otherImage: false        // the areas were drawn on another picture of this map: a draft only
    property string feedback: ""
    property bool   feedbackError: false
    property string badZone: ""              // id the rover refused
    property var    draft:   null            // points of the area being drawn, or null
    readonly property int  maxPoints: 50
    readonly property int  maxZones:  50
    readonly property bool canEdit: loaded && !loading && !saving && mapSha.length > 0
    readonly property bool shaMismatch: loaded && otherImage
    readonly property bool canSave: canEdit && draft === null && (dirty || shaMismatch) && (zones.length > 0 || noGlass)

    property var _req:  null
    property int _gen:  0
    property var _kept: ({})                 // unsaved edits per map + version

    function _say(t, bad) { feedback = t; feedbackError = bad === true }
    function _json(t) {
        const l = (t || "").trim().split("\n")
        for (let i = l.length - 1; i >= 0; --i) { try { const o = JSON.parse(l[i]); if (o && typeof o === "object") return o } catch (e) { } }
        return null
    }
    function _num(v) { return typeof v === "number" && isFinite(v) && Math.abs(v) < 100000 }

    // ---- geometry ----------------------------------------------------------
    function _side(a, b, c) { return (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0]) }
    function _on(a, b, c) { return Math.min(a[0], b[0]) <= c[0] && c[0] <= Math.max(a[0], b[0]) && Math.min(a[1], b[1]) <= c[1] && c[1] <= Math.max(a[1], b[1]) }
    function _cross(a, b, c, d) {
        const s1 = _side(a, b, c), s2 = _side(a, b, d), s3 = _side(c, d, a), s4 = _side(c, d, b)
        if (((s1 > 0 && s2 < 0) || (s1 < 0 && s2 > 0)) && ((s3 > 0 && s4 < 0) || (s3 < 0 && s4 > 0))) return true
        return (s1 === 0 && _on(a, b, c)) || (s2 === 0 && _on(a, b, d)) || (s3 === 0 && _on(c, d, a)) || (s4 === 0 && _on(c, d, b))
    }
    // Why this polygon cannot be used; "" = fine.
    function polygonProblem(p) {
        if (!Array.isArray(p) || p.length < 3) return qsTr("An area needs at least 3 corners.")
        if (p.length > maxPoints) return qsTr("An area can have at most %1 corners.").arg(maxPoints)
        const n = p.length
        let area = 0
        for (let i = 0; i < n; ++i) {
            if (!Array.isArray(p[i]) || p[i].length !== 2 || !_num(p[i][0]) || !_num(p[i][1])) return qsTr("Invalid corner.")
            const q = p[(i + 1) % n]
            if (Array.isArray(q) && p[i][0] === q[0] && p[i][1] === q[1]) return qsTr("Two corners are at the same place.")
            if (Array.isArray(q)) area += p[i][0] * q[1] - q[0] * p[i][1]
        }
        for (let i = 0; i < n; ++i) for (let j = i + 2; j < n; ++j) {
            if (i === 0 && j === n - 1) continue                  // neighbours share a corner
            if (_cross(p[i], p[i + 1], p[j], p[(j + 1) % n])) return qsTr("The lines cross each other: draw the corners in order around the area.")
        }
        if (Math.abs(area) / 2 < 0.0025) return qsTr("The area is too small.")
        return ""
    }
    function _validZone(z) {
        return z && typeof z.id === "string" && z.id.length > 0 && typeof z.name === "string" && polygonProblem(z.polygon) === ""
    }

    function _areaOf(p) { let a = 0; p.forEach(function(c, i) { const q = p[(i + 1) % p.length]; a += c[0] * q[1] - q[0] * c[1] }); return Math.abs(a) / 2 }
    function _problem(p, kind) {
        const why = polygonProblem(p)
        return why !== "" ? why : kind === "cleared" && _areaOf(p) > maxClearedArea + 1e-6
             ? qsTr("Too large: mark only the spot where the object stood (at most %1 m²).").arg(maxClearedArea) : ""
    }
    function _validCleared(z) { return _validZone(z) && _problem(z.polygon, "cleared") === "" }

    // ---- open / read -------------------------------------------------------
    function _key() { return mapName + "|" + mapSha }
    function open(name, sha) {
        if (name === mapName && (sha || "") === mapSha && loaded) return
        const d = draft !== null && draft.length > 0 ? draft : null
        if (loaded && (dirty || d !== null)) {
            _kept = _allUnsaved()
            _keptNow = true
        }
        _gen++
        _req = null
        mapName = name || ""; mapSha = sha || ""
        zones = []; cleared = []; clearedSupported = false; draftKind = "zone"; zonesId = ""; noGlass = false; loaded = false; loading = false; saving = false; dirty = false
        otherImage = false; badZone = ""; draft = null
        _say("", false)
    }
    // Edits of this session (asked about when G-Control closes); older ones were asked about before.
    property bool _keptNow: false
    readonly property bool hasUnsaved: dirty || (draft !== null && draft.length > 0) || (_keptNow && Object.keys(_kept).length > 0)
    // Kept edits plus those on the screen. Two unsaved sets of one map become one: no area is dropped.
    function _allUnsaved() {
        const d = draft !== null && draft.length > 0 ? draft : null
        if (!loaded || (!dirty && d === null)) return _kept
        const k = Object.assign({}, _kept), old = k[_key()]
        const cur = { zones: dirty ? zones : [], cleared: dirty ? cleared : [], noGlass: dirty && noGlass, draft: d, draftKind: draftKind, dirty: dirty }
        if (old) {
            if (old.dirty) { cur.zones = _union(old.zones, cur.zones); cur.cleared = _union(old.cleared || [], cur.cleared); cur.dirty = true; cur.noGlass = cur.zones.length === 0 && (cur.noGlass || old.noGlass) }
            if (cur.draft === null) { cur.draft = old.draft; cur.draftKind = old.draftKind || "zone" }
            else if (old.draft && JSON.stringify(old.draft) !== JSON.stringify(cur.draft) && _problem(old.draft, old.draftKind) === "") {
                // two unfinished areas: the older one is kept as an area, to be checked by the operator
                const un = [{ id: "unfinished", name: qsTr("Unfinished area"), polygon: old.draft }]
                if (old.draftKind === "cleared") cur.cleared = _union(un, cur.cleared); else cur.zones = _union(un, cur.zones)
                cur.dirty = true
            }
        }
        k[_key()] = cur
        return k
    }
    // back + now; an area that differs in both stays twice, the one from "back" with a new id.
    function _union(back, now) {
        const ids = {}, same = {}
        now.forEach(function(z) { ids[z.id] = true; same[z.id] = JSON.stringify([z.name, z.polygon]) })
        const out = []
        back.forEach(function(z) {
            if (same[z.id] === JSON.stringify([z.name, z.polygon])) return
            let id = z.id
            while (ids[id]) id += "b"
            ids[id] = true
            out.push({ id: id, name: z.name, polygon: z.polygon })
        })
        return out.concat(now)
    }
    Component.onCompleted: {
        if (loadFn === null) return
        let o = null
        _written = loadFn("pxlabs_unsaved_zones", "{}")        // what the file holds now
        try { o = JSON.parse(_written) } catch (e) { }
        if (!o || typeof o !== "object" || Array.isArray(o)) return
        const k = {}
        Object.keys(o).slice(-20).forEach(function(key) {
            const u = o[key]
            if (!u || !Array.isArray(u.zones) || !u.zones.every(_validZone)) return
            const cl = u.cleared === undefined ? [] : u.cleared
            if (!Array.isArray(cl) || !cl.every(_validCleared)) return
            const d = Array.isArray(u.draft) && u.draft.length <= maxPoints &&
                      u.draft.every(function(p) { return Array.isArray(p) && p.length === 2 && _num(p[0]) && _num(p[1]) }) ? u.draft : null
            if (u.dirty === true || d !== null) k[key] = { zones: u.zones, cleared: cl, noGlass: u.noGlass === true, draft: d, draftKind: u.draftKind === "cleared" ? "cleared" : "zone", dirty: u.dirty === true }
        })
        _kept = Object.assign(k, _kept)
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
        saveFn("pxlabs_unsaved_zones", _copy); _written = _copy
    }
    Timer { id: writeCopy; interval: 400; onTriggered: _z._writeCopy() }
    Component.onDestruction: _writeCopy()
    readonly property bool hasKept: loaded && _kept[mapName + "|" + mapSha] !== undefined
    function restoreKept() {
        const u = _kept[_key()]
        if (!u || !canEdit) return
        // Nothing may be dropped (Codex reviews 3 and full): areas drawn since then stay, two versions of one
        // area are both kept, and with no room for all of them nothing is changed.
        const uc = u.cleared || []
        if (!clearedSupported && (uc.length || (u.draft && u.draftKind === "cleared"))) {
            _say(qsTr("The unsaved changes hold \"obstacle removed\" spots, which this rover software does not support. Nothing changed."), true); return
        }
        let list = zones, clist = cleared
        if (u.dirty) {
            clist = _union(uc, cleared)
            if (clist.length > maxCleared) { _say(qsTr("No room for all removed obstacles (at most %1): delete some first. Nothing changed.").arg(maxCleared), true); return }
            list = _union(u.zones, zones)
            if (list.length > maxZones) { _say(qsTr("No room for all areas (at most %1): delete some first. Nothing changed.").arg(maxZones), true); return }
        }
        const k = Object.assign({}, _kept), both = u.draft && draft !== null && draft.length > 0
        if (both) k[_key()] = { zones: [], cleared: [], noGlass: false, draft: u.draft, draftKind: u.draftKind, dirty: false }     // finish the open one first
        else delete k[_key()]
        _kept = k
        if (u.dirty) {
            zones = list
            cleared = clist
            noGlass = zones.length === 0 && u.noGlass
            dirty = true
        }
        if (u.draft && !both) { draftKind = u.draftKind || "zone"; draft = u.draft }
        if (both && !u.dirty) { _say(qsTr("Finish the area you are drawing first."), true); return }
        if (!u.dirty) { _say(qsTr("Your unfinished area is back: press Finish or go on drawing."), false); return }
        _say(qsTr("Restored. Press Save to store them on the rover."), false)
    }
    // Read by itself as soon as a map is open: a map must never look free of blocked areas because nobody asked.
    property int autoMs: 1500
    property int _autoTries: 0
    readonly property bool notShown: mapName.length > 0 && !loaded      // the screen must say so
    on_GenChanged: _autoTries = 0
    Timer {
        interval: _z._autoTries === 0 ? _z.autoMs : _z.autoMs * 6; repeat: true
        running: _z.notShown && !_z.loading && _z.mapSha.length > 0 && _z._autoTries < 5
        onTriggered: { _z._autoTries++; _z.reload() }
    }
    function reload() {
        if (!mapName.length || _req !== null) return
        if (dirty) { _say(qsTr("Save or discard your changes first."), true); return }
        const gen = _gen, name = mapName, r = Pxlabs.companion.mapZonesGet(name)
        _req = r; loading = true; loaded = false; badZone = ""
        const end = function() { if (gen !== _z._gen || _z._req !== r) return false; _z._req = null; _z.loading = false; return true }
        r.succeeded.connect(function() {
            if (!end()) return
            const o = _json(r.output)
            if (!o || o.ok !== true || o.map !== name || !Array.isArray(o.zones)) { _say(qsTr("✗ Unexpected reply: blocked areas not loaded."), true); return }
            if (o.sha256 !== mapSha) { _say(qsTr("✗ This map picture is not the rover's present one: open the map again (Maps → View)."), true); return }
            const ids = {}
            if (o.zones.length > maxZones || !o.zones.every(function(z) { if (!_validZone(z) || ids[z.id]) return false; ids[z.id] = true; return true })) {
                _say(qsTr("✗ The rover's list of blocked areas has a bad entry: read-only, nothing is changed."), true); return
            }
            const hasC = o.cleared !== undefined
            if (hasC && (!Array.isArray(o.cleared) || o.cleared.length > maxCleared ||
                         !o.cleared.every(function(z) { if (!_validCleared(z) || ids[z.id]) return false; ids[z.id] = true; return true }))) {
                _say(qsTr("✗ The rover's list of removed obstacles has a bad entry: read-only, nothing is changed."), true); return
            }
            clearedSupported = hasC
            cleared = hasC ? o.cleared.map(function(z) { return { id: z.id, name: z.name, polygon: z.polygon } }) : []
            zones = o.zones.map(function(z) { return { id: z.id, name: z.name, polygon: z.polygon } })
            noGlass = o.no_glass === true
            zonesId = typeof o.zones_id === "string" ? o.zones_id : ""
            otherImage = o.other_image === true || (zones.length + cleared.length > 0 && o.zones_sha256 !== mapSha)
            loaded = true
            // The last save did arrive although its answer was lost: nothing to restore.
            const u = _kept[_key()], flat = function(l) { return JSON.stringify(l.map(function(z) { return [z.id, z.name, z.polygon] }).sort()) }
            if (u && u.dirty && !u.draft && !otherImage && o.saved !== false && flat(u.zones) === flat(zones) && flat(u.cleared || []) === flat(cleared) && u.noGlass === noGlass) {
                const k = Object.assign({}, _kept); delete k[_key()]; _kept = k
            }
            _say("", false)
        })
        r.failed.connect(function(err) { if (end()) _say(_why(r, err), true) })
        r.completeChanged.connect(function() { if (r.complete) Qt.callLater(function() { if (end()) _say(qsTr("Not loaded: press Load."), true) }) })
    }
    function _why(r, err) {
        const o = _json(r.output), t = r.output || ""
        const texts = { bad_polygon: qsTr("The rover refused the shape of an area."), duplicate_id: qsTr("Two areas have the same id."),
                        zone_on_cleaned_cell: qsTr("An area covers floor the rover has already driven over: check it."),
                        sha_mismatch: qsTr("The map changed on the rover: open it again (Maps → View)."),
                        cleared_missing: qsTr("The rover holds removed obstacles this view did not know: press Discard changes, then Load."),
                        no_glass_needed: qsTr("Mark an area, or confirm that there is nothing to block."),
                        navigation_running: qsTr("The rover is navigating: stop it first."),
                        map_not_exported: qsTr("Open the map first (Maps → View)."),
                        zones_unreadable: qsTr("The areas stored on the rover cannot be read."),
                        unknown_map: qsTr("The rover does not know this map.") }
        if (o && o.reason && texts[o.reason]) return "✗ " + texts[o.reason]
        if (t.indexOf("usage") >= 0 || t.indexOf("unknown command") >= 0) return qsTr("✗ The rover software does not support blocked areas yet.")
        if (o && (o.reason || o.error)) return "✗ " + (o.reason || o.error)
        const m = /exit (\d+)/.exec(err || "")
        return m && m[1] === "3" ? qsTr("✗ ROZ-NAV2 not reachable from the companion.") : qsTr("✗ No answer from the rover.")
    }

    // ---- edit (local until Save) --------------------------------------------
    function _set(list) { zones = list; dirty = true; badZone = ""; _say(qsTr("Not saved yet."), false) }
    function startCleared() {
        if (!canEdit || !clearedSupported) return
        if (cleared.length >= maxCleared) { _say(qsTr("At most %1 removed obstacles: make a new map instead.").arg(maxCleared), true); return }
        draftKind = "cleared"; draft = []
    }
    function startDraft() { if (!canEdit) return; draftKind = "zone"; if (zones.length >= maxZones) { _say(qsTr("Too many areas."), true); return } draft = [] }
    function addPoint(x, y) {
        if (draft === null || !_num(x) || !_num(y)) return
        if (bounds && (x < bounds.x0 || x > bounds.x1 || y < bounds.y0 || y > bounds.y1)) { _say(qsTr("That point is beside the map."), true); return }
        if (draft.length >= maxPoints) { _say(qsTr("An area can have at most %1 corners.").arg(maxPoints), true); return }
        draft = draft.concat([[Math.round(x * 1000) / 1000, Math.round(y * 1000) / 1000]])
    }
    function undoPoint() { if (draft !== null && draft.length) draft = draft.slice(0, -1) }
    function cancelDraft() { draft = null; _say("", false) }
    function finishDraft() {                      // returns the new id, "" = refused (the draft stays)
        if (draft === null || !canEdit) return ""
        const c = draftKind === "cleared", why = _problem(draft, draftKind)
        if (why !== "") { _say(why, true); return "" }
        const list = c ? cleared : zones, label = c ? qsTr("Removed %1") : qsTr("Area %1")
        let n = 1
        while (list.some(function(z) { return z.name === label.arg(n) })) ++n
        const id = (c ? "c" : "z") + Date.now().toString(36) + Math.floor(Math.random() * 1e6).toString(36)
        const p = draft
        draft = null
        const item = { id: id, name: label.arg(n), polygon: p }
        if (c) { cleared = cleared.concat([item]); _set(zones); return id }
        _set(zones.concat([item]))
        noGlass = false
        return id
    }
    function rename(id, name) {
        const n = (name || "").trim().substring(0, 40)
        if (!canEdit || !n.length) return false
        const ren = function(z) { return z.id === id ? { id: z.id, name: n, polygon: z.polygon } : z }
        cleared = cleared.map(ren)
        _set(zones.map(ren))
        return true
    }
    function remove(id) { if (!canEdit) return; cleared = cleared.filter(function(z) { return z.id !== id }); _set(zones.filter(function(z) { return z.id !== id })) }
    function setNoGlass(v) { if (!canEdit || zones.length) return; noGlass = v === true; dirty = true; _say(qsTr("Not saved yet."), false) }
    function discard() { if (saving) return; dirty = false; draft = null; reload() }

    // ---- save ----------------------------------------------------------------
    function save() {
        if (!canSave || _req !== null) return
        const gen = _gen, name = mapName, sha = mapSha, list = zones, ng = zones.length === 0 && noGlass
        const doc = { sha256: sha, zones: list, no_glass: ng }
        if (clearedSupported) doc.cleared = cleared
        const r = Pxlabs.companion.mapZonesPut(mapName, JSON.stringify(doc))
        _req = r; saving = true; badZone = ""
        _say(qsTr("Saving on the rover…"), false)
        const end = function() { if (gen !== _z._gen || _z._req !== r) return false; _z._req = null; _z.saving = false; return true }
        r.succeeded.connect(function() {
            if (!end()) return
            const o = _json(r.output)
            if (!o || o.ok !== true) { _say(o ? _why(r, "") : qsTr("✗ No clear answer: NOT confirmed as saved. Save again."), true); return }
            if (o.map !== name || o.sha256 !== sha) {
                _say(qsTr("✗ The rover answered for another map: NOT confirmed as saved."), true); return
            }
            dirty = false; otherImage = false
            zonesId = typeof o.zones_id === "string" ? o.zones_id : ""
            _say(qsTr("✓ Saved on the rover.") + (clearedSupported ? " " + qsTr("AutoNav needs the map accepted again (Maps).") : ""), false)
        })
        r.failed.connect(function(err) {
            if (!end()) return
            const o = _json(r.output)
            if (o && typeof o.zone === "string") badZone = o.zone
            _say(_why(r, err) + qsTr(" Not saved."), true)
        })
        r.completeChanged.connect(function() { if (r.complete) Qt.callLater(function() { if (end()) _say(qsTr("✗ Not confirmed as saved. Save again."), true) }) })
    }
}
