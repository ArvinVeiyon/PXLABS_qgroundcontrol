# G-Control 4 — User and Technical Manual

| Field | Value |
|---|---|
| Document | PXL-GC-UM-001 |
| Revision | B (draft for operator review) |
| Date | 2026-12-24 |
| Applies to | G-Control 4.0.0, tag `PXLABS-v4.0.0-rc8` (commit `9c29d0587`) and later local builds |
| Base | QGroundControl 5.1.5 (tag `qgc-v5.1.5-base`) |
| Source | `E:\g-control-5.1.5` (branch `feature/g-control-5.1.5`); GitHub `ArvinVeiyon/PXLABS_qgroundcontrol`, branch `feature/PXLABS-qgc-v5.1.5-migration` |
| Author | WSL Claude (from the source code and the 2026-12-22 … 2026-12-24 bench sessions) |
| Approval | Vinoth (PXLABS) — pending |
| Related | PXL-GC-REL-400-RC7 (release note), PXL-GC-SDD-001 (v3.3 software description), companion `rover-map` contract v1 |

### Revision history
| Rev | Date | Change |
|---|---|---|
| A | 2026-12-24 | First issue. Common manual for G-Control 4; Indoor chapter (§6) written in full. Outdoor AutoNav (§7) recorded as agreed design, not built. |
| B | 2026-12-24 | §6.10: rover command names and behaviour from the companion reply (`2026-12-24_reply_start_sequence_and_nav_commands.md`); §13 open items updated. |

---

## 1. Scope

1.1 This manual covers the operation of G-Control 4 and the technical details needed to maintain it. G-Control is the PXLABS ground control station, based on QGroundControl 5.1.5. It is one application for all PXLABS vehicles.

1.2 Standard QGroundControl functions (Plan View, parameters, vehicle setup, analyse tools) work as in upstream QGroundControl and are not repeated here. This manual describes the PXLABS additions only.

1.3 Feature status at this revision:

| Feature | Vehicle | Status |
|---|---|---|
| WFB link chips, relay, companion recovery tools | all | Released (RC6/RC7) |
| Indoor mapping: record, build, list, view maps | rover | Built, bench-tested (RC7) |
| Live lidar view (mount-corrected, heading-up) | rover | Built, operator-checked 2026-12-24 |
| Fly View indoor map (Auto / Indoor / Outdoor), clean floor plan | rover | Built, operator-checked 2026-12-24 |
| Named places (stored on the rover) | rover | Built, operator-checked (5 places on `house_map_v5`) |
| Mission editor | rover | Built — **editor only, cannot run** |
| HOLD button | PX4 ground rover | Built — **disarmed smoke test pending** |
| AutoNav "Go here" panel | rover | Built — **Go button disabled** |
| Rover localisation on a saved map (`map_pose`) | rover | Not available (companion) |
| Autonomous drive (Go / Start / mission run) | rover | **Not built** — see §6.10 |
| Outdoor AutoNav | rover | Design agreed (§7), not built |

> **WARNING** — No function in this revision drives the rover autonomously. Every rover movement described in this manual is made by the operator in **Manual** mode with the RC transmitter.

---

## 2. Safety rules

2.1 The RC transmitter is the primary control. Keep it in hand, switched on, whenever the rover is powered.

2.2 The **RC kill switch (channel 12)** is the only stop that does not depend on the data link or on G-Control. Know where it is before every test.

2.3 Do not arm the rover in any autonomous mode (AutoNav, Mission, Return) until all of these tests have passed and are recorded:
- the throttle-drop test with the wheels off the ground (does the rover keep its last throttle when PX4 leaves AutoNav?)
- HOLD from G-Control: first disarmed, then armed with the wheels off the ground
- the outdoor safety tests: RC loss, kill switch, standoff

2.4 Mapping drives are done in **Manual** mode, slowly, with the operator watching the rover — not the screen.

2.5 **Installers are run by the operator only.** Builds are handed over with the install command; nobody installs on the operator's PC on their behalf.

---

## 3. Installation and first start

