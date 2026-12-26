// PXLABS integration — additive file, do not modify existing QGC code
//
// PXLABSApi — the typed facade over PXLABSCommandBus. Registered in QML as the
// singleton `Pxlabs`. Every companion/relay command is defined exactly once,
// here, with real argument types. QML calls read like an API instead of
// hand-built command strings:
//
//     Pxlabs.companion.switchCamera("front")
//     Pxlabs.companion.setCamParams(dev, res, fps, fmt)   // args escaped
//     Pxlabs.relay.wfbSwitch("cluster")
//     Pxlabs.status()
//
// Each call returns a PXLABSRequest whose signals route back to that caller,
// which is what lets the panels drop their busy/abort/retry/mutex machinery.

#pragma once

#include <QCryptographicHash>
#include <QElapsedTimer>
#include <QFile>
#include <QObject>
#include <QString>
#include <QUrl>
#include <QVariantMap>

#include "PXLABSCommandBus.h"
#include "PXLABSStream.h"

// ---------------------------------------------------------------------------
// PXLABSNode — commands common to every node (companion and relay).
class PXLABSNode : public QObject
{
    Q_OBJECT

public:
    PXLABSNode(QString name, PXLABSCommandBus* bus, QObject* parent = nullptr)
        : QObject(parent), _name(std::move(name)), _bus(bus) {}

    // Power / access
    Q_INVOKABLE PXLABSRequest* reboot()      { return _run({_name, QStringLiteral("reboot")}); }
    Q_INVOKABLE PXLABSRequest* shutdown()    { return _run({_name, QStringLiteral("shutdown")}); }
    Q_INVOKABLE PXLABSRequest* sshTerminal() { return _run({_name, QStringLiteral("ssh-terminal")}); }

    // WFB config (wifibroadcast.cfg) — watchdog apply with auto-rollback.
    // `wfb-config <action> --target <node> [...]`
    Q_INVOKABLE PXLABSRequest* wfbCfgParams() { return _wfbCfg(QStringLiteral("params")); }
    Q_INVOKABLE PXLABSRequest* wfbCfgGet()    { return _wfbCfg(QStringLiteral("get")); }

    // params: "section.key=value,..." (validated CLI-side). TIER2 keys
    // (channel/bandwidth) additionally need dangerAck + reachable secondary.
    Q_INVOKABLE PXLABSRequest* wfbCfgSet(const QString& params, bool dangerAck = false,
                                         int timeoutS = 60)
    {
        QStringList args { QStringLiteral("wfb-config"), QStringLiteral("set"),
                           QStringLiteral("--target"),  _name,
                           QStringLiteral("--params"),  params,
                           QStringLiteral("--timeout"), QString::number(timeoutS) };
        if (dangerAck) {
            args << QStringLiteral("--danger-ack");
        }
        return _run(args);
    }

    Q_INVOKABLE PXLABSRequest* wfbCfgRestoreDefault(int timeoutS = 60)
    {
        return _run({QStringLiteral("wfb-config"), QStringLiteral("restore-default"),
                     QStringLiteral("--target"),  _name,
                     QStringLiteral("--timeout"), QString::number(timeoutS)});
    }

    // Live TX radiotap tuning via wfb_tx_cmd — stbc/ldpc/mcs/short_gi are
    // transmit-only flags, so these only ever affect what THIS node sends.
    // Nothing is written to disk: a unit restart restores the cfg values, and
    // the device self-reverts if the ground cannot re-confirm within revertAfterS.
    Q_INVOKABLE PXLABSRequest* wfbCfgRadioGet()
    {
        return _run({QStringLiteral("wfb-config"), QStringLiteral("radio-get"),
                     QStringLiteral("--target"), _name});
    }

    // Which chipsets carry WFB on this node. Emits `WFB_CHIPS:AU|EU|...` and
    // `LDPC_CAPABLE:yes|no` — LDPC is 8812au-only per master.cfg AND must be
    // supported on both TX and RX, so a link is only LDPC-capable if BOTH
    // nodes report yes.
    Q_INVOKABLE PXLABSRequest* wfbCfgNicInfo()
    {
        return _run({QStringLiteral("wfb-config"), QStringLiteral("nic-info"),
                     QStringLiteral("--target"), _name});
    }

