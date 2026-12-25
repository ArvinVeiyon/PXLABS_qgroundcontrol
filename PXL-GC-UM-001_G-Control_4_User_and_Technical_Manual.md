# G-Control 4 — User and Technical Manual

| Field | Value |
|---|---|
| Document | PXL-GC-UM-001 |
| Revision | H (draft for operator review) |
| Date | 2026-12-25 |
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
| C | 2026-12-24 | HOLD button removed (operator: awkward); stop = RC mode switch or kill switch. Throttle-drop test renamed **AutoNav stop test** and defined (§2.5). Plan is kept after a stop, PX4 Mission style (operator decision); §9 withdrawn. |
| D | 2026-12-24 | (commits `8c06d699a`, `019586570`) AutoNav controls built in G-Control (§6.9): path preview, Send, slide Start, STOP (plan kept), Cancel, keep-alive status stream. Rover side still not deployed. §6.7, §10, §12, §13 updated. |
| E | 2026-12-24 | UI freeze with a saved map and live lidar: cause, fix (commit `61b3e7b24`) and rule (§10.6). New Procedure B2, relocalisation test (§6.4a), mandatory for every map. Mast-down rule (§2.7). Rover drawn at true size (`e985ff48e`). Troubleshooting, tests, acceptance and open items updated. |
| F | 2026-12-24 | Relocalisation pass rule fixed by the operator (§6.4a.8). Start blocked and rover marker hidden until the rover reports `localised` (`3165730c8`, §6.9.6). Rover box, map start label and position reasons on the saved map (`8765237bd`, §6.5.3). Separate `Live lidar on` tick removed: **Live** alone starts the live view (§6.5.3). Antenna tracker chip `TRK` (`e4b943d75`, §5.2a). Result of `Indoor_House` recorded (§13.20). |
| G | 2026-12-25 | Live rover position and lidar on the saved map, without AutoNav (`443b60d7e`, §6.8.4). One map view, Live button removed (§6.5.3). Indoor / Outdoor drive choice, Outdoor disabled (§6.9.1). Test recordings can no longer be built as maps. Position display (display only) running on the rover since 2026-12-25; status, tests and open items updated. |
| H | 2026-12-25 | Live position starts by itself on the rover; **Show / Stop position** button, state messages (§6.8.4–6.8.5, `d83dbc8a4`, `1de5ce186`). Guess after a power-off and **The rover is here** (§6.8.6, `8d730f75f`). **Blocked** tab for glass and drop-offs (§6.7a, `1dd0ad27b`). Video: `WAITING FOR VIDEO` fault fixed (`1502d4128`), late video explained (§5.4, §10.7). Status stream, tests, troubleshooting, acceptance and open items updated; double numbers in §13 corrected. |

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
| Mission editor | rover | Built (stored on this PC); runs from the AutoNav panel |
| AutoNav panel: Go here / Mission, preview, Send, Start, STOP, Cancel | rover | Built in G-Control — **rover side not deployed** (§6.9) |
| Live rover position on a saved map, starts by itself | rover | Working, operator-checked parked 2026-12-25; drive check pending (§6.8.4) |
| "Maybe here" marker, **The rover is here** | rover | Built; rover command live since 2026-12-25 12:00; not yet used from G-Control (§6.8.6) |
| Blocked areas (**Blocked** tab) | rover | Built in G-Control; rover commands `zones-get` / `zones-put` **not built yet** (§6.7a) |
| Autonomous drive (companion `rover_nav_manager`) | rover | **Locked**: runs in display-only mode and refuses every Start — see §6.10 |
| Outdoor AutoNav | rover | Design agreed (§7), not built |

> **WARNING** — The AutoNav **Start** slide (§6.9) can make the rover drive once the companion's nav manager is deployed. Until then the rover answers `nav manager not running` and nothing moves. Do not arm in AutoNav before the AutoNav stop test (§2.5) has passed with the wheels off the ground.

---

## 2. Safety rules

2.1 The RC transmitter is the primary control. Keep it in hand, switched on, whenever the rover is powered.

2.2 The **RC kill switch (channel 12)** is the only stop that does not depend on the data link or on G-Control. Know where it is before every test.

2.3 Do not arm the rover in any autonomous mode (AutoNav, Mission, Return) until all of these tests have passed and are recorded:
- the **AutoNav stop test**, wheels off the ground (§2.5)
- the outdoor safety tests: RC loss, kill switch, standoff

2.4 Mapping drives are done in **Manual** mode, slowly, with the operator watching the rover — not the screen.

2.5 **AutoNav stop test** (bench, wheels off the ground, RC kill switch in hand). In AutoNav the companion, not the RC stick and not PX4's own mission logic, sends the speed commands. The test proves that the motors stop when that command path ends:

| # | With AutoNav spinning the wheels | Expected |
|---|---|---|
| a | RC mode switch to Manual (sticks centred) | wheels stop at once |
| b | RC mode switch to Hold | wheels stop at once |
| c | nav manager frozen on ROZ-NAV2 (`kill -STOP`, run by the companion operator; then `kill -CONT`) | wheels stop within 0.3 s (motion permit timeout) |
| d | disarm | wheels stop at once |
| e | G-Control **Stop** (`nav-stop`) | wheels stop within ~0.1 s; plan kept, Start = continue |
| f | Nav2 stops publishing (`controller_server` frozen, companion operator) | wheels stop within 0.5 s (`/cmd_vel` timeout) |

2.5.1 Lines (a) and (b) answer the open PX4 question: does PX4 keep the last throttle when the mode changes? The companion cannot help there, because its commands no longer reach the motors.

