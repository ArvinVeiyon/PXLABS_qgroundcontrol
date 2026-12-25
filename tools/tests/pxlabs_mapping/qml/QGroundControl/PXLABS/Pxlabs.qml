pragma Singleton
import QtQuick
// Fake Pxlabs API: records every request so tests can resolve them.
QtObject {
    id: root
    property var calls: []
    property var streams: []
    property var getStreams: []
    property var navStreams: []
    function _make(action, bg) {
        const c = Qt.createComponent("FakeRequest.qml")
        const r = c.createObject(root, { args: [action], background: bg === true })
        calls.push(r)
        return r
    }
    function monoMs() { return Date.now() }
    function reset() { calls = []; streams = []; getStreams = []; navStreams = [] }
    function last(action) {
        for (let i = calls.length - 1; i >= 0; --i) if (calls[i].args[0] === action) return calls[i]
        return null
    }
    function count(action) { return calls.filter(function(r) { return r.args[0] === action }).length }
    property QtObject companion: QtObject {
        function mapRecordStart(label, purpose, map) { const r = root._make("start"); r.args = ["start", label, purpose || "", map || ""]; return r }
        function mapCreate(bag, name)        { const r = root._make("create"); r.args = ["create", bag, name]; return r }
        function mapCreateStatus(background) { return root._make("create-status", background) }
        function mapCreateStop()             { return root._make("create-stop") }
        function mapTest(bag, name)          { const r = root._make("map-test"); r.args = ["map-test", bag, name]; return r }
        function mapPassRule(v)              { const r = root._make("pass-rule"); r.args = ["pass-rule", v]; return r }
        function mapAccept(name, json)       { const r = root._make("accept"); r.args = ["accept", name, json]; return r }
        function mapRecordStatus(background, fast) { const r = root._make("status", background); r.args = ["status", fast === true ? "fast" : "full"]; return r }
        function mapRecordStop()             { return root._make("stop") }
        function mapList(all)                { const r = root._make("list"); r.args = ["list", all === true ? "all" : "gc"]; return r }
        function mapBuildStart(bag, name)    { const r = root._make("build-start"); r.args = ["build-start", bag, name]; return r }
        function mapBuildStatus(background)  { return root._make("build-status", background) }
        function mapBuildStop()              { return root._make("build-stop") }
        function mapPlacesGet(name)          { const r = root._make("places-get"); r.args = ["places-get", name]; return r }
        function mapPlacesPut(name, json)    { const r = root._make("places-put"); r.args = ["places-put", name, json]; return r }
        function mapGet(name)                { const c = Qt.createComponent("FakeStream.qml"); const st = c.createObject(root, { kind: "map-get", arg: name }); root.getStreams.push(st); return st }
        function navWatch()                  { const c = Qt.createComponent("FakeStream.qml"); const st = c.createObject(root, { kind: "nav-watch" }); root.navStreams.push(st); return st }
        function navPlanPreview(map, json)   { const r = root._make("nav-plan-preview"); r.args = ["nav-plan-preview", map, json]; return r }
        function navGotoLoad(map, json)      { const r = root._make("nav-goto-load"); r.args = ["nav-goto-load", map, json]; return r }
        function navMissionLoad(map, json)   { const r = root._make("nav-mission-load"); r.args = ["nav-mission-load", map, json]; return r }
        function navStart(g)                 { const r = root._make("nav-start"); r.args = ["nav-start", g]; return r }
        function locStart(map)               { const r = root._make("loc-start"); r.args = ["loc-start", map]; return r }
        function mapZonesGet(name)           { const r = root._make("zones-get"); r.args = ["zones-get", name]; return r }
        function mapZonesPut(name, json)     { const r = root._make("zones-put"); r.args = ["zones-put", name, json]; return r }
        function locHere(map, x, y, yaw)     { const r = root._make("loc-here"); r.args = ["loc-here", map, x, y, yaw]; return r }
        function locStop()                   { return root._make("loc-stop") }
        function locStatus()                 { return root._make("loc-status", true) }
        function navFloor(j)                 { const r = root._make("nav-floor"); r.args = ["nav-floor", j]; return r }
        function navStatus()                 { return root._make("nav-status") }
        function navStop()                   { return root._make("nav-stop") }
        function navCancel()                 { return root._make("nav-cancel") }
        function mapLive()                   { const c = Qt.createComponent("FakeStream.qml"); const st = c.createObject(root); root.streams.push(st); return st }
    }
}
