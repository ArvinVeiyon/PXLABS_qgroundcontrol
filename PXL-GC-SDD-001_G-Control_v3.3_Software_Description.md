# G-Control v3.3 — Software Description Document

| Field | Value |
|---|---|
| Document No. | PXL-GC-SDD-001 |
| Revision | A — initial issue |
| Date | 2026-12-22 |
| Product | G-Control (PXLABS ground control station, Windows) |
| Baseline described | Release **v3.3.1** (tag `PXLABS-v3.3.1`, `8c49a83`) plus the later dev commits up to `203e63e` on `feature/PXLABS-gs-profile-switch` |
| Upstream base | QGroundControl **v5.0.8** (`e0816c9`, tag `qgc-v5.0.8-base`) |
| Source | `E:\qgc-pxlabs` (WSL `/mnt/e/qgc-pxlabs`), GitHub fork of QGroundControl (PXLABS) |
| Installed copy | `C:\Program Files\G-Control` (operator PC). Its CLI is from 2026-07-27, so it is at v3.3.0/3.3.1 level |
| Installer archive | `PXLABS_Projects\Software\G-Control\G-Control-Setup-v3.3.1.exe` |
| Author | WSL Claude for Vinoth Pandiyan |
| Successor | G-Control 4.0.0 on QGC 5.1.5. See `~/codex_handoff/2026-12-22_G-Control-5.1.5_review/G-Control-5.1.5_REVIEW_AND_HANDOFF.md` (PXL-GC-REV-515-001) |

> NOTE: This document describes the old version (v3.3.x) as it is, so that later updates can be checked against it. It does not change the software. In-repo detail documents are listed in §12.

---

## 1. Purpose and scope

G-Control is QGroundControl with PXLABS additions for the **Vind-Roz rover/drone** system. Besides the standard QGC functions (MAVLink telemetry, Fly/Plan/Analyze views, video, parameters), it lets one operator:

- manage the **companion computer** (Vind-Roz / Terra): power, systemd services, cameras, Wi-Fi temperature, SSH terminal;
- manage the **relay station** (Vind-Rly): power, services, WFB-NG Standalone/Cluster mode, NIC selection;
- edit the **WFB-NG radio configuration** on both ends safely (watchdog-guarded, auto-rollback);
- watch **live WFB link health** in the toolbar and open the WFB Link Monitor app.

This document covers the PXLABS additions only. Upstream QGC behaviour is not described.

---

## 2. System context

```
 Operator PC (Windows)                          Vehicle side
 ┌──────────────────────────────┐   WFB-NG    ┌───────────────────────┐
 │ G-Control.exe (QGC 5.0.8)    │◄──────────► │ Relay (Vind-Rly)      │
 │  ├─ QML pages / Fly View     │  (via relay │  wfb-ng, mavlink fwd   │
 │  ├─ Pxlabs facade (C++)      │   station)  │  8103 JSON stats feed  │
 │  │   └─ PXLABSCommandBus ────┼── QProcess ─┤                       │
 │  │        └─ tools\pxlabs_cli.exe ── SSH ──┼─► Companion (Vind-Roz)│
 │  └─ PXLABSLinkMonitor ── TCP 8103 ─────────┤   PX4 FC via uXRCE    │
 │ tools\wfb-link-monitor\ (PyQt app)         └───────────────────────┘
 └──────────────────────────────┘
```

- **MAVLink and video** use the standard QGC links (UDP). See `ARCHITECTURE.md` §Data Flows.
- **Control plane:** every companion or relay action is one run of `pxlabs_cli.exe`, which opens an SSH session with paramiko, runs the command (with sudo where needed) and prints the result.
- **Link telemetry:** a direct TCP client in the app reads the relay's wfb-ng JSON feed on port 8103.

---

## 3. Software components

