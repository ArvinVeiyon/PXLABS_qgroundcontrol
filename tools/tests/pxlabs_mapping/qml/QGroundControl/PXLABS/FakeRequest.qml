import QtQuick
// Stand-in for PXLABSRequest: the test resolves it by hand.
QtObject {
    property var    args:     []
    property bool   background: false
    property string output:   ""
    property bool   complete: false
    signal succeeded(int exitCode)
    signal failed(string errorText)

    function ok(out)            { output = out; complete = true; succeeded(0) }
    function fail(code, out)    { output = out || ""; complete = true; failed("Command failed (exit " + code + ").") }
    function killed()           { output = ""; complete = true; failed("Process crashed or was killed.") }
    function cancelSilently()   { complete = true }   // preempted background poll: no signal
}
