# G-Control 4 — Ground Station (Relay / WSL): Future Work

| Field | Value |
|---|---|
| Document | PXL-GC-FW-001 |
| Revision | A (draft for operator review) |
| Date | 2026-12-26 |
| Status | **PARKED by the operator on 2026-12-26 until the indoor work is finished.** Not in the application |
| Draft code | branch `future/ground-station`, commit `e0fefdde6`, based on `f3ab871f6`. **Not built, not tested, not reviewed** |
| Applies to | G-Control 4.0.0, `E:\g-control-5.1.5` |
| Author | WSL Claude, from the discussion with the operator on 2026-12-26 |
| Approval | Vinoth (PXLABS) — pending |
| Related | PXL-GC-UM-001 (manual, §13.45); PXLABS-WSLGS-002 `NEW_SYSTEM_SETUP.md` and `system_wsl_gs.md` (repo `WSL_Ground_Station_Pxlabs`) |

### Revision history
| Rev | Date | Change |
|---|---|---|
| A | 2026-12-26 | First issue |

---

## 1. Purpose

1.1 PXLABS has two ground stations that carry the radio link (WFB) to a vehicle:
- **Relay Station**: a separate computer with the radio. This PC joins its network.
- **WSL Station**: the Alfa radio card is plugged into this PC and runs in its Linux (WSL).

1.2 G-Control knows only a "Relay". The WSL Station works today only because its addresses are typed into the relay fields. Changing the station means typing all addresses again, the page is called "Relay Control", and the services of the WSL Station are not shown.

1.3 Goal: one page for both stations, one press to change, and later the setup of a new PC from G-Control.

## 2. Operator requirements

| # | Requirement | Source |
|---|---|---|
| R1 | The page is called **Ground Station** and holds both stations, each with an enable / disable slide switch | operator |
| R2 | Only the settings of the enabled station are shown below | operator |
| R3 | The page shows which services run for the WSL Station | operator |
| R4 | The Connection page shows both stations with their own IP settings | operator |
| R5 | G-Control holds the scripts needed to set up the WSL Station, so that any PC is easy to set up | operator |
| R6 | No native QGroundControl function is affected | operator |
| R7 | One Codex review of the result | operator |
| R8 | Every section has an **About** with its full details; a main About page points to every section | operator |
| R9 | Only **one** station is active at a time | proposed by Claude, accepted by the operator |

## 3. Design

### 3.1 One active station (R1, R9)
3.1.1 Both stations send telemetry and video to the same ports of G-Control. With two active, data arrives twice and a command can go to the wrong station. Switching one on therefore switches the other off.

3.1.2 To the Relay: the radio of the WSL Station is stopped **first**, then the addresses change. If the radio cannot be stopped, nothing is changed.

3.1.3 To WSL: the addresses change, then the radio link and its services start. The radio needs up to a minute.

3.1.4 Switching is refused while a vehicle is armed. If the vehicle is not connected, the operator is asked first, because switching is also the way to bring back a lost link.

> **CAUTION** — G-Control cannot turn the Relay Station off. Switch off its power when the WSL Station is used.

> **NOTE** — After a restart of WSL its radio starts again by itself, also when the Relay is active. The page must show a warning then.

### 3.2 Addresses (R4)

| | Relay Station | WSL Station |
|---|---|---|
| Companion | `10.5.6.101`, port `2222`, user `roz` | `127.0.0.1`, port `2222`, user `roz` |
| Station | `10.5.6.101`, port `22`, user `vind-admin` | `127.0.0.1`, port `2200`, user `pxlabs` |

3.2.1 File: `%APPDATA%\PXLABS\G-Control4\ssh_config.json`. The existing keys (`primary_ip`, `relay_ip`, …) are always the **active** station, so every existing command stays unchanged. New keys: `station` (active name) and `stations` (one set of addresses each).

3.2.2 A file without the new keys is read as WSL when `relay_ip` is this PC, else as Relay. Passwords stay in the Windows password store, one per user name.

### 3.3 Services of the WSL Station (R3)

State on the operator's PC, 2026-12-26:

| Service | Job | State |
|---|---|---|
| `wifibroadcast@gs.service` | radio link to the vehicle | running |
| `wifibroadcast-cluster@gs.service` | radio link, cluster mode | stopped |
| `mavlink.router.service` | telemetry to G-Control and the tracker | running |
| `pxlabs-companion-ssh-fwd.service` | commands to the companion (`127.0.0.1:2222`) | running |
| `pxlabs-wfb-driver.service` | loads the Alfa driver, runs once | done |
| `pxlabs-wfb-watchdog.service` | resets the card when it stops receiving | running |
| `pxlabs-alfa-attach-guard.service` | connects the card again after sleep | running |
| `antenna-tracker.service` | antenna tracker | stopped |