| # | Component | Location (repo) | Language | Role |
|---|---|---|---|---|
| C1 | `Pxlabs` facade | `src/Utilities/PXLABSApi.h/.cc` | C++ | QML singleton with typed operations: `Pxlabs.companion.*`, `Pxlabs.relay.*`, `Pxlabs.status()`, `configSet()`, `wfbCfgSetBoth()` |
| C2 | Command bus | `src/Utilities/PXLABSCommandBus.h/.cc` | C++ | One `QProcess` plus a queue. Every call returns a `PXLABSRequest` (id, output, active, complete, `succeeded`/`failed` signals). Interactive requests preempt a running Background poll; duplicate Background polls coalesce; arguments pass as a `QStringList` (no shell) |
| C3 | Legacy runner | `src/Utilities/PXLABSCommandRunner.h/.cc` | C++ | `PXLABSRunner` singleton from before v3.1. Kept registered for rollback; no longer used by any QML |
| C4 | Link monitor | `src/Utilities/PXLABSLinkMonitor.h/.cc` | C++ | `PxlabsLink` singleton. TCP client to relay `relay_ip:8103`, scores per-stream RSSI/SNR/loss into link quality, and launches the WFB Link Monitor app |
| C5 | Settings pages | `src/UI/AppSettings/{ConnectionControl,PXLABSSettings,CompanionControl,RelayControl,WFBConfig}.qml`, `PXLABSPagesModel.qml` | QML | Five PXLABS pages under App Settings → "System" |
| C6 | System Settings view | `src/QmlControls/SystemSettings.qml`, `src/UI/MainWindow.qml` | QML | A top-level "System Settings" entry in the view menu that hosts the same pages |
| C7 | Fly View overlay | `src/FlightDisplay/FlyViewCustomLayer.qml` | QML | Collapsible right-hand **System Control** panel (companion/relay power, WFB mode) and **camera panel** |
| C8 | Toolbar chips | `src/QmlControls/FlyViewToolBar.qml` | QML | AIR, WFB link, Conn, AIR TX and PXLABS chips |
| C9 | CLI | `tools/pxlabs_cli.py` → `pxlabs_cli.exe` (PyInstaller onefile, `tools/pxlabs_cli.spec`) | Python 3 | SSH bridge that does all remote work |
| C10 | WFB cfg apply helper (reference copy) | `tools/reference/wfb-cfg-apply` | bash | Device-side script: apply `wifibroadcast.cfg` with a watchdog and roll back unless confirmed |
| C11 | WFB Link Monitor | `build_clean\Release\tools\wfb-link-monitor\` (prebuilt; source `E:\wfb-link-monitor`) | Python/PyQt | Detailed link graphs. Single instance; closes with G-Control |
| C12 | Installer | `installer/G-Control-Setup.nsi`, `EnvVarUpdate.nsh` | NSIS 3 | Windows setup EXE (§9) |

QML registration (`src/QGCApplication.cc`, module `QGroundControl.PXLABS 1.0`): `Pxlabs`, `PxlabsLink`, `PXLABSRunner` (singletons); `PXLABSRequest`, `PXLABSNode`, `PXLABSCompanionNode` and `PXLABSRelayNode` (uncreatable types).

---

## 4. User functions

### 4.1 Settings pages

| Page | Main functions |
|---|---|
| **Connection** | Primary and secondary companion IP/port, username, companion password, relay IP/SSH port/username/password. Saved by `config set`: IPs go to `ssh_config.json`, passwords to the Windows Credential Manager. Toolbar poll toggles (Wi-Fi temperature, connection status) |
| **PXLABS** | CLI path (default `tools\pxlabs_cli.exe`), Python path (development mode with `.py`), `status` check |
| **Companion** | Reboot and shutdown (inline confirm), SSH terminal, Wi-Fi temperature, cameras group (inventory, Set Primary / Set PiP / Rename alias, "show all nodes"), advanced camera params (device → format → resolution → FPS cascade from a live query), systemd services (refresh/start/stop/restart/enable/disable; defaults include `mavlink.router`, `wifibroadcast@drone`, `microxrce-agent`, `ros2_px4_translation_node`, `rc_control_node`) |
| **Relay Control** | Reboot and shutdown (inline confirm), SSH terminal, WFB refresh/status/logs/view-config, NIC list and set, **Standalone/Cluster mode switch** (`wfb-config mode-switch`, which carries per-mode RF profiles), relay services |
| **WFB Config** | Load companion and relay `wifibroadcast.cfg`, edit parameters, per-side TX power, live radio tuning (STBC, LDPC, MCS, short GI, bandwidth; LDPC gated by card detection), Save to one side or **apply to both** (`set-both`), Try Live with auto-revert, Restore Default, secondary-link check required before channel/bandwidth changes |

### 4.2 Fly View
- **System Control panel** (resizable, collapsible): Companion Restart/Shutdown and Relay Restart/Shutdown, each with a Yes/No dialog; WFB **Standalone/Cluster** buttons with an active marker and a re-check of the mode 4 s after a switch; status line.
- **Camera panel:** live camera list (● primary, ◪ PiP, ⚠ role_lock), PRI and PIP/✕PIP per camera, refresh. It re-syncs every 60 s, because RC CH9 can switch cameras outside G-Control.

### 4.3 Toolbar chips
| Chip | Source | Meaning |
|---|---|---|
| AIR | `PxlabsLink` | Vehicle-side WFB RX quality |
| WFB link | `PxlabsLink` | Ground-side link quality. Click opens the WFB Link Monitor |
| Conn | `Pxlabs.status()` poll (optional) | Companion/relay reachability |
| AIR TX | `PxlabsLink` | Vehicle TX stats |
| PXLABS | `Pxlabs.companion.wifiTemp()` poll (optional) | Companion Wi-Fi card temperature |

---

## 5. CLI reference (`pxlabs_cli.exe`, v2.2)

General form: `pxlabs_cli.exe <group> <action> [options]`. Exit code 0 means success. Output is text, or JSON where noted.

| Group | Actions | Key options |
|---|---|---|
| `companion` | `front-switch`, `bottom-switch`, `split-front-bottom`, `split-bottom-front`, `camera-list` (JSON), `camera-set-alias`, `camera-apply`, `camera-query`, `camera-params`, `wifi-temp`, `capture-front`, `capture-bottom`, `reboot`, `shutdown`, `ssh-terminal` | `--swap`, `--all`, `--id`, `--name`, `--primary`, `--secondary`, `--device`, `--resolution`, `--fps`, `--format` |
| `relay` | `reboot`, `shutdown`, `ssh-terminal`, `wfb {refresh, switch, status, logs, view-config, list-nics, set-nics}` | `--mode standalone/cluster`, `--nics` |
| `services` | `refresh`, `start`, `stop`, `restart`, `enable`, `disable` | `--target companion/relay` (required), `--service` |
| `wfb-config` | `get`, `params`, `set`, `set-both`, `restore-default`, `confirm`, `check-secondary`, `radio-get`, `radio-set`, `nic-info`, `mode-switch`, `mode-profiles` | `--target`, `--mode`, `--params "section.key=value,…"`, `--danger-ack`, `--timeout` (watchdog, default 60 s), `--stream`, `--stbc`, `--ldpc`, `--mcs-index`, `--short-gi`, `--bandwidth`, `--revert-after` |
| `status` | — | Reachability of companion and relay |
| `config` | `show`, `set` | `--primary-ip/-port`, `--secondary-ip/-port`, `--username`, `--companion-password`, `--relay-ip`, `--relay-ssh-port`, `--relay-username`, `--relay-password` |

The relay WFB control script on the device is `/usr/local/sbin/wfb-rlyctl`.

**`set-both` sequence** (matched-ends guarantee): the companion applies first with an unconfirmed watchdog of `2×timeout+60` s, then the relay applies with a `timeout` s watchdog, then the CLI checks that the link is back and confirms both. If any step fails, both ends roll back to the previous config on their own.

---

## 6. Configuration and stored data

| Item | Location | Notes |
|---|---|---|
| CLI connection config | `<install>\config\ssh_config.json` (keys: `primary_ip`, `primary_port`, `secondary_ip`, `secondary_port`, `username`, `relay_ip`, `relay_ssh_port`, `relay_username`) | Path is `exe.parents[1]/config`. Built-in defaults if missing: companion `10.5.6.100:2222 roz`, relay `10.5.6.100:22 vind-admin`. The installer does not overwrite an existing file, and uninstall keeps it |
| Passwords | Windows Credential Manager, service `Drone-Control`, keyed by username; or env `PXLABS_COMPANION_PASSWORD` / `PXLABS_RELAY_PASSWORD` | Never stored in the JSON file |
| App settings | `%APPDATA%\QGroundControl\G-Control Daily.ini` | The old build is a **Daily** build (`QGC_STABLE_BUILD=OFF`), so its name is "G-Control Daily". Keys: `PXLABS/cliPath`, `PXLABS/pythonPath`, `PXLABSLinkMonitor/host,port` (8103), toolbar poll toggles, panel positions, plus all standard QGC settings (including video `streamEnabled`) |
| WFB Link Monitor path | QSettings key, fallback `E:/wfb-link-monitor` (development machines only) | |
| Environment | `GST_PLUGIN_PATH` (HKCU) = `<install>\gstreamer-plugins` | Set by the installer and removed on uninstall |

> CAUTION: The operator's current connection values (relay-mode IPs) live in `ssh_config.json` and in the Credential Manager. Any update must carry them over unchanged.

---

## 7. Command handling rules (design contract)

1. QML never builds shell strings. It calls typed `Pxlabs` methods, which pass an argument list to `QProcess`.
2. Only one CLI process runs at a time. Every call is queued and never rejected.
3. Priority: **Interactive** (user clicks) goes ahead of **Background** (polls) and kills a running poll. Duplicate polls are merged.
4. Each request reports only to the caller that made it (`PXLABSRequest` signals).
5. Remote changes to radio config always go through the device-side watchdog (`wfb-cfg-apply`), so a bad config rolls itself back.

Known limits of v3.3.x (tracked for the successor; see PXL-GC-REV-515-001 §5–7):
- no per-command timeout, and `abort()` is a no-op;
- queue order can reverse during preemption;
- no armed-vehicle checks on power, service and WFB actions;
- the Fly View WFB mode switch has no confirmation;
- passwords are passed on the CLI command line;
- SSH accepts any host key;
- link staleness is global, not per stream.

---

## 8. Build (development)

| Item | Value |
|---|---|
| Toolchain | Visual Studio 2022 x64, Qt **6.8.3** msvc2022_64 (`E:\Qt\6.8.3`), CMake, GStreamer (QGC 5.0.8 default) |
| Build folder | `E:\qgc-pxlabs\build_clean` (built through `subst Z:` → `Z:\build_clean`) |
| CMake cache | `QGC_APP_NAME=G-Control`, `QGC_ORG_NAME=QGroundControl`, `QGC_STABLE_BUILD=OFF` |
| Build script | `build_run.bat` (incremental build of target `G-Control`, then `deploy_dlls.bat`) |
| CLI exe | `pyinstaller tools\pxlabs_cli.spec` → copy to `build_clean\Release\tools\` (needs `paramiko`, `keyring`) |
| Version | From the git tag. The fork's patched `cmake/Git.cmake` reads `X.Y.Z` from tags such as `PXLABS-v3.3.1` |

> NOTE: The build helpers (`build_*.bat`, `run_*.ps1`, `deploy_dlls.bat`) are not tracked in git. Keep them together with the repo.

---

## 9. Installation

- Run `installer\G-Control-Setup-v3.3.1.exe` (needs admin rights). It installs to `C:\Program Files\G-Control`.
- Contents: `G-Control.exe`, Qt DLLs and plugin folders, `qml\`, `gstreamer-plugins\`, `tools\pxlabs_cli.exe`, `tools\wfb-link-monitor\`, `config\ssh_config.json` (only if none exists).
- Shortcuts: Start menu and desktop. Add/Remove Programs entry `G-Control`, publisher PXLABS.
- Uninstall removes the program files and `GST_PLUGIN_PATH`. It keeps `config\`.
- Building the installer: `makensis installer\G-Control-Setup.nsi`. It reads from `..\build_clean\Release`, and `APP_VERSION` is set in the `.nsi`.

---

## 10. Release history

| Version | Tag | Date | Summary |
|---|---|---|---|
| v2.1.0 | `PXLABS-v2.1.0` | 2026-03-20 | First PXLABS release: Companion/Relay/Connection pages, CLI |
| v2.2.0 | `PXLABS-v2.2.0` | 2026-03-22 | Windows setup EXE, CLI path resolution, PyInstaller config |
| v2.2.1 | `PXLABS-v2.2.1` | 2026-06-04 | CLI shutdown/ssh-terminal fixes, NSIS 3.11, Fly View panel responsiveness |
| v3.0.0 | `PXLABS-v3.0.0` | 2026-06-14 | Relay services per-target lists, Fly View shutdown acknowledgement, camera param dropdowns |
| v3.1.0 | `PXLABS-v3.1.0` | 2026-07-11 | `Pxlabs` facade + command bus (priority, correlation, no shell); Git.cmake version fix |
| v3.2.0 | `PXLABS-v3.2.0` | 2026-07-12 | WFB config editor (watchdog, set-both), AIR/WFB link chips, bundled WFB Link Monitor |
| v3.3.0 | `PXLABS-v3.3.0` | 2026-07-19 | Multi-camera inventory, aliases, primary/PiP panel |
| v3.3.1 | `PXLABS-v3.3.1` | 2026-07-28 | Installer for the camera-outage fix (`a8cb2ae`) |
| dev | `203e63e` (untagged) | 2026-08-08 | Per-side RF settings, live radio tuning, card detection for LDPC gating, per-mode RF profiles. **Not released as an installer** |

Release branches and tags are frozen. Development continues on new branches.

---

## 11. Interfaces that a successor must keep

| Interface | Contract |
|---|---|
| CLI argument vocabulary (§5) | QML and the facade depend on it. Add commands; do not rename them |
| `ssh_config.json` keys (§6) | Carry them over on upgrade |
| Credential Manager service `Drone-Control` | Existing saved passwords keep working |
| Relay feed TCP 8103 JSON | Used by `PxlabsLink` and the WFB Link Monitor |
| Device scripts `wfb-rlyctl`, `wfb-cfg-apply` | Owned on the device (Terra/relay repos) |
| QML API `QGroundControl.PXLABS` | `Pxlabs`, `PxlabsLink`, `PXLABSRequest` signals |

---

## 12. Related documents

| Document | Location |
|---|---|
| System architecture | `E:\qgc-pxlabs\ARCHITECTURE.md` |
| Development notes (sessions, decisions) | `E:\qgc-pxlabs\DEVELOPMENT.md` |
| PXLABS change list and file map | `E:\qgc-pxlabs\PXLABS_CHANGES.md` |
| WFB config editor design | `E:\qgc-pxlabs\WFB_CONFIG_EDITOR.md` |
| WFB link telemetry | `E:\qgc-pxlabs\WFB_LINK_TELEMETRY.md` |
| Bug records | `E:\qgc-pxlabs\BUG_FIX.md`, `BUG_FIX_companion_relay.md` |
| Successor review (5.1.5) | `~/codex_handoff/2026-12-22_G-Control-5.1.5_review/G-Control-5.1.5_REVIEW_AND_HANDOFF.md` |

---

## 13. Acceptance checklist for any future update (regression baseline)

- [ ] All five PXLABS settings pages open and show the saved connection values.
- [ ] `status` from the PXLABS page reports the companion and relay correctly.
- [ ] Companion and relay Restart/Shutdown each ask for confirmation, then send the command (test against a bench unit only).
- [ ] Services: refresh lists the per-target services; start/stop act on the selected one.
- [ ] Camera panel lists cameras with ●/◪ markers; PRI/PIP apply; alias rename survives a refresh.
- [ ] WFB Config loads both sides; Try Live auto-reverts; set-both keeps both ends matched; a failed apply rolls back.
- [ ] Standalone/Cluster switch applies the per-mode RF profile; the Fly View marker follows.
- [ ] AIR/WFB chips show live quality; clicking opens the WFB Link Monitor (single instance).
- [ ] Interactive clicks run while a background poll is active (the poll is preempted).
- [ ] Upgrade keeps `ssh_config.json`, the saved passwords and the app settings.