    // Pass -1 for any field to leave it unchanged.
    Q_INVOKABLE PXLABSRequest* wfbCfgRadioSet(int stbc = -1, int ldpc = -1,
                                             int mcsIndex = -1, int shortGi = -1,
                                             int revertAfterS = 30)
    {
        QStringList args { QStringLiteral("wfb-config"), QStringLiteral("radio-set"),
                           QStringLiteral("--target"), _name,
                           QStringLiteral("--revert-after"), QString::number(revertAfterS) };
        if (stbc     >= 0) { args << QStringLiteral("--stbc")      << QString::number(stbc); }
        if (ldpc     >= 0) { args << QStringLiteral("--ldpc")      << QString::number(ldpc); }
        if (mcsIndex >= 0) { args << QStringLiteral("--mcs-index") << QString::number(mcsIndex); }
        if (shortGi  >= 0) { args << QStringLiteral("--short-gi")  << QString::number(shortGi); }
        return _run(args);
    }

    // systemd services — `services <action> --target <node> [--service <name>]`
    Q_INVOKABLE PXLABSRequest* servicesRefresh()                 { return _svc(QStringLiteral("refresh")); }
    Q_INVOKABLE PXLABSRequest* serviceStart(const QString& name)   { return _svc(QStringLiteral("start"),   name); }
    Q_INVOKABLE PXLABSRequest* serviceStop(const QString& name)    { return _svc(QStringLiteral("stop"),    name); }
    Q_INVOKABLE PXLABSRequest* serviceRestart(const QString& name) { return _svc(QStringLiteral("restart"), name); }
    Q_INVOKABLE PXLABSRequest* serviceEnable(const QString& name)  { return _svc(QStringLiteral("enable"),  name); }
    Q_INVOKABLE PXLABSRequest* serviceDisable(const QString& name) { return _svc(QStringLiteral("disable"), name); }

protected:
    PXLABSRequest* _run(const QStringList& args,
                        PXLABSRequest::Priority p = PXLABSRequest::Interactive)
    {
        return _bus->enqueue(args, p);
    }

    QString           _name;
    PXLABSCommandBus* _bus = nullptr;

private:
    PXLABSRequest* _wfbCfg(const QString& action)
    {
        return _run({QStringLiteral("wfb-config"), action,
                     QStringLiteral("--target"), _name});
    }

    PXLABSRequest* _svc(const QString& action, const QString& service = QString())
    {
        QStringList args { QStringLiteral("services"), action,
                           QStringLiteral("--target"), _name };
        if (!service.isEmpty()) {
            args << QStringLiteral("--service") << service;
        }
        return _run(args);
    }
};

// ---------------------------------------------------------------------------
// PXLABSCompanionNode — companion-only commands (camera + wifi telemetry).
class PXLABSCompanionNode : public PXLABSNode
{
    Q_OBJECT

public:
    PXLABSCompanionNode(PXLABSCommandBus* bus, QObject* parent = nullptr)
        : PXLABSNode(QStringLiteral("companion"), bus, parent) {}

    // which: "front" | "bottom" | "split-fb" | "split-bf"
    Q_INVOKABLE PXLABSRequest* switchCamera(const QString& which, bool swap = false);

    // Multi-camera (vision_config_manager v2) ------------------------------
    // Inventory as one JSON object on stdout: cameras[] {id, dev, hw_name,
    // alias, streamable, formats, role_lock} + active {primary, secondary}.
    // `background` true for silent refreshes (panel open), false for buttons.
    // `allNodes` adds non-streamable capture nodes (depth/IR) to the list.
    Q_INVOKABLE PXLABSRequest* cameraList(bool background = false, bool allNodes = false)
    {
        QStringList args { _name, QStringLiteral("camera-list") };
        if (allNodes) {
            args << QStringLiteral("--all");
        }
        return _run(args,
                    background ? PXLABSRequest::Background : PXLABSRequest::Interactive);
    }

    Q_INVOKABLE PXLABSRequest* setCameraAlias(const QString& id, const QString& alias)
    {
        return _run({_name, QStringLiteral("camera-set-alias"),
                     QStringLiteral("--id"),   id,
                     QStringLiteral("--name"), alias});
    }