3.3.1 Windows side: the logon task `PXLABS Alfa auto-attach` gives the card to WSL.

3.3.2 G-Control controls these services with `wsl.exe` as root: no password and no network. Tried read-only on 2026-12-26: answer in 0.4 s. The radio settings (WFB Config, mode, cards) still use SSH and the stored password.

3.3.3 Controls: start, stop, restart, logs, card and driver state, and **Repair link**. The repair starts what is stopped and resets the receiver; it never stops or restarts a working radio link.

3.3.4 The WSL Station has no reboot / shutdown button: that would stop the Linux of this PC. The System Control panel shows **Repair link** instead.

### 3.4 About pages (R8)
3.4.1 Every PXLABS settings page has a button **About this page**: purpose, important points, manual section.

3.4.2 The page **About G-Control** shows version, build, active station, and every section with a button that opens it. It also covers the parts without a settings page: System Control panel and chips, indoor maps, AutoNav.

3.4.3 All texts are in one file (`PXLABSAboutTexts.qml`).

### 3.5 Setup of a new PC (R5) — not started
3.5.1 The scripts exist in the repo `WSL_Ground_Station_Pxlabs` (about 6 MB): `Windows_files` (`setup_host.ps1`) and `scripts/install_wsl_gs.sh`, which has a read-only `--check`. G-Control can carry them.

3.5.2 To solve first:

| Item | Today | Needed |
|---|---|---|
| USB port of the card | fixed `2-2` | found by the card's id `0bda:8812` |
| Linux user | fixed `pxlabs` | checked by the setup |
| WSL kernel | driver built only for `6.6.87.2` | version checked, clear message |
| Ethernet name | fixed `Ethernet` | chosen or found |
| Radio key | in the repo | selected by the operator, not packed in G-Control |
| Administrator rights | operator starts the scripts | G-Control shows each step, the operator presses and approves |

## 4. Work order

| Step | Content | State |
|---|---|---|
| 1 | Ground Station and Connection pages, switch, About pages | draft written |
| 2 | WSL services, card state, Repair link | draft written |
| 3 | **Check this PC**: changes nothing, lists what is missing | not started |
| 4 | Guided setup, tested on a second PC | not started |

## 5. Draft code

| Part | File |
|---|---|
| Commands `station get / use / wsl-status / wsl-service / wsl-logs / wsl-repair`, addresses per station | `tools/pxlabs_cli.py` |
| Rules: when a command is allowed, time limits | `src/Utilities/PXLABSCommandBus.cc` |
| Active station, reconnect of the live streams after a switch | `src/Utilities/PXLABSApi.*`, `PXLABSStream.h`, `PXLABSLinkMonitor.h` |
| Logic of the pages | `src/AppSettings/PXLABSStation.qml` |
| Pages | `GroundStationControl.qml` (was `RelayControl.qml`), `ConnectionControl.qml`, `PXLABSAbout*.qml` |
| Chip text `WSL` / `Relay`, System Control panel | `PXLABSIndicators.qml`, `FlyViewCustomLayer.qml` |

### 5.1 Known open points in the draft
- 5.1.1 `PxlabsLink.reconnect()` exists but nothing calls it: the `AIR` / `WFB` chips can stay on the old station after a switch.
- 5.1.2 An empty secondary address is not saved, so an old one cannot be deleted (same as today).
- 5.1.3 If the vehicle is not connected, the operator is asked twice (page and command rule).
- 5.1.4 The WSL Linux name is `Ubuntu-24.04` unless `wsl_distro` is set in the file by hand.
- 5.1.5 The new pages have never been opened. Shared files (toolbar, Fly View, command rules) are changed: check for side effects.

## 6. To continue
1. Bring `future/ground-station` up to date with the then current feature branch.
2. Close §5.1.
3. Write tests: commands with a simulated WSL, page logic with the simulated command bus. Run all existing tests.
4. Build G-Control and the command program; check with pictures.
5. Codex review, fix the findings, then manual PXL-GC-UM-001.
6. Operator test, §7.

## 7. Acceptance checklist

| # | Check | Result |
|---|---|---|
| 7.1 | First start with the old settings file: the right station is active, the link works, nothing typed | |
| 7.2 | WSL → Relay: the WSL radio is off, chips and commands use the Relay | |
| 7.3 | Relay → WSL: link back without typing | |
| 7.4 | Switch refused while a vehicle is armed | |
| 7.5 | Card pulled out: clear message. Plugged in again: Repair link brings the link back | |
| 7.6 | After a PC restart the same station is active | |
| 7.7 | WSL not installed: clear message, the Relay still works | |
| 7.8 | Every About opens; the main About opens every page | |
| 7.9 | Native functions: Plan View, parameters, video, arming, application settings unchanged | |
