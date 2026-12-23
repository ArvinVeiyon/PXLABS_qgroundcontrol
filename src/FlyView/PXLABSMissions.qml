/****************************************************************************
 *
 * PXLABS G-Control: indoor missions = ordered lists of named places (editor only).
 *
 * A mission belongs to one saved map: {id, name, steps:[{place, wait_s}]}, where
 * `place` is a place id from PXLABSPlaces. Stored on THIS PC per map (settings
 * key pxlabs_missions_<map>) until the companion offers mission storage.
 *
 * NOTHING HERE STARTS OR SENDS A MISSION. There is no Go: the rover has no
 * goal interface yet, no relocalisation, and the safety rules are not approved.
 *
 ****************************************************************************/

import QtQuick

Item {
    id: _ms
    visible: false

    // Storage hooks (set by MainWindow; tests pass fakes): load(key, def) -> string, save(key, value)
    property var loadFn: null
    property var saveFn: null
    property var places: null              // PXLABSPlaces

    property string mapName:  ""
    property var    missions: []           // [{id, name, steps:[{place, wait_s}]}]
    property string current:  ""           // selected mission id
    property string feedback: ""
    property bool   feedbackError: false
    readonly property int maxSteps: 50
    readonly property int maxWaitS: 600
    readonly property var currentMission: missions.find(function(m) { return m.id === current }) || null
    // Stored data unreadable / invalid / duplicate ids: READ-ONLY until the operator chooses
    // to discard it (Codex R13-4). The original stays in storage until then.
    property bool   readOnly: false
    readonly property bool canEdit: mapName.length > 0 && !readOnly

    function _say(t, e) { feedback = t; feedbackError = e === true }
    function _key(name) { return "pxlabs_missions_" + name }
    function _newId(p) { return p + Date.now().toString(36) + Math.floor(Math.random() * 1e6).toString(36) }
    function _validMission(m) {
        return m && typeof m.id === "string" && m.id.length && typeof m.name === "string" && m.name.trim().length &&
               Array.isArray(m.steps) && m.steps.every(function(s) {
                   return s && typeof s.place === "string" && s.place.length && typeof s.wait_s === "number" &&
                          isFinite(s.wait_s) && s.wait_s >= 0 && s.wait_s <= _ms.maxWaitS })
    }

    function open(name) {
        if (name === mapName) return
        mapName = name || ""
        missions = []
        current = ""
        readOnly = false
        _say("", false)
        if (!mapName.length || !loadFn) return
        let arr = []
        try { arr = JSON.parse(loadFn(_key(mapName), "[]")) } catch (e) { arr = null }
        if (!Array.isArray(arr)) {
            readOnly = true
            _say(qsTr("✗ Stored missions unreadable: read-only. Use \"Discard bad data\" to start again."), true); return
        }
        const good = arr.filter(_validMission)
        const ids = {}
        let dup = false
        good.forEach(function(m) { if (ids[m.id]) dup = true; ids[m.id] = true })
        missions = good
        if (good.length !== arr.length || dup) {
            readOnly = true
            _say(qsTr("⚠ Stored missions have invalid or duplicate entries: read-only. Use \"Discard bad data\" to keep only the valid ones."), true)
        }
        if (missions.length) current = missions[0].id
    }
    // Explicit recovery: keep the valid, unique missions and allow editing again.
    function discardBad() {
        if (!readOnly) return
        const seen = {}
        const keep = missions.filter(function(m) { if (seen[m.id]) return false; seen[m.id] = true; return true })
        readOnly = false
        _store(keep, qsTr("Bad mission data discarded."))
        current = keep.length ? keep[0].id : ""
    }
    function _store(list, msg) {
        if (readOnly) { _say(qsTr("Missions are read-only (bad stored data)."), true); return false }
        missions = list
        if (saveFn && mapName.length) saveFn(_key(mapName), JSON.stringify(list))
        _say(msg || "", false)
    }
    function _edit(fn, msg) {
        const m = currentMission
        if (!m) return false
        const copy = { id: m.id, name: m.name, steps: m.steps.map(function(s) { return { place: s.place, wait_s: s.wait_s } }) }
        if (fn(copy) === false) return false
        if (!_validMission(copy)) { _say(qsTr("Invalid mission."), true); return false }
        return _store(missions.map(function(x) { return x.id === copy.id ? copy : x }), msg) !== false
    }

    function create(name) {
        if (!mapName.length) { _say(qsTr("Open a map first."), true); return "" }
        const n = (name || "").trim()
        if (!n.length || missions.some(function(m) { return m.name.trim().toLowerCase() === n.toLowerCase() })) {
            _say(qsTr("Give the mission a new, unique name."), true); return ""
        }
        const m = { id: _newId("m"), name: n.substring(0, 40), steps: [] }
        if (_store(missions.concat([m]), qsTr("Mission %1 created.").arg(m.name)) === false) return ""
        current = m.id
        return m.id
    }
    function suggestName() {
        for (let i = 1; ; ++i) {
            const n = qsTr("Mission %1").arg(i)
            if (!missions.some(function(m) { return m.name.trim().toLowerCase() === n.toLowerCase() })) return n   // same folding as create (R13)
        }
    }
    function rename(name) {
        const n = (name || "").trim()
        if (!n.length || missions.some(function(m) { return m.id !== current && m.name.trim().toLowerCase() === n.toLowerCase() })) {
            _say(qsTr("Give the mission a new, unique name."), true); return false
        }
        return _edit(function(m) { m.name = n.substring(0, 40) }, qsTr("Saved."))
    }
    function removeMission() {
        const m = currentMission
        if (!m) return false
        const rest = missions.filter(function(x) { return x.id !== m.id })
        if (_store(rest, qsTr("Mission %1 deleted.").arg(m.name)) === false) return false
        current = rest.length ? rest[0].id : ""
        return true
    }
    function addStep(placeId, waitS) {
        if (!places || !places.places.some(function(p) { return p.id === placeId })) { _say(qsTr("Pick a place."), true); return false }
        return _edit(function(m) {
            if (m.steps.length >= _ms.maxSteps) { _ms._say(qsTr("Too many steps (max %1).").arg(_ms.maxSteps), true); return false }
            m.steps.push({ place: placeId, wait_s: Math.max(0, Math.min(_ms.maxWaitS, Math.round(waitS || 0))) })
        }, qsTr("Saved."))
    }
    function removeStep(i) { return _edit(function(m) { if (i < 0 || i >= m.steps.length) return false; m.steps.splice(i, 1) }, qsTr("Saved.")) }
    function moveStep(i, d) {
        return _edit(function(m) {
            const j = i + d
            if (i < 0 || j < 0 || i >= m.steps.length || j >= m.steps.length) return false
            const t = m.steps[i]; m.steps[i] = m.steps[j]; m.steps[j] = t
        }, qsTr("Saved."))
    }
    function setWait(i, s) {
        return _edit(function(m) {
            if (i < 0 || i >= m.steps.length) return false
            m.steps[i].wait_s = Math.max(0, Math.min(_ms.maxWaitS, Math.round(s)))
        }, qsTr("Saved."))
    }

    // Problems an operator must see before this mission could ever run.
    function check(m) {
        const out = []
        if (!m) return out
        if (m.steps.length === 0) out.push(qsTr("No steps yet."))
        const ids = places ? places.places.map(function(p) { return p.id }) : []
        const missing = m.steps.filter(function(s) { return ids.indexOf(s.place) < 0 }).length
        if (missing) out.push(qsTr("%1 step(s) point to a deleted place.").arg(missing))
        for (let i = 1; i < m.steps.length; ++i)
            if (m.steps[i].place === m.steps[i - 1].place) { out.push(qsTr("Step %1 repeats the previous place.").arg(i + 1)); break }
        return out
    }
    function placeOf(id) { return places ? places.places.find(function(p) { return p.id === id }) || null : null }
    // Straight-line length (m) between consecutive known places: a lower bound, not the driven path.
    function lengthM(m) {
        if (!m) return 0
        let L = 0, prev = null
        m.steps.forEach(function(s) { const p = _ms.placeOf(s.place); if (p && prev) L += Math.hypot(p.x - prev.x, p.y - prev.y); if (p) prev = p })
        return L
    }
}