    // primary/secondary: stable id (preferred), alias, or /dev/videoN.
    // Empty secondary = primary only (removes PiP). Guarded companion-side:
    // depth/IR selections fail loudly with the reason on stdout.
    Q_INVOKABLE PXLABSRequest* applyCamera(const QString& primary,
                                           const QString& secondary = QString())
    {
        QStringList args { _name, QStringLiteral("camera-apply"),
                           QStringLiteral("--primary"), primary };
        if (!secondary.isEmpty()) {
            args << QStringLiteral("--secondary") << secondary;
        }
        return _run(args);
    }

    // Mapping drive recording (companion wrapper around ROZ-NAV2 field_record.sh).
    // Each returns one JSON line on stdout. Recording is sensor-only: no motion.
    // purpose: "" | "map" (the rover makes the map after Stop) | "test" (test drive for the map testMap).
    Q_INVOKABLE PXLABSRequest* mapRecordStart(const QString& label, const QString& purpose = QString(),
                                              const QString& testMap = QString())
    {
        // "--label=" form: a label can never be parsed as another option.
        QStringList args{_name, QStringLiteral("map-record-start"), QStringLiteral("--label=") + label};
        if (!purpose.isEmpty()) args << QStringLiteral("--purpose=") + purpose;
        if (!testMap.isEmpty()) args << QStringLiteral("--name=") + testMap;
        return _run(args);
    }
    // Making a map step by step (companion 2026-12-25). The job runs on the rover; no motion.
    Q_INVOKABLE PXLABSRequest* mapCreate(const QString& bag, const QString& mapName)
    {
        return _run({_name, QStringLiteral("map-create"),
                     QStringLiteral("--bag=") + bag, QStringLiteral("--map-name=") + mapName});
    }
    Q_INVOKABLE PXLABSRequest* mapCreateStatus(bool background = true)
    {
        return _run({_name, QStringLiteral("map-create-status")},
                    background ? PXLABSRequest::Background : PXLABSRequest::Interactive);
    }
    Q_INVOKABLE PXLABSRequest* mapCreateStop() { return _run({_name, QStringLiteral("map-create-stop")}); }
    // Judge a recorded test drive again (its check broke off).
    Q_INVOKABLE PXLABSRequest* mapTest(const QString& bag, const QString& mapName)
    {
        return _run({_name, QStringLiteral("map-test"),
                     QStringLiteral("--bag=") + bag, QStringLiteral("--map-name=") + mapName});
    }
    // Pass value of the test drives in percent (only a warning); 0 = read it.
    Q_INVOKABLE PXLABSRequest* mapPassRule(int percent = 0)
    {
        QStringList args{_name, QStringLiteral("map-pass-rule")};
        if (percent > 0) args << QStringLiteral("--percent=") + QString::number(percent);
        return _run(args);
    }
    Q_INVOKABLE PXLABSRequest* mapAccept(const QString& name, const QString& json)
    {
        return _bus->enqueue({_name, QStringLiteral("map-accept"), QStringLiteral("--name=") + name},
                             PXLABSRequest::Interactive, json.toUtf8());
    }
    // fast = no topic-rate measurement (companion R1, ~0.5 s); full call takes ~7-8 s while recording.
    Q_INVOKABLE PXLABSRequest* mapRecordStatus(bool background = true, bool fast = false)
    {
        QStringList args{_name, QStringLiteral("map-record-status")};
        if (fast) {
            args << QStringLiteral("--fast");
        }
        return _run(args, background ? PXLABSRequest::Background : PXLABSRequest::Interactive);
    }
    Q_INVOKABLE PXLABSRequest* mapRecordStop() { return _run({_name, QStringLiteral("map-record-stop")}); }
    // all = every .db on ROZ-NAV2 (default: only maps made through G-Control).
    Q_INVOKABLE PXLABSRequest* mapList(bool all = false)
    {
        QStringList args{_name, QStringLiteral("map-list")};
        if (all) {
            args << QStringLiteral("--all");
        }
        return _run(args);
    }