2.5.2 Lines (c) and (f) work only with the motion permit deployed (`autonav_mode`, `motion_permit.required:=true`). Without it a frozen manager does **not** stop the rover. Do not use `systemctl stop` for (c): that tests the polite cancel, not the guaranteed stop.

2.5.3 Record the result and the time to stop for each line. Repeat after any PX4 or companion update that touches AutoNav.

2.6 **Installers are run by the operator only.** Builds are handed over with the install command; nobody installs on the operator's PC on their behalf.

2.7 **Mast DOWN for every indoor autonomous run** (operator decision 2026-12-24). The rover does not mark obstacles above about 0.40–0.46 m from the floor; Terra is 356 mm tall with the mast down and 687 mm with it up. G-Control does not ask for this yet (§13.19): check it by eye.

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

4.2 All indoor functions use the **companion SSH connection** and the bundled command-line tool `bin\tools\pxlabs_cli.exe`. Flight commands (arm, mode change) use **MAVLink**, never SSH.

4.3 If FPV video is missing although the link is up, check `streamEnabled=true` in the settings file (§3.4).

---

## 5. Fly View — PXLABS additions

5.1 **Toolbar chips** (top right): `AIR` (air-unit link quality), `WFB` (ground link), `Comp` / `Relay` (SSH reachability), `Air-TX` (air radio temperature). A grey `––` means no data yet.

5.2 **MAP REC chip** — appears while a mapping recording runs. Clicking it reopens the recording window (§6.3).

5.2a **TRK chip** — antenna tracker status, for example `TRK READY 142° 85 m` (true bearing of the antenna, distance to the rover). `TRK OFF` = the tracker bridge is not running; G-Control does not start it. The chip only reads the status: G-Control cannot move the antenna.
- **Click** opens Tracker Station, or brings its window to the front if it is open. All control stays there. It keeps running when G-Control closes.
- **Right-click** selects which app to open (`.exe`, `.bat` or `app.py`).
- Search order: the selected app, then the folder `tools\tracker-station` next to `G-Control.exe`, then the installed Tracker Station. A copied folder needs the Python that `PXLABS_TrackerStation_Setup` installs once per PC.

5.3 **Map button** (top centre, rover only) — selects the Fly View map: *Auto*, *Indoor* or *Outdoor* (§6.8).

5.4 **Video delay.** The picture can be late although the link is good. Measured 2026-12-25: up to about 18 s while the companion computer was overloaded, 0–2 s after the fix on the rover. After an interruption the picture needs up to about 10 s, because the rover sends a full picture only about every 8 s.

> **WARNING** — Never drive by the video alone. G-Control does not show how late the picture is. Before driving, move something in front of the camera and check that it appears at once.

---

## 6. Indoor operation (rover)

### 6.1 How it works