3.1 Installer files are kept in `PXLABS_Projects\Software\G-Control\` (`G-Control-Setup-v4.0.0-rcN.exe`). Each installer has a release note `PXL-GC-REL-400-RCN` with its SHA-256 and an install check.

> **NOTE** — At this revision the latest *installer* is RC7. RC8 exists as a source tag only. The operator decided to test the runtime first and build the installer afterwards.

3.2 Close G-Control before installing. G-Control 3.x can stay installed next to G-Control 4.

3.3 G-Control takes about **2.5 minutes** to open on the bench laptop. Do not start it a second time while it is opening: a second instance is refused.

3.4 On the first start on a PC, G-Control 4 imports the G-Control 3 settings (`Daily.ini`) into its own files:

| File | Contents |
|---|---|
| `%APPDATA%\PXLABS\G-Control.ini` | application settings, including all PXLABS view settings (§10.4) |
| `%APPDATA%\PXLABS\G-Control4\ssh_config.json` | companion and relay SSH addresses (no passwords) |
| `%LOCALAPPDATA%\PXLABS\G-Control4\maps\<sha256>\` | cached copies of saved maps (PNG + YAML) |

---

## 4. Connections and settings

4.1 **Settings → PXLABS** holds the companion and relay addresses.

| Setup | Companion | Relay |
|---|---|---|
| Bench, WFB through the laptop | `127.0.0.1` port `2222`, user `roz` | `127.0.0.1` port `2200`, user `pxlabs` |
| Field, with the relay station | `10.5.6.101` port `2222`, user `roz` | `10.5.6.101` port `22`, user `vind-admin` |

4.2 All indoor functions use the **companion SSH connection** and the bundled command-line tool `bin\tools\pxlabs_cli.exe`. Flight commands (arm, mode change, HOLD) use **MAVLink**, never SSH.

4.3 If FPV video is missing although the link is up, check `streamEnabled=true` in the settings file (§3.4).

---

## 5. Fly View — PXLABS additions

5.1 **Toolbar chips** (top right): `AIR` (air-unit link quality), `WFB` (ground link), `Comp` / `Relay` (SSH reachability), `Air-TX` (air radio temperature). A grey `––` means no data yet.

5.2 **MAP REC chip** — appears while a mapping recording runs. Clicking it reopens the recording window (§6.3).

5.3 **Map button** (top centre, rover only) — selects the Fly View map: *Auto*, *Indoor* or *Outdoor* (§6.8).

5.4 **HOLD button** (bottom centre) — see §9.

---

## 6. Indoor operation (rover)

### 6.1 How it works

```
 G-Control (laptop)                 Rover companion (Terra)            ROZ-NAV2
 ─────────────────                  ───────────────────────            ────────
 Indoor tab / Fly View   ──SSH──▶   /home/roz/bin/rover-map   ──▶   recorder, map builder,
 pxlabs_cli.exe                     (record, build, list,              lidar (D500), depth
                                     map-get, live, places)            camera, ~/rover_data/maps
 HOLD, modes, arming     ─MAVLink─▶ PX4 flight controller