    // Offline map build job on ROZ-NAV2 (companion R3). bag = folder name under
    // ~/rover_data/field, mapName follows the label rule. "--opt=value" forms so a
    // value can never be parsed as another option.
    Q_INVOKABLE PXLABSRequest* mapBuildStart(const QString& bag, const QString& mapName)
    {
        return _run({_name, QStringLiteral("map-build-start"),
                     QStringLiteral("--bag=") + bag, QStringLiteral("--map-name=") + mapName});
    }
    Q_INVOKABLE PXLABSRequest* mapBuildStatus(bool background = true)
    {
        return _run({_name, QStringLiteral("map-build-status")},
                    background ? PXLABSRequest::Background : PXLABSRequest::Interactive);
    }
    Q_INVOKABLE PXLABSRequest* mapBuildStop() { return _run({_name, QStringLiteral("map-build-stop")}); }

    // Named places of a saved map (companion 2026-12-24): read, or replace the whole set.
    // The JSON goes to the CLI on stdin (no command-line length limit, not in the process list).
    Q_INVOKABLE PXLABSRequest* mapPlacesGet(const QString& name)
    {
        return _run({_name, QStringLiteral("map-places-get"), QStringLiteral("--name=") + name});
    }
    Q_INVOKABLE PXLABSRequest* mapPlacesPut(const QString& name, const QString& json)
    {
        return _bus->enqueue({_name, QStringLiteral("map-places-put"), QStringLiteral("--name=") + name},
                             PXLABSRequest::Interactive, json.toUtf8());
    }

    // Blocked areas (glass, no-go) of a saved map (companion contract 2026-12-25): whole set, JSON on stdin.
    Q_INVOKABLE PXLABSRequest* mapZonesGet(const QString& name)
    {
        return _run({_name, QStringLiteral("map-zones-get"), QStringLiteral("--name=") + name});
    }
    Q_INVOKABLE PXLABSRequest* mapZonesPut(const QString& name, const QString& json)
    {
        return _bus->enqueue({_name, QStringLiteral("map-zones-put"), QStringLiteral("--name=") + name},
                             PXLABSRequest::Interactive, json.toUtf8());
    }

    // Saved missions of a map, stored on the rover (companion 2026-12-24): whole set.
    Q_INVOKABLE PXLABSRequest* mapMissionsGet(const QString& name)
    {
        return _run({_name, QStringLiteral("map-missions-get"), QStringLiteral("--name=") + name});
    }
    Q_INVOKABLE PXLABSRequest* mapMissionsPut(const QString& name, const QString& json)
    {
        return _bus->enqueue({_name, QStringLiteral("map-missions-put"), QStringLiteral("--name=") + name},
                             PXLABSRequest::Interactive, json.toUtf8());
    }

    // AutoNav (companion rover_nav_manager, contract "Navigation" 2026-12-24).
    // Preview and loads NEVER drive. Only navStart() can, and the rover refuses it unless
    // PX4 is armed AND in AutoNav AND its position is good. JSON goes on stdin.
    Q_INVOKABLE PXLABSRequest* navPlanPreview(const QString& map, const QString& json)
    {
        return _bus->enqueue({_name, QStringLiteral("nav-plan-preview"), QStringLiteral("--name=") + map},
                             PXLABSRequest::Interactive, json.toUtf8());
    }
    Q_INVOKABLE PXLABSRequest* navGotoLoad(const QString& map, const QString& json)
    {
        return _bus->enqueue({_name, QStringLiteral("nav-goto-load"), QStringLiteral("--name=") + map},
                             PXLABSRequest::Interactive, json.toUtf8());
    }
    Q_INVOKABLE PXLABSRequest* navMissionLoad(const QString& map, const QString& json)
    {
        return _bus->enqueue({_name, QStringLiteral("nav-mission-load"), QStringLiteral("--name=") + map},
                             PXLABSRequest::Interactive, json.toUtf8());
    }
    // guardJson: {"plan_id","stop_seq"} from the status the operator saw (rover refuses a start
    // that a later stop or another plan made stale). Always sent ("{}" = none) so stdin closes.
    Q_INVOKABLE PXLABSRequest* navStart(const QString& guardJson = QStringLiteral("{}"))
    {
        return _bus->enqueue({_name, QStringLiteral("nav-start")}, PXLABSRequest::Interactive,
                             (guardJson.isEmpty() ? QStringLiteral("{}") : guardJson).toUtf8());
    }
    // {"plan_id": str, "on_floor": true}: the operator says that the rover stands on its wheels, for exactly this plan.
    Q_INVOKABLE PXLABSRequest* navFloor(const QString& json)
    {
        return _bus->enqueue({_name, QStringLiteral("nav-floor")}, PXLABSRequest::Interactive, json.toUtf8());
    }
    Q_INVOKABLE PXLABSRequest* navStatus() { return _run({_name, QStringLiteral("nav-status")}); }
    // Stop / Cancel jump the queue; the bus also sends them at once in a separate
    // process when the queue is busy with something it must not kill (see PXLABSCommandBus).
    Q_INVOKABLE PXLABSRequest* navStop()   { return _run({_name, QStringLiteral("nav-stop")}); }
    Q_INVOKABLE PXLABSRequest* navCancel() { return _run({_name, QStringLiteral("nav-cancel")}); }
    // nav-status in a loop over one SSH session: the rover's keep-alive. QML must call
    // send("hb") every 0.5 s; without it the rover-side loop ends within ~2 s and the
    // rover holds (link_lost). Own process, not the command queue. stop() when done.
    Q_INVOKABLE PXLABSStream* navWatch();