```
 G-Control (laptop)                 Rover companion (Terra)            ROZ-NAV2
 ─────────────────                  ───────────────────────            ────────
 Indoor tab / Fly View   ──SSH──▶   /home/roz/bin/rover-map   ──▶   recorder, map builder,
 pxlabs_cli.exe                     (record, build, list,              lidar (D500), depth
                                     map-get, live, places)            camera, ~/rover_data/maps
 modes, arming          ─MAVLink─▶ PX4 flight controller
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
| 6.2.3 | Open the Indoor tab: view menu → **Indoor** (or **Indoor ▸** in the recording window) | tabs *Mapping · Maps · Places · Blocked · Mission* |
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

> **NOTE** — Set the mast down before the drive and leave it down for the relocalisation recordings (§6.4a).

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

6.4.6 A new map is **not judged**. Do Procedure B2 before it is used for places, deployment or navigation.

### 6.4a Procedure B2 — Relocalisation test (mandatory)

6.4a.1 **Purpose.** Recording and building only make the map. This test proves that the rover can find its own position on it. It uses separate recordings, because replaying the mapping drive itself flatters the result.

6.4a.2 **When.** After every new map, after a failed test, and when the room has changed (furniture moved). It is not needed before every drive.

6.4a.3 **Before each recording**

| # | Check |
|---|---|
| 1 | The map build has finished and no other recording runs. Recording is refused during a build. |
| 2 | Mast down; room unchanged since the mapping drive. |
| 3 | Rover at a **different place and heading** from the mapping start, with a view of the open room (not a blank wall or a close object). |
| 4 | RC on, Manual, kill switch in reach. |

6.4a.4 **Recording 1**
1. In **Mapping**, set **Label** to `reloc_<map>_1`, for example `reloc_Indoor_House_1`.
2. Press **Start mapping** and confirm. The same button is used for mapping and test recordings.
3. Wait for `● Recording`, then hold still for 5 s.
4. Drive slowly for 1–2 minutes, only through mapped areas, partly in the opposite direction to the mapping drive. There is no need to finish at the start point.
5. Press **Stop & save**, confirm, and wait for `✓ Saved <size> GB, <time> min`.
6. Leave the rover where it is until the file on the rover has been checked.

6.4a.5 **Recording 2** — the same with label `reloc_<map>_2`, from a third place, facing roughly **opposite** to the mapping start.

> **CAUTION** — If `✓ Saved` does not appear, or shows 0 GB or 0 min, stop and check before driving again. On 2026-12-24 a test recording never reached the rover. The likely cause (not proven) is that Start was pressed while a build was running.

6.4a.6 Do **not** press **Build map** for these recordings.

6.4a.7 The companion operator runs `tools/map_eval.sh` on ROZ-NAV2 (about 25 minutes). Keep the rover powered, still, and free of recordings and builds: the score depends on CPU load.

6.4a.8 **Pass rule** (operator decision 2026-12-24). Judged on the live setup `visicp` (lidar + camera). **Every** relocalisation recording must have:
1. at least one accepted map match (no match = fail);
2. at least 100 frames after the first match;
3. accepted / total ≥ 0.95 after the first match.

The mapping recording itself never counts. The operator still gives the final yes for the map.

> **NOTE** — Before the first match the rover reports a position that can be metres wrong (about 3.5 m in `reloc_Indoor_House_2`). A parked rover can need about half a minute for the first match, or a short drive in Manual.

### 6.5 Procedure C — View and check a map

6.5.1 **Maps → Saved maps on the rover** lists the maps. **Show all maps** also lists older experiments. Each row shows size, node count and the relocalisation check:

| Shown | Meaning |
|---|---|
| `✓ reloc passed` | the rover can find itself on this map (companion check) |
| `✗ reloc failed` | do not use this map for navigation; record again |
| `no test result saved` | no result stored with this map (it may have been tested) |

6.5.2 Press **View** on a map. G-Control downloads it once (up to 3 minutes the first time) and keeps a verified copy (§3.4). The map is shown in the Indoor tab and becomes the map used by the Fly View indoor map (§6.8).

6.5.3 View options:
- **Clean** — shows a filtered floor plan (floor blue, walls white). Small specks are removed, so small obstacles may be hidden. Untick to see the raw map; the filter then does not run.
- **`map start (0,0)`** — the blue circle is where the mapping drive started, **not the rover**.
- **Rover** — a box at true size, arrow = front, drawn only when its position on this map is confirmed. Otherwise the top line says why (`rover not shown: …`).
- **Heading up** (Live view) — the rover's front always points up.
- **One view** — with a saved map open, the live lidar is drawn on the map at the rover's confirmed position (red points must lie on the walls). While the position is not known the lidar is shown in a small window beside the map. Without a map, or while recording, the lidar fills the view (odometry, drifts; display only).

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

### 6.7 Procedure E — Missions

> **NOTE** — This tab only edits missions (stored on this PC). Run a mission from the Fly View AutoNav panel (§6.9). The dashed numbered route is the visiting order in straight lines; the real path comes from **Preview path**.

6.7.1 Open a map and add its places first (§6.6). Then **Mission → New**.

6.7.2 **＋ Add step** — pick a place. Repeat in the order the rover should visit them.

6.7.3 Per step: **wait** time at that place (0–600 s); **▲ ▼** to change the order; **✕** to remove.

6.7.4 The summary line shows `<n> steps · about <m> m in straight lines (the planner's real path is longer)`. The route is drawn dashed and numbered on the map and in Fly View.

6.7.5 Rename by editing the name; **Delete** + **Sure?** removes the mission.

6.7.6 If the stored mission data on this PC is damaged, the tab becomes read-only and offers **Discard bad data (keep valid missions)**.

### 6.7a Procedure E2 — Blocked areas (glass, mirrors, steps down)

6.7a.1 The sensors do not see glass, mirrors and steps down reliably. Mark them once on every map that will be used for AutoNav.

6.7a.2 Indoor → Maps → **View** the map, then open the **Blocked** tab.

| Step | Action |
|---|---|
| 1 | Press **＋ Draw an area** and click the corners on the map, in order around the area (3 to 50 corners) |
| 2 | Press **Finish**, or click the first corner again. **Undo** removes the last corner |
| 3 | Give the area a name, for example `balcony door` |
| 4 | Press **Save on the rover** and wait for `✓ Saved on the rover` |

6.7a.3 If there is nothing to block, tick `I checked: no glass, mirrors or steps down here` and save. An empty list without this tick cannot be saved.

6.7a.4 Nothing is saved by itself. `⚠ Not saved on the rover` stays until the rover has confirmed. Changes made on one map are kept when another map is opened, and offered again as **Restore unsaved changes from before**. They are lost when G-Control is closed.

6.7a.5 `Drawn on another version of this map`: check every area, then save again.

> **NOTE** — At this revision the rover does not know these commands yet. The tab says so and stays read-only.

> **WARNING** — Drawing an area does not block it by itself. The rover's planner must enforce it (§13.25).

### 6.8 Procedure F — Indoor map in Fly View

6.8.1 The **Map** button (top centre) has three modes; the choice is remembered:

| Mode | Behaviour |
|---|---|
| **Auto** (default) | Ground rover: shows the indoor map after **5 s without a 3D GPS fix**, and the outdoor map after 5 s with one. Any other vehicle: always outdoor (`Map: Auto · Outdoor (not a rover)`). |
| **Indoor** | always the indoor map |
| **Outdoor** | always the normal satellite map |

6.8.2 Indoor map controls: map name (saved map opened in §6.5.2; live lidar drawn on it, no separate Live button), **Clean**, **Fit**. Drag to pan, mouse wheel to zoom. Places and the draft route are shown.

6.8.3 The line under the buttons always says what the picture is. Amber means: do not rely on the rover's place on the map.

6.8.4 **Rover position on the map.** The rover finds its position by matching camera and lidar with the saved map. AutoNav is not needed; it works in Manual.

| Picture | Line | Meaning |
|---|---|---|
| Green rover, red lidar points on the map | `✓ Rover position matches <map>` | confirmed match on exactly this map |
| Grey rover, grey points | `⚠ Position estimated from the wheels, last map match N s ago` | no recent match; Start blocked |
| No rover; lidar in the small window `Lidar now` | `⚠ Rover not shown: <reason>` | searching, lost, or another map |

- Red points must lie on the walls. If they do not, stop and do not use AutoNav.
- The rover is drawn only on the map it uses (name **and** version). A wrong map stays without a rover. Checked offline with `house_map_v4`, an older map of the same house.
- The small panel (video and map swapped) shows the same map, whole.
- The position function belongs to the rover. It starts by itself after power-on and keeps running when G-Control is closed.

> **NOTE** — The first position after power-on can take several minutes. The ESCs stay off after power-on until somebody moves the rover: push it a little. Without wheel data there is no position.

6.8.5 **Show position / Stop position** (button beside the map name, in Fly View and Indoor). **Stop position** switches the function off on the rover; it then stays off until **Show position** is pressed. If the rover uses another map, the button reads `Open map <name>`. When no map is open, G-Control opens the map the rover has confirmed.

| Shown | Meaning | Action |
|---|---|---|
| `Push the rover a little to wake the wheels` | ESCs off, no wheel data | push it a few centimetres |
| `Waiting for the clock` / `camera` / `lidar` | the rover is still starting | wait |
| `Finding position on <map>` | searching | wait |
| `No match from here: turn or move the rover a little` | the camera sees too little, for example a cupboard close by | turn the camera towards the open room |
| `More than one map fits: choose …` | the rover cannot decide | press the correct map |
| `No accepted map on the rover` | no map has passed the relocalisation test | §6.4a |
| `Local position lost` | the match was lost while running | stop driving; wait or turn a little |
| `Live position paused while a map is built` / `while recording a map` | normal | wait |
| `No answer from the rover: the position may still be running` | link problem | G-Control asks again by itself |

6.8.6 **"Maybe here" and "The rover is here".** The rover remembers its last place. While it stays powered and the wheel data was not restarted, it continues from there by itself after a check with the lidar. After a power-off somebody may have carried it, so it only guesses:

| Step | Action |
|---|---|
| 1 | A **grey** rover with a dashed circle shows the guess; the lidar points are drawn around it |
| 2 | Rover really there, and points on the walls: press **Yes, the rover is here** |
| 3 | Not there: press **Set the place on the map**. Press where the rover stands and drag to where its front points |
| 4 | Correct it: drag on the rover = move, drag beside it = turn, until the points lie on the walls (about 30 cm and 20° are enough) |
| 5 | Press **The rover is here** |

The rover's lidar must agree before the position is shown as confirmed. Nothing in this procedure moves the rover.

> **NOTE** — The answer can take up to 80 s. If the rover refuses the place, the reason is shown; turn or move the rover a little, or set the place again. With an older companion G-Control says that the rover cannot take the place yet.

> **CAUTION** — If the rover is lifted and put down elsewhere while the position function is off, the wheels do not notice it. Compare the points with the walls before you trust the position.

### 6.9 Procedure G — AutoNav panel (Go here / Mission)

6.9.1 **Drive: Indoor / Outdoor** is the operator's choice; the rover never switches by itself. Outdoor is disabled at this revision. It is not the **Map** button, which changes the picture only. **Where:** Fly View → Map: Indoor (or Auto without GPS) → saved map view. The panel is on the left. It appears for a **ground rover** only.

6.9.2 **Status line** (`Rover: …`) — from the rover's nav manager, refreshed about once a second. This stream is also the rover's **keep-alive**: if G-Control closes, hangs or loses the link, the rover holds after 5 s (`holding`, `G-Control link lost`). Typical lines:

| Shown | Meaning |
|---|---|
| `Rover nav: nav manager not running …` | rover side not deployed or not started: nothing can drive |
| `idle (nothing loaded)` | no plan on the rover |
| `plan loaded · <name>` | sent, rover not yet armed in AutoNav |
| `in AutoNav, holding: slide Start` | armed in AutoNav, zero speed, waiting for Start |
| `DRIVING · step 2/3 · 1.4 m left` | driving |
| `stopped, plan kept · Stop pressed` | stopped; Start continues the same plan |
| `waiting for a good position` | position not good enough; the rover waits |

6.9.3 **Go here:** click the map (a click, not a drag) or **Pick a place…**. **Mission:** choose a mission made in Indoor → Mission (§6.7).

6.9.4 **Preview path** — the rover plans the path from where it is now (for a mission: leg by leg, then from place to place). The path is drawn **blue**; orange = only part of a mission could be planned; grey = the preview belongs to another goal. A failed preview gives the reason, for example `goal is on an obstacle`, `no free path`, `goal outside the map`. Preview never moves the rover.

6.9.5 **Send to rover** — needs a successful preview of exactly this goal / mission and the rover **disarmed in Manual**. The rover checks the plan again and stores it; it does not move. One exception while armed: during a running **Go here**, a new goal can be sent and confirmed with Start (re-target, no stop in between). Never over a running mission: Cancel it first.

6.9.6 **Start** — blocked until the rover reports that it has found its position on the map (`localised`, a match not older than 5 s). Until then G-Control shows `Rover position not found on this map yet: drive a little in Manual` and does not draw the rover on the map. An older rover version that does not report this is blocked too (`update the companion`).

The slide appears only when the rover reports `in AutoNav, holding: slide Start`. Otherwise `Start not available:` lists why (for example `Arm the rover (in Manual)`, `Switch to AutoNav`, `Rover would refuse: rover not localised on this map`). After a stop the slide reads `Slide to CONTINUE (step n)`.

6.9.7 **■ STOP** — always available while a ground rover is connected. The rover stops at once and **keeps the plan**; slide Start to continue. Pressing it twice is harmless. G-Control sends it ahead of anything else; a Start still waiting to be sent is dropped. While the rover drives, or when its status is lost after driving, a red **■ AutoNav STOP** button also appears at the bottom centre of Fly View in every map view (also outdoor and picture-in-picture).

6.9.7a The Start slide names the plan **on the rover** (`Slide to START <name>`, `Slide to CONTINUE <name> (step n)`). If that is not the goal or mission selected in the panel, an amber line says so: Send the selection first. Each Start carries the plan id and the stop counter G-Control showed; the rover refuses a Start that a later Stop or another plan made stale (`stale_start`, `plan_changed`; companion ros2_ws `ee41761`, built offline, not deployed). The stop counter starts at a random value each time the nav manager starts, so a Start from before a restart can never match. Without these two values from the rover, G-Control does not offer Start. If a Start gets no answer, the status line says `⚠ Start outcome unknown … Press STOP to settle it` and Start stays blocked until the rover's stop counter changes.

6.9.8 **Cancel plan** — the rover stops and the plan is **dropped**.

6.9.9 Status `⚠ NO STATUS — rover may still be moving` — the status stream stopped after the rover was driving. G-Control stops the keep-alive at once (the rover holds within ~5 s) and reconnects. Watch the rover; STOP or use the RC if unsure.

6.9.10 Feedback line (green / red) — the result of the last action. `⚠ … the rover did not answer` means the result is **unknown**: watch the rover and the status line; if unsure, STOP and use the RC.

> **WARNING** — STOP, Cancel and the keep-alive depend on the data link. The RC mode switch (Manual or Hold) and the RC kill switch (channel 12) do not, and always come first in an emergency.

### 6.10 Autonomous start sequence (G-Control built; rover side not deployed)

6.10.1 Agreed with the operator on 2026-12-24 for "Go here" and missions, indoor and outdoor alike. **Arming never starts driving, and neither does switching to AutoNav. Only the operator's Start does.**

| Step | Vehicle state | Operator action | Rover |
|---|---|---|---|
| 1 | Manual, **disarmed** | choose a mission or "Go here"; check the planned path G-Control shows; press **Send to rover** | does not move; companion checks the plan |
| 2 | Manual | **arm** | does not move (sticks centred) |
| 3 | armed | switch to **AutoNav** (RC or G-Control) | **does not move**: companion holds zero speed |
| 4 | AutoNav, armed | **slide Start** in G-Control | drives, with path planning and obstacle avoidance |
| any | AutoNav | **■ STOP** in G-Control | stops; the plan is **kept** |
| any | — | RC mode switch to Manual or Hold, or RC kill switch | stops; the plan is **kept** |
| 5 | armed, back in AutoNav | **slide Start** again | continues the same plan from where the rover is |

6.10.2 Setup is the same as PX4 Mission mode (plan and send in Manual, disarmed). One difference on purpose: in PX4, entering Mission mode starts the route at once; here entering AutoNav does not — only the Start slide does. As in PX4, a stopped plan stays loaded and can be continued.

6.10.3 **Rover side (companion `rover_nav_manager`, ros2_ws `ee41761`, companion `4d6f8cd`)** — built and tested offline, **not deployed on the rover**:

| Command | Effect | Moves the rover? |
|---|---|---|
| `plan-preview` | planned path for a goal | no |
| `goto-load` / `mission-load` | store and check a goal / mission; no Nav2 goal is created | no |
| `nav-start` | start the loaded plan; refused unless armed, in AutoNav, plan loaded and position fresh | **yes** |
| `nav-status` | state and reason; G-Control must call it at least every 1 s (keep-alive) | no |
| `nav-stop` | stop now, keep the plan (Start = continue); idempotent | stops |
| `nav-cancel` | cancel every goal, drop the plan | stops |

6.10.4 Rover behaviour:
- Armed in AutoNav with no started plan → zero velocity, state `waiting_start`.
- A loaded plan is **kept** after a stop: leaving AutoNav, PX4 Hold, or disarm (operator decision 2026-12-24, PX4 Mission style). To continue: back to AutoNav, slide Start; the rover continues from its current position (Nav2 re-plans, no return to the first point). There is never an automatic resume.
- A plan is dropped only on a new Send, on cancel, on manager restart (reboot, map change), or 10 min after Send if it was never started. *(Companion change requested 2026-12-24; the offline build `5145e1e` still drops the plan on AutoNav exit.)*
- No `nav-status` for 5 s → state `holding`, reason `link_lost`.
- "Go here" re-target while driving = new `goto-load` + Start confirm; the goal is swapped without a stop (not over a running mission — cancel it first).
- Speed cap 0.30 m/s (Nav2 speed limit). Indoor goals only at this revision (no GPS goals yet).
- **Motion permit** (built, not deployed): `autonav_mode` zeroes the motors within 0.3 s unless the manager is actively driving a leg. Needs the operator's go and a wheels-off test.

> **CAUTION** — The motion permit works only *inside* AutoNav. Whether PX4 stops the motors at once when it leaves AutoNav is still untested (§2.5, AutoNav stop test).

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
- the Fly View map stays outdoor (`Map: Auto · Outdoor (not a rover)`)
- AutoNav functions are ground-rover only
- the Indoor tab talks to the companion set in Settings → PXLABS; it never sends anything to the drone's PX4

> **CAUTION** — PX4 parameters shared by rover and drone firmware (for example `EKF2_*`) must not be changed for rover AutoNav without checking the effect on the drone.

---

## 9. (Withdrawn)

9.1 The HOLD button was removed in revision C at the operator's request. Stop the rover with the RC mode switch (Manual or Hold) or the RC kill switch (§2.2).

---

## 10. Technical reference

### 10.1 Source files (PXLABS additions, `src/`)

| File | Purpose |
|---|---|
| `FlyView/PXLABSIndoorView.qml` | Indoor tab: Mapping, Maps, Places, Blocked, Mission |
| `FlyView/PXLABSLocator.qml` | live position on / off, rover state messages, guess and "the rover is here" rules |
| `FlyView/PXLABSPlaceRover.qml` | grey marker, press-and-drag, buttons (both map views) |
| `FlyView/PXLABSZones.qml`, `PXLABSZoneCanvas.qml` | blocked areas: model and drawing |
| `Utilities/PXLABSChildProcess.h` | helper programs inherit only stdin / stdout / stderr (§10.7) |
| `FlyView/PXLABSMappingRecorder.qml` | recorder state machine (start/stop/status, sensor health) |
| `FlyView/PXLABSMappingHud.qml` | Fly View recording window, MAP REC |
| `FlyView/PXLABSMapLive.qml`, `PXLABSLiveCanvas.qml` | live lidar stream (lidar mount transform, heading-up) |
| `FlyView/PXLABSFlyIndoorMap.qml` | Fly View indoor map, Auto/Indoor/Outdoor, AutoNav panel and path drawing |
| `FlyView/PXLABSNav.qml` | AutoNav controller (`mainWindow.autoNav`): keep-alive stream, preview, Send, Start, STOP, Cancel |
| `FlyView/PXLABSCleanMap.qml` | clean floor-plan filter |
| `Utilities/PXLABSTrackerLink.*` | antenna tracker status for the `TRK` chip (sends only `status` to the bridge, TCP 7411) and Tracker Station launch |
| `FlyView/PXLABSPlaces.qml`, `PXLABSPlaceMarker.qml` | places model (rover storage) and marker |
| `FlyView/PXLABSMissions.qml`, `PXLABSRouteCanvas.qml` | mission model (PC storage) and route drawing |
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
| `map-missions-get` / `map-missions-put` | read / write the missions stored on the rover (not used by the panel yet) |
| `nav-plan-preview` / `nav-goto-load` / `nav-mission-load` | path preview, store a goal / mission (JSON on stdin, max 64 KB); never drive |
| `nav-start` | start or continue the loaded plan (rover refuses unless armed, in AutoNav, position good) |
| `nav-stop` / `nav-cancel` | stop and keep the plan / stop and drop it; jump the G-Control queue |
| `nav-status` | one status reply |
| `map-loc-start` / `-stop` / `-status` | live position on the rover: start on a map, stop, state |
| `map-loc-here` (`--name --x --y --yaw`) | "the rover is here": metres and radians in the map frame; the lidar must agree |
| `map-zones-get` / `map-zones-put` | read / write the blocked areas of one map (whole set, JSON on stdin) |
| `nav-watch` | status stream over one SSH session, only while G-Control sends a heartbeat (every 0.5 s) on stdin; ends ~2 s after the last one. Starts with `nav-status` in a loop; the rover's own `rover-map nav-watch` (one process, less load) is tried beside it and takes over only if its lines carry the heartbeat number `hb` |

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
| `PXLABSTracker/stationApp` | Tracker Station app selected with right-click on the `TRK` chip |
| `PXLABSTracker/host`, `port` | tracker bridge address (default `127.0.0.1`, `7411`) |

### 10.5 Build and test (developer)

| Item | Command / path |
|---|---|
| Qt | `E:\qgc-autonav-qt\6.11.1\msvc2022_64` |
| Build | `cmake --build E:\g-control-build-5.1.5 --config Release --target G-Control` |
| Test runtime | `E:\gc6-release\rc7-test\bin\G-Control.exe` (copy the built exe there) |
| QML tests | `tools/tests/pxlabs_mapping/run_qml_tests.sh` (239 pass, rev H) |
| CLI tests | `python3 test_pxlabs_mapping_cli.py` (41 pass) |
| Bus harness | `tools/tests/pxlabs_bus_harness/run.sh` (mapping, 30 checks) and `run_nav.sh` (AutoNav Stop order + heartbeat, 14 checks) |
| CLI build | PyInstaller with `tools/pxlabs_cli.spec`; copy `pxlabs_cli.exe` + `_internal` to `bin\tools\` |
| Tags | `PXLABS-vX.Y.Z` releases, `PXLABS-vX.Y.Z-rcN` candidates; annotated; frozen once pushed |

### 10.6 UI freeze of 2026-12-24 (fixed in `61b3e7b24`)

| Item | Detail |
|---|---|
| Symptom | G-Control stopped responding about 15–20 s after start; one CPU core fully used |
| Condition | a saved map loaded (it is reloaded at every start) and live lidar on |
| Cause | Qt 6.11.1 defect: the buffer of Canvas `createImageData()` is subtracted from the JavaScript memory counter when freed, but never added. The counter goes below zero and every JavaScript allocation runs a full garbage collection. |
| Effect | one lidar scan took about 2.2 s to decode at 5 scans/s, so the UI never caught up |
| Fix | clean map drawn with `fillRect` runs; filter runs only when **Clean** is on; lidar decoding without per-character allocations |
| Regression test | `test_zz_memory_counter_survives_clean_map` (fails on the old filter, passes on the new one) |
| Runtime check | saved map + Clean + live lidar, 95 s: 19 of 19 checks responsive |
| Affected | local builds with the clean map (from `e4573f4bb`) up to `e985ff48e` |

> **CAUTION** — Do not use `createImageData()` in any G-Control QML file while the application is built with Qt 6.11.1.

10.6.1 To diagnose a similar freeze, start G-Control with `QT_LOGGING_RULES=qt.qml.gc.allocatorStats.debug=true` and `QT_FORCE_STDERR_LOGGING=1`, and read `new unmanaged heap`. A value near 18446744073709551615 means the counter is below zero.

### 10.7 Video faults of 2026-12-25

| Item | `WAITING FOR VIDEO` although the stream arrives | Video up to about 18 s late |
|---|---|---|
| Where | G-Control | rover (companion computer) |
| Cause | On Windows a helper program (`map-live`, `nav-watch`, …) inherited G-Control's open video socket. After a video restart the copy kept UDP 5600 bound and got the packets. In addition the 3 s watchdog was shorter than the ~8 s between two full pictures. | The encoder got too little processor time and queued old pictures instead of dropping them. |
| Fix | `1502d4128`: helpers inherit only stdin / stdout / stderr; 10 s more for the first full picture (UDP video only) | companion watchdog: more than 2 s behind for 6 s → the encoder restarts and drops the old pictures (installed 2026-12-25, 11:34) |
| Check | `netstat -ano -p udp`: exactly **one** line for port 5600 | compare RTP time with arrival time at `127.0.0.1:5600` |
| Result | before: 3 sockets, port reopened every ~6 s, no decoder; after: 1 socket, decoder active | before: up to ~18 s; after: 0–2 s, no packets lost |

> **CAUTION** — Any new program started from G-Control with `QProcess` must call `pxlabsInheritOnlyStdio()` first.

10.7.1 A change to `nav-watch` must be tested the way G-Control uses it: **one** heartbeat, then wait. The answer must come in less than 4 s. A steady row of heartbeats hides faults.

---

## 11. Troubleshooting

| Symptom | Likely cause | Action |
|---|---|---|
| G-Control does not open | an instance is still starting (≈2.5 min) or hidden | wait; check Task Manager for one `G-Control.exe`; do not start a second |
| Video missing, link up | `streamEnabled=false` | close G-Control, set it `true` in the settings file, reopen |
| `WAITING FOR VIDEO` stays for more than 15 s, link up, `streamEnabled=true` | build older than `1502d4128` (§10.7) | close and reopen G-Control; use the fixed build |
| Video late | companion overloaded, or a short pause on the link | do not drive by video; wait. If it stays late, report the time to the companion operator |
| Grey rover on the map | the rover only guesses its place after a power-off | §6.8.6 |
| **Blocked** tab: `The rover software does not support blocked areas yet` | rover commands missing | nothing to do at this revision |
| G-Control freezes about 15–20 s after start | build older than `61b3e7b24` with a saved map loaded (§10.6) | use the fixed build. Workaround: close G-Control, set `pxlabs_fly_indoor_mapview=` (empty) in the settings file, do not press **Maps → View** |
| `no Qt platform plugin could be initialized` | the runtime folder was copied to another location | start G-Control from its original folder |
| **Start mapping** refused or not available | a map build is running | wait for the end of the build (§6.4.3) |
| Start not available: `Rover does not report if its position is known: update the companion` | the rover still runs the old nav manager | deploy the companion update (§13.21) |
| Start not available: `Rover position not found on this map yet` | no accepted map match in the last 5 s | wait at least 30 s; if it stays, drive a little in Manual |
| Video gone after G-Control was reopened, other data OK | a program started by an older build (Tracker Station) still holds the video port UDP 5600 | end the leftover `pythonw.exe` in Task Manager or restart the PC, then reopen G-Control; fixed for apps started by the `TRK` chip |
| `TRK OFF` | tracker bridge not running (it starts by itself only in cluster mode) | start the bridge, see the Tracker Station manual |
| `Comp` grey/red, Indoor says companion not reachable | WFB link or SSH address | check the link chips and Settings → PXLABS (§4.1) |
| Sensor row `not measured` after reconnect | status not refreshed | press **Check status** |
| `✗ Dead:` sensor during recording | sensor or its driver stopped on the rover | stop and save, fix, record again |
| `Map file … is missing on this PC` | local cache cleared | Indoor → Maps → **View** again |
| Saved map off-centre in Fly View | window resized after you moved the map | press **Fit** |
| Places tab read-only | places could not be read for this map | **Retry**; check the companion link |
| Rover not drawn on the saved map | position function off, still searching, or another map open | read the amber line and act as in §6.8.5 |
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
| 12.19 | Saved map open, Clean on, live lidar on, 2 minutes | G-Control stays responsive | ☐ |
| 12.20 | Relocalisation test (Procedure B2), two recordings | both `✓ Saved`; companion confirms both files | ☐ |
| 12.21 | `TRK` chip, tracker bridge not running | grey `TRK OFF`; click opens Tracker Station; right-click opens the file selection | ☐ |
| 12.22 | `TRK` chip, tracker bridge running | same state, bearing and distance as Tracker Station | ☐ |
| 12.23 | AutoNav Start before the rover has found its position (companion update deployed) | Start not available: `Rover position not found on this map yet`; rover not drawn on the map | ☐ |
| 12.24 | Position function running, rover parked on its map | green rover at its real place, red points on the walls | ☐ |
| 12.25 | Drive slowly in Manual through a doorway | rover on the map moves the same way; points stay on the walls | ☐ |
| 12.26 | Open another map while the function runs | no rover; the button reads `Open map <name>` | ☐ |
| 12.28 | **Stop position**, then **Show position**, rover parked | position off; then the rover comes back on the map by itself | ☐ |
| 12.29 | Switch the rover off and on, push it a little | position comes back without typing; video comes back without reopening G-Control | ☐ |
| 12.30 | As 12.29, camera facing a cupboard | grey rover; **Yes, the rover is here** → position confirmed | ☐ |
| 12.31 | **Blocked** tab: draw, save, reopen G-Control (`zones` commands live) | areas come back from the rover | ☐ |
| 12.32 | Wave a hand in front of the camera | seen in the video in less than about 1 s | ☐ |
| 12.27 | Swap video and map, swap back | small panel shows the whole map; big map keeps zoom and place | ☐ |
| 12.7 | Add, move, face, rename, delete a place; reopen G-Control | places kept (stored on the rover) | ☐ |
| 12.8 | Create a mission with 3 steps and waits; reopen G-Control | mission kept; route drawn in Indoor and Fly View | ☐ |
| 12.9 | Fly View, rover with no GPS fix, Map = Auto | indoor map after ~5 s | ☐ |
| 12.10 | AutoNav panel, nav manager NOT deployed | `Rover nav: nav manager not running`; Preview / Send / Start not available; STOP answers with an error, nothing moves | ☐ |
| 12.13 | Nav manager deployed, rover disarmed: Go here → Preview path | blue path drawn; reason shown for a goal on an obstacle | ☐ |
| 12.14 | Send to rover (disarmed) | `✓ Sent`; status `plan loaded`; rover does not move | ☐ |
| 12.15 | Arm in Manual, then AutoNav (wheels off the ground) | status `in AutoNav, holding: slide Start`; wheels still | ☐ |
| 12.16 | AutoNav stop test (§2.5, a–f) | every line stops the wheels in the time given | ☐ |
| 12.17 | Slide Start, then ■ STOP, then slide Continue | drives / stops with plan kept / continues | ☐ |
| 12.18 | Close G-Control while driving (wheels off) | rover holds within ~7 s (`link_lost`) | ☐ |
| 12.11 | Rover connected, any mode | no HOLD button in Fly View | ☐ |
| 12.12 | Drone connected (when available) | outdoor map, no indoor switch | ☐ |

---

## 13. Known limits and open items

| # | Item | Owner |
|---|---|---|
| 13.1 | Live position: check while driving in Manual. Start / stop button: done (rev H) | operator |
| 13.2 | Rover nav manager + map-frame Nav2 + motion permit: built offline, deploy needs operator go after mapping drive, reloc pass rule and wheels-off tests | companion + operator |
| 13.3 | AutoNav panel built (rev D); needs the evening bench test with the rover (§12.10–12.18) | operator |
| 13.11 | Keep the plan after a stop, `nav-stop`, Start guard (`stop_seq` + `plan_id`): done by the companion (offline, `ee41761`) | — |
| 13.13 | Status stream: G-Control changes to the rover's own `nav-watch` by itself as soon as its lines carry `hb`; live on the companion since 2026-12-25 12:00. Checked the same day: G-Control changed over by itself, 40 of 41 answers came over it. Tried once per connection | done |
| 13.14 | Indoor position accuracy: the rover refuses Start above `eph` 3.0 m; indoor value unknown until measured | operator decision |
| 13.4 | AutoNav stop test (§2.5), wheels off | operator + companion |
| 13.5 | Outdoor safety tests: RC loss, kill switch, standoff | operator |
| 13.6 | Speed / time limits confirmed by the operator | operator |
| 13.7 | GPS-degraded outdoor policy: change `EKF2_*` (shared with drone) or rover AutoNav code only | operator decision |
| 13.8 | Missions stored on the rover (rover commands exist; panel still uses this PC's copy and sends the steps) | G-Control |
| 13.9 | RGB-D 3D view from a real moving mapping drive | companion |
| 13.10 | RC8 installer | G-Control, after runtime acceptance |
| 13.12 | **Move to MAVLink (to plan, operator 2026-12-24):** AutoNav (preview, Send, Start, STOP, Cancel, status/keep-alive) and the other functions that use SSH today (mapping, places, missions, camera, WFB tools), so that everything runs over the one vehicle link. SSH stays only as a maintenance path. | G-Control + companion |
| 13.15 | Pass rule for the relocalisation test: decided 2026-12-24 (§6.4a.8). Rover command that stores the result per recording is still to be built | companion |
| 13.21 | Rover nav manager runs display-only (`ros2_ws` `744dde6`): no Start possible | operator go |
| 13.22 | Panel reports `no start guard (plan_id + stop_seq)` with the running manager: cause to be confirmed, must be solved before any drive test | companion |
| 13.26 | Create a map from G-Control alone. Agreed with the companion 2026-12-25; first real run passed (`Trial_House`), rover commands live since 12:00. Open: `zones`, test-drive judging, build continuing after a power cut, `map-accept`, G-Control screens | companion + G-Control |
| 13.24 | First video picture came about 4 minutes after opening once: probably the fault of §10.7 (fixed); watch for it | operator |
| 13.25 | 🔴 "Do not enter" areas on `Indoor_House_nocrop`: glass balcony door and the bureaus. Drawing screen built (§6.7a); storing and enforcing them on the rover is open. **No indoor AutoNav on the floor before they exist and Start is refused without them** | companion, then operator |
| 13.23 | Manual drive with live matching 2026-12-25: 394 of 394 frames after the first match, 18.5 m, three rooms; one position jump at the upper doorway, cause unknown, one slow repeat wanted | operator + companion |
| 13.16 | After **Stop & save**, verify the recording on the rover (folder, size, duration) before reporting success | G-Control |
| 13.17 | Relocalisation recording as a guided step after the build; map status `built / reloc recorded / passed / failed` | G-Control |
| 13.18 | Log of every companion command with time and result | G-Control + companion |
| 13.19 | "Mast DOWN?" check before Start for indoor AutoNav | G-Control |
| 13.20 | Map `Indoor_House`: evaluated 2026-12-24, setup visicp, after the first match: 320/320 and 140/140; second build without the old image crop (`Indoor_House_nocrop`): 319/319 and 144/144. Both meet the rule. **Operator yes, choice of map, and rover config (visicp, no crop) still open** | operator + companion |
| 13.27 | Video pauses of 1–2 s, now and then, after the fix of §10.7: the rover kept sending and no packet was lost, so the cause is after the rover (relay or PC) | G-Control + companion |
| 13.28 | Codex review 2026-12-25 of `d83dbc8a4`–`1502d4128`: GitHub and supervised Manual driving conditionally OK, **AutoNav and installer NO-GO**. Still open: a map can open late after the rover matched another one; a restored map picture is not checked again; data already late at connection is not noticed; very large maps untested. Later commits are not reviewed yet | G-Control |
| 13.29 | `Trial_House` is a test map: do not use it for missions | operator |
