// PXLABS integration - additive file
// PXLABSStation.qml: logic of the ground station pages (no visuals, tested with a fake Pxlabs).
// Exactly one station is active: "relay" (Relay Station) or "wsl" (WSL Station on this PC).
import QtQuick
import QGroundControl.PXLABS

QtObject {
    id: root

    property string active:   ""        // "" until read
    property var    stations: ({})      // name -> saved addresses
    property bool   loaded:   false
    property bool   busy:     false
    property string message:  ""
    property bool   problem:  false     // message is a fault, not a confirmation
    property string log:      ""        // raw text of the last logs / repair / service command

    // WSL station, from the last status
    property bool   wslKnown:     false
    property bool   wslInstalled: true
    property bool   wslRunning:   false
    property bool   card:         false
    property bool   driver:       false
    property var    services:     []    // [{name, active, enabled}]

    readonly property var jobs: ({
        "wifibroadcast@gs.service":         qsTr("Radio link to the vehicle"),
        "wifibroadcast-cluster@gs.service": qsTr("Radio link, cluster mode (several receivers)"),
        "mavlink.router.service":           qsTr("Telemetry to G-Control and the tracker"),
        "pxlabs-companion-ssh-fwd.service": qsTr("Commands to the companion computer"),
        "pxlabs-wfb-driver.service":        qsTr("Loads the Alfa card driver (runs once)"),
        "pxlabs-wfb-watchdog.service":      qsTr("Resets the card when it stops receiving"),
        "pxlabs-alfa-attach-guard.service": qsTr("Connects the card again after sleep"),
        "antenna-tracker.service":          qsTr("Antenna tracker")
    })

    function title(name) { return name === "wsl" ? qsTr("WSL Station") : name === "relay" ? qsTr("Relay Station") : "" }
    function _isUp(name) { return services.some(function(s) { return s.name === name && s.active === "active" }) }
    readonly property bool linkUp: _isUp("wifibroadcast@gs.service") || _isUp("wifibroadcast-cluster@gs.service")

    // One line for the WSL card
    readonly property string wslSummary: {
        if (!wslInstalled) return qsTr("Not installed on this PC")
        if (!wslKnown)     return qsTr("Not checked yet")
        if (!wslRunning)   return qsTr("Stopped")
        if (active === "relay") return linkUp ? qsTr("Radio is still ON: two stations are sending. Stop its radio link") : qsTr("Radio is off")
        if (!card)         return qsTr("Alfa card is not connected")
        if (!driver)       return qsTr("Card driver is not loaded")
        if (!linkUp)       return qsTr("Radio link is not running")
        if (!_isUp("mavlink.router.service"))           return qsTr("Telemetry service is not running")
        if (!_isUp("pxlabs-companion-ssh-fwd.service")) return qsTr("Command service is not running")
        return qsTr("All parts run")
    }
    readonly property bool wslOk: wslKnown && wslRunning && active === "wsl" && card && driver && linkUp &&
                                  _isUp("mavlink.router.service") && _isUp("pxlabs-companion-ssh-fwd.service")
    readonly property bool wslFault: wslKnown && wslRunning && !wslOk && !(active === "relay" && !linkUp)

    signal switched()

    function _say(text, bad) { message = text; problem = bad === true }
    function _json(text) {
        const lines = String(text || "").trim().split("\n")
        for (let i = lines.length - 1; i >= 0; --i) {
            try { const o = JSON.parse(lines[i]); if (o && typeof o === "object") return o } catch (e) { }
        }
        return null
    }
    function _run(req, done) {
        busy = true
        // completeChanged comes for every end, also one without succeeded / failed
        let ended = false
        function end(ok, err) { if (ended) return; ended = true; busy = false; done(ok, req.output, err) }
        req.succeeded.connect(function() { end(true, "") })
        req.failed.connect(function(err) { end(false, err) })
    }

    function load() {
        if (busy) return
        _run(Pxlabs.stationGet(), function(ok, out, err) {
            const d = ok ? _json(out) : null
            if (!d || !d.ok || !d.stations || !d.stations.relay || !d.stations.wsl) {
                _say(qsTr("Station settings could not be read. ") + err, true)
                return
            }
            stations = d.stations; active = d.active; loaded = true
            refresh()
        })
    }

    function use(name) {
        if (busy || !loaded || name === active || (name !== "relay" && name !== "wsl")) return
        _say(qsTr("Switching to the %1…").arg(title(name)))
        _run(Pxlabs.stationUse(name), function(ok, out, err) {
            const d = _json(out)
            if (ok && d && d.ok && d.active === name) {
                active = name
                if (d.link_ok === false) _say(qsTr("%1 is active, but its radio link did not start. Press Repair link.").arg(title(name)), true)
                else _say(name === "wsl" ? qsTr("WSL Station is active. The radio needs up to a minute to start.")
                                         : qsTr("Relay Station is active. Connect this PC to the relay network."))
                switched()
                refresh()
                return
            }
            const why = d ? d.error : ""
            _say(why === "wsl_not_installed"    ? qsTr("The WSL Station is not installed on this PC. Nothing was changed.")
               : why === "wsl_link_not_stopped" ? qsTr("The radio of the WSL Station could not be stopped. Nothing was changed.")
               : qsTr("Not switched: ") + (err || qsTr("no answer")), true)
            load()                                          // what is really active now
        })
    }

    // values: keys of `config set` without passwords; passwords go to the Windows password store.
    function save(name, values, done) {
        if (busy || !loaded) return
        values["station"] = name
        _run(Pxlabs.configSet(values), function(ok, out, err) {
            _say(ok ? qsTr("Saved for the %1.").arg(title(name)) : qsTr("Not saved: ") + err, !ok)
            if (done) done(ok)
            if (ok) load()
        })
    }

    function refresh() {
        if (busy) return
        _run(Pxlabs.wslStatus(), function(ok, out, err) {
            const d = _json(out)
            if (d && d.error === "wsl_not_installed") { wslInstalled = false; wslKnown = false; services = []; return }
            if (!ok || !d || !d.ok) { wslKnown = false; services = []; if (active === "wsl") _say(qsTr("The WSL Station did not answer."), true); return }
            wslInstalled = true; wslRunning = d.running === true
            card = d.card === true; driver = d.driver === true
            services = d.services || []
            wslKnown = true
        })
    }
    function _text(req, okText) {
        log = ""
        _run(req, function(ok, out, err) {
            log = String(out || "").trim()
            _say(ok ? okText : qsTr("Failed: ") + err, !ok)
            refresh()
        })
    }
    function repair() {
        if (busy) return
        _say(qsTr("Repairing: this can take up to two minutes…"))
        _text(Pxlabs.wslRepair(), qsTr("All parts of the WSL Station run. The link returns when the vehicle is on."))
    }
    function service(name, what) {
        if (busy) return
        _say(qsTr("Please wait…"))
        _text(Pxlabs.wslService(name, what), what === "stop" ? qsTr("Stopped.") : qsTr("Running."))
    }
    function logs(name) {
        if (busy) return
        _say("")
        _text(Pxlabs.wslLogs(name), "")
    }
}