    // Export a saved map (PNG + YAML) and fetch it to this PC (companion R4).
    // Prints one JSON line with local file paths; the PNG sha256 is verified.
    // Runs in its OWN process (not the command queue): a cold export can take
    // minutes and must never delay a mapping Stop (Codex R3-4).
    Q_INVOKABLE PXLABSStream* mapGet(const QString& name);

    // Live rover position on a saved map: display only, never drives (companion loc-*, 2026-12-25).
    Q_INVOKABLE PXLABSRequest* locStart(const QString& map)
    {
        return _run({_name, QStringLiteral("map-loc-start"), QStringLiteral("--name=") + map});
    }
    // "The rover is here": place on a saved map, metres / radians. The rover's lidar must agree. No motion.
    Q_INVOKABLE PXLABSRequest* locHere(const QString& map, double x, double y, double yaw)
    {
        return _run({_name, QStringLiteral("map-loc-here"), QStringLiteral("--name=") + map,
                     QStringLiteral("--x=") + QString::number(x, 'f', 3), QStringLiteral("--y=") + QString::number(y, 'f', 3),
                     QStringLiteral("--yaw=") + QString::number(yaw, 'f', 4)});
    }
    Q_INVOKABLE PXLABSRequest* locStop() { return _run({_name, QStringLiteral("map-loc-stop")}); }
    Q_INVOKABLE PXLABSRequest* locStatus()
    {
        return _run({_name, QStringLiteral("map-loc-status")}, PXLABSRequest::Background);
    }

    // Live lidar + odom pose, NDJSON ~5 Hz (companion R2). Display only. Runs in
    // its own process, NOT on the command queue. Call stop() when done.
    Q_INVOKABLE PXLABSStream* mapLive();

private:
    PXLABSStream* _spawn(QStringList args, bool keepStdin = false);

public:

    Q_INVOKABLE PXLABSRequest* cameraQuery(const QString& device)
    {
        return _run({_name, QStringLiteral("camera-query"), QStringLiteral("--device"), device});
    }

    Q_INVOKABLE PXLABSRequest* setCamParams(const QString& device,
                                            const QString& resolution,
                                            const QString& fps,
                                            const QString& format)
    {
        return _run({_name, QStringLiteral("camera-params"),
                     QStringLiteral("--device"),     device,
                     QStringLiteral("--resolution"), resolution,
                     QStringLiteral("--fps"),        fps,
                     QStringLiteral("--format"),     format});
    }

    // Background telemetry poll — yields to interactive commands.
    Q_INVOKABLE PXLABSRequest* wifiTemp()
    {
        return _run({_name, QStringLiteral("wifi-temp")}, PXLABSRequest::Background);
    }
};

// ---------------------------------------------------------------------------
// PXLABSRelayNode — relay-only commands (WFB-NG control).
class PXLABSRelayNode : public PXLABSNode
{
    Q_OBJECT

public:
    PXLABSRelayNode(PXLABSCommandBus* bus, QObject* parent = nullptr)
        : PXLABSNode(QStringLiteral("relay"), bus, parent) {}