```

6.1.1 Indoor work is done in four stages, always in this order:

| Stage | Tab | Result | Rover moves? |
|---|---|---|---|
| 1. Record | Mapping | a sensor recording (bag) on ROZ-NAV2 | yes — **operator drives in Manual** |
| 2. Build | Maps | a saved map (`<name>.yaml` + PNG) | no |
| 3. Mark | Places | named places on that map, stored on the rover | no |
| 4. Plan | Mission | an ordered route through places, stored on this PC | no |

6.1.2 Where the data lives:

| Data | Location | Shared? |
|---|---|---|
| Recordings | ROZ-NAV2 | rover |
| Saved maps | `~/rover_data/maps/<map>.yaml` + image | rover (Terra and ROZ-NAV2) |
| Places | `~/rover_data/maps/<map>.places.json` | rover — every G-Control sees the same places |
| Missions | `%APPDATA%\PXLABS\G-Control.ini`, key `pxlabs_missions_<map>` | **this PC only** (until the companion offers mission storage) |

### 6.2 Before you start

| # | Check | Expected |
|---|---|---|
| 6.2.1 | Rover powered, companion booted, WFB link up | `Comp` chip green |
| 6.2.2 | RC transmitter on, rover in **Manual**, disarmed | mode shows `Manual` |
| 6.2.3 | Open the Indoor tab: view menu → **Indoor** (or **Indoor ▸** in the recording window) | tabs *Mapping · Maps · Places · Mission* |
| 6.2.4 | Mapping tab sensor rows | `✓ All sensors OK` |
| 6.2.5 | Free space on the rover | 5 GB or more |

To return to flying, press **◀ Fly**.

### 6.3 Procedure A — Record a mapping drive

6.3.1 In **Mapping**, enter a **Label** (1–40 characters: letters, digits, `_`, `-`). The default is `map_YYYYMMDD_HHMM`.

6.3.2 Press **Start mapping** and confirm. The recorder starts in 10–15 s. The status changes to `● Recording. Drive slowly in Manual.` and the **MAP REC** chip appears.

6.3.3 Drive the rover by RC, in Manual:
- slowly (walking pace or less), with smooth turns
- along every wall and through every room you want on the map
- pass the same spots twice where you can (helps the map builder close loops)
- **finish where you started**

6.3.4 Watch the recording window (it can be dragged and closed; the MAP REC chip reopens it). It shows elapsed time, recording size, free space, sensor health and a mini lidar view.

> **CAUTION** — A red sensor row (`✗ Dead: …`) means a required sensor stopped. The recording continues but may be useless. Stop, find the cause, record again.

6.3.5 G-Control warns at **15 minutes** and when the rover has **less than 5 GB** free: `Return to the start point and stop.`

6.3.6 Back at the start point, press **Stop & save** and confirm. Expected: `✓ Saved <size> GB, <time> min → <folder>. Build the map on the rover next.`

### 6.4 Procedure B — Build a map

6.4.1 In **Maps → Build a map**, the **Recording** field shows the last recording; **Map name** is filled in from it (change it if needed).

6.4.2 Press **Check status** until the recorder shows a fresh `Ready`, then **Build map** and confirm.

6.4.3 The build runs on the rover and takes about **3.3 × the drive time** (a 5-minute drive ≈ 17 minutes). Progress is shown as `Building <name>: <n>% · about <m> min left`. Recording is not possible while a build runs. You may close G-Control; the build continues.

6.4.4 **Stop build** is available. Stopped during playback → a **partial** map is saved. Stopped during start-up → no usable map, and the name stays taken.

6.4.5 Expected at the end: `✓ <name> built: <n> nodes.`

### 6.5 Procedure C — View and check a map

6.5.1 **Maps → Saved maps on the rover** lists the maps. **Show all maps** also lists older experiments. Each row shows size, node count and the relocalisation check:

| Shown | Meaning |
|---|---|
| `✓ reloc passed` | the rover can find itself on this map (companion check) |
| `✗ reloc failed` | do not use this map for navigation; record again |
| `reloc: not checked` | no check run yet |

6.5.2 Press **View** on a map. G-Control downloads it once (up to 3 minutes the first time) and keeps a verified copy (§3.4). The map is shown in the Indoor tab and becomes the map used by the Fly View indoor map (§6.8).

6.5.3 View options:
- **Clean** — shows a filtered floor plan (floor blue, walls white). Small specks are removed, so small obstacles may be hidden. Untick to see the raw map.
- **Heading up** (Live view) — the rover's front always points up.
- **Live** — live lidar around the rover, on odometry (drifts; display only).

### 6.6 Procedure D — Named places

6.6.1 Open a map (§6.5.2), then **Places**. Wait for `Loading places…` to finish. Editing is allowed only after the places of *this exact map* were read correctly; otherwise the tab says `Not loaded: read-only` with **Retry**.

6.6.2 Add a place: **＋ Add place (click on the map)**, click the spot, type a name.

6.6.3 For each place you can:
- rename it (edit the name field)
- **Move** — click the new position
- **Facing** — click the direction the rover should face there (an arrow is drawn on the marker); a place without facing shows `· no facing`
- **Delete** — press again on **Sure?** to confirm

6.6.4 Every change is saved on the rover at once (`Saving…` → `<n> place(s) · saved on the rover`).

6.6.5 Messages and what to do:

| Message | Action |
|---|---|
| `⚠ Not saved on the rover` | press **Retry** when the link is back |
| `Restore unsaved edits from before (<n> places)` | press it to re-apply edits that could not be saved last time |
| `Positions checked: confirm for this map version` | the map was rebuilt; check each place is still in the right spot, then confirm |
| `This map has a rotated origin: places cannot be edited on it.` | not supported; use another map |

### 6.7 Procedure E — Missions (editor only)

> **NOTE** — A mission here is a **plan only**. There is no Start or Go. The amber box *Editor only* says so on screen, and the Fly View note shows `Draft route <name>: order only, cannot run`.

6.7.1 Open a map and add its places first (§6.6). Then **Mission → New**.

6.7.2 **＋ Add step** — pick a place. Repeat in the order the rover should visit them.

6.7.3 Per step: **wait** time at that place (0–600 s); **▲ ▼** to change the order; **✕** to remove.

6.7.4 The summary line shows `<n> steps · about <m> m in straight lines (the planner's real path is longer)`. The route is drawn dashed and numbered on the map and in Fly View.

6.7.5 Rename by editing the name; **Delete** + **Sure?** removes the mission.

6.7.6 If the stored mission data on this PC is damaged, the tab becomes read-only and offers **Discard bad data (keep valid missions)**.

### 6.8 Procedure F — Indoor map in Fly View

6.8.1 The **Map** button (top centre) has three modes; the choice is remembered:

| Mode | Behaviour |
|---|---|
| **Auto** (default) | Ground rover: shows the indoor map after **5 s without a 3D GPS fix**, and the outdoor map after 5 s with one. Any other vehicle: always outdoor (`Map: Auto · Outdoor (not a rover)`). |
| **Indoor** | always the indoor map |
| **Outdoor** | always the normal satellite map |

6.8.2 Indoor map controls: **Live** / **Map: <name>** (saved map opened in §6.5.2), **Clean**, **Fit**. Drag to pan, mouse wheel to zoom. Places and the draft route are shown.

6.8.3 The amber note line under the buttons always says what the picture is, for example: `Rover position on this map not available (relocalisation not running) · reference picture only`. Read it — **without relocalisation the rover is not drawn on the saved map.**

### 6.9 "AutoNav: Go here" panel (Go disabled)

6.9.1 On the saved-map view, the panel on the left lets you set a goal: **click the map** (a click, not a drag) or **Pick a place…**. A blue cross-hair marks the goal; **Clear** removes it.

6.9.2 **▶ Go here** is **disabled**. The panel lists why under `Not available:`, for example:
- `Rover not localised on this map (relocalisation)`
- `Rover goto command not built yet (companion)`
- `Safety tests pending: throttle-drop, armed HOLD`
- `No ground rover connected`

### 6.10 Autonomous start sequence (agreed design — NOT BUILT)

6.10.1 Agreed with the operator on 2026-12-24 for "Go here" and missions, indoor and outdoor alike. **Arming never starts driving, and neither does switching to AutoNav. Only the operator's Start does.**

| Step | Vehicle state | Operator action | Rover |
|---|---|---|---|
| 1 | Manual, **disarmed** | choose a mission or "Go here"; check the planned path G-Control shows; press **Send to rover** | does not move; companion checks the plan |
| 2 | Manual | **arm** | does not move (sticks centred) |
| 3 | armed | switch to **AutoNav** (RC or G-Control) | **does not move**: companion holds zero speed; HOLD button appears |
| 4 | AutoNav, armed | **slide Start** in G-Control | drives, with path planning and obstacle avoidance |
| any | — | **HOLD**, RC mode switch to Manual, or RC kill switch | stops |

6.10.2 This differs on purpose from PX4 Mission mode, where entering the mode starts the route at once.

6.10.3 **Rover side (companion `rover_nav_manager`, ros2_ws `5145e1e`)** — built and tested offline, **not deployed on the rover**:

| Command | Effect | Moves the rover? |
|---|---|---|
| `plan-preview` | planned path for a goal | no |
| `goto-load` / `mission-load` | store and check a goal / mission; no Nav2 goal is created | no |
| `nav-start` | start the loaded plan; refused unless armed, in AutoNav, plan loaded and position fresh | **yes** |
| `nav-status` | state and reason; G-Control must call it at least every 1 s (keep-alive) | no |
| `nav-cancel` | cancel every goal, drop the plan | stops |

6.10.4 Rover behaviour:
- Armed in AutoNav with no started plan → zero velocity, state `waiting_start`.
- A loaded plan is **dropped** after 10 min without Start, on cancel, on manager restart (reboot, map change) and on **any exit from AutoNav or disarm**. To continue after HOLD: Send again, then Start. *(Operator decision pending: keep this, or allow "Start again on the same plan".)*
- No `nav-status` for 5 s → state `holding`, reason `link_lost`.
- "Go here" re-target while driving = new `goto-load` + Start confirm; the goal is swapped without a stop (not over a running mission — cancel it first).
- Speed cap 0.30 m/s (Nav2 speed limit). Indoor goals only at this revision (no GPS goals yet).
- **Motion permit** (built, not deployed): `autonav_mode` zeroes the motors within 0.3 s unless the manager is actively driving a leg. Needs the operator's go and a wheels-off test.

> **CAUTION** — The motion permit works only *inside* AutoNav. Whether PX4 keeps the last throttle when it leaves AutoNav is still untested (§2.3, throttle-drop test).

6.10.5 Speed and time limits (proposed, **not yet confirmed**): 0.3 m/s indoor, 10 minutes per mission, 600 s longest wait. Final values will come from the companion (Nav2) and PX4 limits; G-Control will show them before Start and may allow a lower speed, never a higher one.

---

## 7. Outdoor AutoNav (agreed design — NOT BUILT)

7.1 Indoor and outdoor use **one AutoNav system**: the same screen, commands, start sequence (§6.10) and safety. Only the position source differs:

| | Indoor | Outdoor |
|---|---|---|
| Position | saved map + relocalisation | GPS (good fix required) |
| Goals | map metres (places) | latitude/longitude |
| Editor | Places + Mission tabs | QGC **Plan View** points, sent to the companion (not uploaded to PX4) |
| Driving | Nav2 path planning + lidar/depth obstacle avoidance | same |

7.2 **PX4 Mission mode** stays available only as a clearly labelled fallback: straight lines, **no obstacle avoidance**, open field only.

7.3 For the rover in AutoNav, QGC's own "Go to location" (straight-line PX4 reposition) will be hidden, so that a goal without obstacle avoidance cannot be sent by mistake.

---

## 8. Using G-Control with the drone

8.1 The drone flies **outdoor only** at this revision, with the normal QGC Plan View and PX4 Mission mode. Nothing in §6–§7 changes that.

8.2 With the drone connected:
- the HOLD button is not shown (ground rover only)
- the Fly View map stays outdoor (`Map: Auto · Outdoor (not a rover)`)
- AutoNav functions are ground-rover only
- the Indoor tab talks to the companion set in Settings → PXLABS; it never sends anything to the drone's PX4

> **CAUTION** — PX4 parameters shared by rover and drone firmware (for example `EKF2_*`) must not be changed for rover AutoNav without checking the effect on the drone.

---

## 9. HOLD button reference

9.1 **What it does:** one click asks PX4 to switch to **Hold** mode, over MAVLink (not SSH). There is no fallback command.

9.2 **When it is shown:** PX4 ground rover only, **armed** and in a **non-manual mode** (AutoNav, Mission, Return, Hold, …). It is hidden when disarmed or in Manual, Acro, Stabilized or Position — the RC is in control there. A pending or failed result stays visible until it resolves.

9.3 **Messages:**

| Shown | Meaning |
|---|---|
| `Hold sent…` | command sent, waiting for PX4 |
| `✓ PX4 reports Hold (check the wheels stopped)` | PX4 reported Hold after the click, same vehicle, link up |
| `Already in Hold` | nothing sent |
| `✗ Hold NOT confirmed: use the RC kill switch` | no confirmation within 3 s |
| `No MAVLink link: use the RC kill switch` | the link is down; HOLD cannot work |

> **WARNING** — HOLD depends on the data link. It does not replace the RC kill switch. The armed HOLD test (wheels off the ground) has not been done at this revision.

---

## 10. Technical reference

### 10.1 Source files (PXLABS additions, `src/`)

| File | Purpose |
|---|---|
| `FlyView/PXLABSIndoorView.qml` | Indoor tab: Mapping, Maps, Places, Mission |
| `FlyView/PXLABSMappingRecorder.qml` | recorder state machine (start/stop/status, sensor health) |
| `FlyView/PXLABSMappingHud.qml` | Fly View recording window, MAP REC |
| `FlyView/PXLABSMapLive.qml`, `PXLABSLiveCanvas.qml` | live lidar stream (lidar mount transform, heading-up) |
| `FlyView/PXLABSFlyIndoorMap.qml` | Fly View indoor map, Auto/Indoor/Outdoor, Go-here panel |
| `FlyView/PXLABSCleanMap.qml` | clean floor-plan filter |
| `FlyView/PXLABSPlaces.qml`, `PXLABSPlaceMarker.qml` | places model (rover storage) and marker |
| `FlyView/PXLABSMissions.qml`, `PXLABSRouteCanvas.qml` | mission model (PC storage) and route drawing |
| `FlyView/PXLABSHoldButton.qml` | HOLD button |
| `Vehicle/Vehicle.h` | `groundRover` property (`[PXLABS]`) |
| `Utilities/PXLABSApi.h`, `PXLABSCommandBus.cc`, `PXLABSStream.h` | calls to the bundled CLI, queue, timeouts |
| `../tools/pxlabs_cli.py` | bundled CLI (`bin\tools\pxlabs_cli.exe`) |

### 10.2 CLI actions → companion

All call `/home/roz/bin/rover-map` on the companion over SSH.

| CLI action | Purpose |
|---|---|
| `map-record-start` / `-status` / `-stop` | mapping recording |
| `map-build-start` / `-status` / `-stop` | map build |
| `map-list` (`--all`) | list saved maps |
| `map-get` | download a map into the local cache (SHA-256 checked) |
| `map-live` | live lidar stream (display only) |
| `map-places-get` / `map-places-put` | read / write the places of one map (max 256 KB, 500 places) |

Exit codes: 0 OK, 1 unknown map, 2 bad input, 3 ROZ-NAV2 not reachable; SSH error or timeout = **outcome unknown** (G-Control then checks status instead of assuming).

### 10.3 Map conventions

- Saved maps are nav2 maps: YAML (`resolution`, `origin`) + PNG; the origin is the bottom-left pixel.
- Pixel ↔ metres: `px = (x − origin_x) / res`, `py = height − (y − origin_y) / res`.
- Maps with a rotated origin (`origin[2] ≠ 0`) are not supported for places, goals or rover position.
- Lidar mount on the rover (base_link → lidar_link): x 0.331 m, y 0.048 m, yaw −90°. The companion sends it in the live stream (`scan.mount`); G-Control uses it to draw the scan correctly.

### 10.4 Settings keys (`%APPDATA%\PXLABS\G-Control.ini`)

| Key | Meaning |
|---|---|
| `pxlabs_fly_map_mode` | `auto` / `indoor` / `outdoor` |
| `pxlabs_fly_indoor_view` | `live` / `map` |
| `pxlabs_fly_indoor_mapview` | saved map shown in Fly View |
| `pxlabs_map_clean` | clean floor plan on/off |
| `pxlabs_missions_<map>` | missions of one map (JSON) |

### 10.5 Build and test (developer)

| Item | Command / path |
|---|---|
| Qt | `E:\qgc-autonav-qt\6.11.1\msvc2022_64` |
| Build | `cmake --build E:\g-control-build-5.1.5 --config Release --target G-Control` |
| Test runtime | `E:\gc6-release\rc7-test\bin\G-Control.exe` (copy the built exe there) |
| QML tests | `tools/tests/pxlabs_mapping/run_qml_tests.sh` (139 pass at RC8) |
| CLI tests | `python3 -m unittest test_pxlabs_mapping_cli` (20 pass) |
| Bus harness | `tools/tests/pxlabs_bus_harness/run.sh` |
| CLI build | PyInstaller with `tools/pxlabs_cli.spec`; copy `pxlabs_cli.exe` + `_internal` to `bin\tools\` |
| Tags | `PXLABS-vX.Y.Z` releases, `PXLABS-vX.Y.Z-rcN` candidates; annotated; frozen once pushed |

---

## 11. Troubleshooting

| Symptom | Likely cause | Action |
|---|---|---|
| G-Control does not open | an instance is still starting (≈2.5 min) or hidden | wait; check Task Manager for one `G-Control.exe`; do not start a second |
| Video missing, link up | `streamEnabled=false` | close G-Control, set it `true` in the settings file, reopen |
| `Comp` grey/red, Indoor says companion not reachable | WFB link or SSH address | check the link chips and Settings → PXLABS (§4.1) |
| Sensor row `not measured` after reconnect | status not refreshed | press **Check status** |
| `✗ Dead:` sensor during recording | sensor or its driver stopped on the rover | stop and save, fix, record again |
| `Map file … is missing on this PC` | local cache cleared | Indoor → Maps → **View** again |
| Saved map off-centre in Fly View | window resized after you moved the map | press **Fit** |
| Places tab read-only | places could not be read for this map | **Retry**; check the companion link |
| Rover not drawn on the saved map | no relocalisation yet (companion) | expected at this revision |
| Mission tab read-only | stored mission data damaged | **Discard bad data (keep valid missions)** |

---

## 12. Acceptance checklist — indoor (operator)

| # | Check | Expected | Pass |
|---|---|---|---|
| 12.1 | Open G-Control, connect the rover | title G-Control 4.0.0, `Comp` green | ☐ |
| 12.2 | Indoor → Mapping | `✓ All sensors OK`, live lidar shown | ☐ |
| 12.3 | Live view, rover front pointing at a wall | wall appears in front of the arrow; Heading up keeps the arrow pointing up | ☐ |
| 12.4 | Record a short drive (Procedure A), Stop & save | `✓ Saved …` | ☐ |
| 12.5 | Build it (Procedure B) | `✓ <name> built: <n> nodes` | ☐ |
| 12.6 | Maps → View; Clean on/off | floor plan and raw map both correct | ☐ |
| 12.7 | Add, move, face, rename, delete a place; reopen G-Control | places kept (stored on the rover) | ☐ |
| 12.8 | Create a mission with 3 steps and waits; reopen G-Control | mission kept; route drawn in Indoor and Fly View | ☐ |
| 12.9 | Fly View, rover with no GPS fix, Map = Auto | indoor map after ~5 s | ☐ |
| 12.10 | Go-here panel: click the map, pick a place, Clear | marker moves; **▶ Go here stays disabled** with reasons | ☐ |
| 12.11 | Rover disarmed, Manual | **HOLD button not shown** | ☐ |
| 12.12 | Drone connected (when available) | outdoor map, no HOLD, no indoor switch | ☐ |

---

## 13. Known limits and open items

| # | Item | Owner |
|---|---|---|
| 13.1 | Relocalisation / `map_pose`: rover not shown on saved maps | companion |
| 13.2 | Goal commands (`plan-preview`, `goto-load`, `mission-load`, `nav-start`, `nav-status`, `nav-cancel`): built offline, deploy needs operator go after mapping drive, reloc pass rule and wheels-off tests | companion + operator |
| 13.3 | Path preview, Send, Start slide (kept disabled until deploy), keep-alive, live re-target in G-Control | G-Control (next) |
| 13.11 | Rule after a stop: re-Send + Start (companion default) or Start again on the same plan | operator decision |
| 13.4 | Throttle-drop test, HOLD disarmed and armed (wheels off) | operator + companion |
| 13.5 | Outdoor safety tests: RC loss, kill switch, standoff | operator |
| 13.6 | Speed / time limits confirmed by the operator | operator |
| 13.7 | GPS-degraded outdoor policy: change `EKF2_*` (shared with drone) or rover AutoNav code only | operator decision |
| 13.8 | Missions stored on the rover instead of this PC | companion |
| 13.9 | RGB-D 3D view from a real moving mapping drive | companion |
| 13.10 | RC8 installer | G-Control, after runtime acceptance |
