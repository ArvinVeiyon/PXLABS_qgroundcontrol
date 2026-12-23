import QtQuick
// Stand-in for PXLABSStream.
QtObject {
    property bool running: true
    property bool stopped: false
    property string kind: "live"
    property string arg: ""
    signal line(string text)
    signal finished(int exitCode, string errorText)
    function stop() { stopped = true; running = false }
    function end(code, err) { running = false; finished(code, err || "") }
    function reply(text, code) { line(text); end(code || 0, "") }
}