    // `background` true for the SA/CA status poller; false for the button.
    Q_INVOKABLE PXLABSRequest* wfbRefresh(bool background = false)
    {
        return _run({_name, QStringLiteral("wfb"), QStringLiteral("refresh")},
                    background ? PXLABSRequest::Background : PXLABSRequest::Interactive);
    }
    Q_INVOKABLE PXLABSRequest* wfbStatus()     { return _wfb(QStringLiteral("status")); }
    Q_INVOKABLE PXLABSRequest* wfbLogs()       { return _wfb(QStringLiteral("logs")); }
    Q_INVOKABLE PXLABSRequest* wfbViewConfig() { return _wfb(QStringLiteral("view-config")); }
    Q_INVOKABLE PXLABSRequest* wfbListNics()   { return _wfb(QStringLiteral("list-nics")); }

    Q_INVOKABLE PXLABSRequest* wfbSetNics(const QString& nics)
    {
        return _run({_name, QStringLiteral("wfb"), QStringLiteral("set-nics"),
                     QStringLiteral("--nics"), nics});
    }

    // Mode switch that carries per-mode RF profiles. wfb-rlyctl alone only
    // enables/disables units — both modes share one wifibroadcast.cfg, so RF
    // settings would otherwise follow you across the switch. This snapshots the
    // mode being left and restores the one being entered (cluster defaults to
    // the conservative stbc=0/ldpc=0/mcs=0 baseline on first use).
    // Prefer this over wfbSwitch() for user-facing buttons.
    // mode: "standalone" | "cluster"
    Q_INVOKABLE PXLABSRequest* wfbModeSwitch(const QString& mode)
    {
        return _run({QStringLiteral("wfb-config"), QStringLiteral("mode-switch"),
                     QStringLiteral("--target"), _name,
                     QStringLiteral("--mode"),   mode});
    }

    Q_INVOKABLE PXLABSRequest* wfbModeProfiles()
    {
        return _run({QStringLiteral("wfb-config"), QStringLiteral("mode-profiles"),
                     QStringLiteral("--target"), _name});
    }

    // mode: "standalone" | "cluster"
    Q_INVOKABLE PXLABSRequest* wfbSwitch(const QString& mode)
    {
        return _run({_name, QStringLiteral("wfb"), QStringLiteral("switch"),
                     QStringLiteral("--mode"), mode});
    }

private:
    PXLABSRequest* _wfb(const QString& sub)
    {
        return _run({_name, QStringLiteral("wfb"), sub});
    }
};

// ---------------------------------------------------------------------------
// PXLABSApi — the `Pxlabs` singleton. Owns the bus and the two node facades.
class PXLABSApi : public QObject
{
    Q_OBJECT

    Q_PROPERTY(PXLABSCompanionNode* companion  READ companion  CONSTANT)
    Q_PROPERTY(PXLABSRelayNode*     relay       READ relay      CONSTANT)
    Q_PROPERTY(bool radioActive READ radioActive NOTIFY busyChanged)
    Q_PROPERTY(QString station READ station NOTIFY stationChanged)   // active ground station: "relay" | "wsl"
    Q_PROPERTY(bool                 busy        READ busy       NOTIFY busyChanged)
    Q_PROPERTY(QString              cliPath     READ cliPath    NOTIFY cliPathChanged)
    Q_PROPERTY(QString              pythonPath  READ pythonPath NOTIFY pythonPathChanged)

public:
    explicit PXLABSApi(QObject* parent = nullptr);

    PXLABSCompanionNode* companion() const { return _companion; }
    PXLABSRelayNode*     relay()     const { return _relay; }
    bool radioActive() const { return _bus->radioActive(); }
    Q_INVOKABLE void confirmRecovery(int id, bool allowed) { _bus->confirmRecovery(id, allowed); }
    // Monotonic milliseconds (never jumps with the PC clock). AutoNav keep-alive timing (Codex R14E-2).
    Q_INVOKABLE double monoMs() const
    {
        static QElapsedTimer t;
        if (!t.isValid()) t.start();
        return static_cast<double>(t.elapsed()) + 1.0;
    }
    bool                 busy()      const { return _bus->busy(); }
    QString              cliPath()   const { return _bus->cliPath(); }
    QString              pythonPath() const { return _bus->pythonPath(); }

