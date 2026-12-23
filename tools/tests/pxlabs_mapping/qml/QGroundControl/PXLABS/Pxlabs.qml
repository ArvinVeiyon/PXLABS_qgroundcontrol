pragma Singleton
import QtQuick
// Fake Pxlabs API: records every request so tests can resolve them.
QtObject {
    id: root
    property var calls: []
    property var streams: []
    property var getStreams: []
    function _make(action, bg) {
        const c = Qt.createComponent("FakeRequest.qml")
        const r = c.createObject(root, { args: [action], background: bg === true })
        calls.push(r)
        return r
    }
    function reset() { calls = []; streams = []; getStreams = [] }
    function last(action) {
        for (let i = calls.length - 1; i >= 0; --i) if (calls[i].args[0] === action) return calls[i]
        return null
    }
    function count(action) { return calls.filter(function(r) { return r.args[0] === action }).length }
    property QtObject companion: QtObject {
        function mapRecordStart(label)       { const r = root._make("start"); r.args = ["start", label]; return r }
        function mapRecordStatus(background, fast) { const r = root._make("status", background); r.args = ["status", fast === true ? "fast" : "full"]; return r }
        function mapRecordStop()             { return root._make("stop") }
        function mapList(all)                { const r = root._make("list"); r.args = ["list", all === true ? "all" : "gc"]; return r }
        function mapBuildStart(bag, name)    { const r = root._make("build-start"); r.args = ["build-start", bag, name]; return r }
        function mapBuildStatus(background)  { return root._make("build-status", background) }
        function mapBuildStop()              { return root._make("build-stop") }
        function mapPlacesGet(name)          { const r = root._make("places-get"); r.args = ["places-get", name]; return r }
        function mapPlacesPut(name, json)    { const r = root._make("places-put"); r.args = ["places-put", name, json]; return r }
        function mapGet(name)                { const c = Qt.createComponent("FakeStream.qml"); const st = c.createObject(root, { kind: "map-get", arg: name }); root.getStreams.push(st); return st }
        function mapLive()                   { const c = Qt.createComponent("FakeStream.qml"); const st = c.createObject(root); root.streams.push(st); return st }
    }
}