    // Top-level (node-agnostic) commands.
    Q_INVOKABLE PXLABSRequest* status(bool background = false)
    {
        return _bus->enqueue({QStringLiteral("status")},
                             background ? PXLABSRequest::Background : PXLABSRequest::Interactive);
    }
    Q_INVOKABLE PXLABSRequest* configShow()
    {
        return _bus->enqueue({QStringLiteral("config"), QStringLiteral("show")});
    }
    // Is the companion's secondary (non-WFB) route alive? Gates TIER2 changes.
    Q_INVOKABLE PXLABSRequest* wfbCfgCheckSecondary()
    {
        return _bus->enqueue({QStringLiteral("wfb-config"), QStringLiteral("check-secondary")});
    }
    // Paired configuration, companion first. Lost confirmation can leave
    // either end uncertain. Verify both sides before another change.
    Q_INVOKABLE PXLABSRequest* wfbCfgSetBoth(const QString& params, bool dangerAck = false,
                                             int timeoutS = 60)
    {
        QStringList args { QStringLiteral("wfb-config"), QStringLiteral("set-both"),
                           QStringLiteral("--params"),  params,
                           QStringLiteral("--timeout"), QString::number(timeoutS) };
        if (dangerAck) {
            args << QStringLiteral("--danger-ack");
        }
        return _bus->enqueue(args);
    }
    // opts: JS object keyed by CLI flag name without the leading "--", e.g.
    //   { "primary-ip": "10.5.6.101", "username": "pi", "companion-password": "…" }
    // Unknown keys are ignored; values are passed verbatim as QProcess args.
    Q_INVOKABLE PXLABSRequest* configSet(const QVariantMap& opts);

    // Ground stations. Exactly one is active; its addresses are the ones every command uses.
    QString station() const { return _station; }
    Q_INVOKABLE PXLABSRequest* stationGet() { return _bus->enqueue({QStringLiteral("station"), QStringLiteral("get")}); }
    Q_INVOKABLE PXLABSRequest* stationUse(const QString& name);
    Q_INVOKABLE PXLABSRequest* wslStatus() { return _bus->enqueue({QStringLiteral("station"), QStringLiteral("wsl-status")}); }
    Q_INVOKABLE PXLABSRequest* wslRepair() { return _bus->enqueue({QStringLiteral("station"), QStringLiteral("wsl-repair")}); }
    Q_INVOKABLE PXLABSRequest* wslLogs(const QString& service)
    {
        return _bus->enqueue({QStringLiteral("station"), QStringLiteral("wsl-logs"), QStringLiteral("--service"), service});
    }
    Q_INVOKABLE PXLABSRequest* wslService(const QString& service, const QString& what)   // start | stop | restart
    {
        return _bus->enqueue({QStringLiteral("station"), QStringLiteral("wsl-service"),
                              QStringLiteral("--service"), service, QStringLiteral("--do"), what});
    }

    // Settings passthrough (shares storage with the legacy PXLABSRunner).
    Q_INVOKABLE void setCliPath(const QString& path)    { _bus->setCliPath(path); }
    Q_INVOKABLE void setPythonPath(const QString& path) { _bus->setPythonPath(path); }
    // SHA-256 (hex) of a local file given as path or file:// URL; "" = not readable.
    Q_INVOKABLE QString fileSha256(const QString& url) const {
        QFile f(url.startsWith(QStringLiteral("file:")) ? QUrl(url).toLocalFile() : url);
        QCryptographicHash h(QCryptographicHash::Sha256);
        if (!f.open(QIODevice::ReadOnly) || !h.addData(&f)) return QString();
        return QString::fromLatin1(h.result().toHex());
    }
    Q_INVOKABLE void abort() {}   // no-op: the queue makes manual aborts unnecessary

signals:
    void recoveryRequested(int id, const QString& action);
    void outcomeWarning(const QString& reason);
    void busyChanged();
    void cliPathChanged();
    void pythonPathChanged();
    void stationChanged();

private:
    static QString _readStation();
    void _stationMayHaveChanged(bool reconnect);

    QString              _station   = _readStation();
    PXLABSCommandBus*    _bus       = nullptr;
    PXLABSCompanionNode* _companion = nullptr;
    PXLABSRelayNode*     _relay     = nullptr;
};
