# G-Control 4 — User and Technical Manual

| Field | Value |
|---|---|
| Document | PXL-GC-UM-001 |
| Revision | L (draft for operator review) |
| Date | 2026-12-26 |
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
| I | 2026-12-25 | A new map is made step by step from G-Control: record, build, blocked areas, accept (§6.3–6.4). One mapping drive is enough; test drives are optional and only warn (operator decision, §6.4a). Blocked areas stored on the rover (§6.7a). Status stream with acknowledged heartbeat, more Start checks (§6.9, §10.2). Comparison with the original QGroundControl (§10.8). Obstacle ring listed as future work (§13.30). Statuses, troubleshooting, acceptance and open items updated. |
| J | 2026-12-25 | Safety line round the rover and `too narrow here` at places (§6.4). **Obstacle removed** (§6.7a.7), shown only when the rover software supports it. Button to switch the rover to the map shown, also while it searches. Unsaved areas and places survive a crash. AutoNav window movable, never under Camera View |
| K | 2026-12-26 | **Terra is on the floor** before arming (§6.10.1a). Tested on the rover 2026-12-26: disarmed on the floor, and 25 s armed in AutoNav without Start. No self-driven run yet: the stop trials come first |
| L | 2026-12-26 | Build date, time and commit in the title bar and the menu (§5.0). System Control panel stays below the Video / Photo buttons (§5.0a). Ground Station page listed as future work (§13.45) |

---

## 1. Scope

1.1 This manual covers the operation of G-Control 4 and the technical details needed to maintain it. G-Control is the PXLABS ground control station, based on QGroundControl 5.1.5. It is one application for all PXLABS vehicles.

1.2 Standard QGroundControl functions (Plan View, parameters, vehicle setup, analyse tools) work as in upstream QGroundControl and are not repeated here. This manual describes the PXLABS additions only.

1.3 Feature status at this revision:

| Feature | Vehicle | Status |
|---|---|---|
| WFB link chips, relay, companion recovery tools | all | Released (RC6/RC7) |
| Indoor mapping: record, build, list, view maps | rover | Built, used on the bench |
| New map step by step: record, build, blocked areas, accept; optional test drives | rover | Built; rover commands live since 2026-12-25; full run with one recording from G-Control still to be done (§6.4) |
| Live lidar view (mount-corrected, heading-up) | rover | Built, operator-checked 2026-12-24 |
| Fly View indoor map (Auto / Indoor / Outdoor), clean floor plan | rover | Built, operator-checked 2026-12-24 |
| Named places (stored on the rover) | rover | Built, operator-checked |
| Mission editor | rover | Built (stored on this PC); runs from the AutoNav panel |
| AutoNav panel: Go here / Mission, preview, Send, Start, STOP, Cancel | rover | Built and used with the real rover up to `Ready to arm` and 25 s armed (2026-12-26); **Start not used yet** (§2.5a) |
| Live rover position on a saved map, starts by itself | rover | Working, operator-checked parked 2026-12-25; drive check pending (§6.8.4) |
| "Maybe here" marker, **The rover is here** | rover | Built; rover command live since 2026-12-25 12:00; not yet used from G-Control (§6.8.6) |
| Blocked areas (**Blocked** tab) | rover | Built; stored on the rover, first real save 2026-12-25; stopping at them not driven yet (§6.7a) |
| Autonomous drive (companion `rover_nav_manager`) | rover | Unlocked by the operator 2026-12-25. Standing tests passed 2026-12-26. **No self-driven run yet: stop trials first (§2.5a)** |
| Safety line, `too narrow here` | rover | Built, seen correct on the real map 2026-12-26; information only (§6.4) |
| **Terra is on the floor** | rover | Working on the rover since 2026-12-26 (§6.10.1a) |
| **Obstacle removed** | rover | Built in G-Control; hidden until the rover software supports it (§6.7a.7) |
| Outdoor AutoNav | rover | Design agreed (§7), not built |

> **WARNING** — **The rover is unlocked: the AutoNav Start slide (§6.9) can make it drive**, also after a restart of the rover. Driving and stopping by itself are not proven yet. Do not slide Start before the stop trials (§2.5a) are allowed and passed.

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
| b | — | removed: Hold is not a way to stop indoors (§2.6) |
| c | nav manager frozen on ROZ-NAV2 (`kill -STOP`, run by the companion operator; then `kill -CONT`) | wheels stop within 0.3 s (motion permit timeout) |
| d | disarm | wheels stop at once |
| e | G-Control **Stop** (`nav-stop`) | wheels stop within ~0.1 s; plan kept, Start = continue |
| f | Nav2 stops publishing (`controller_server` frozen, companion operator) | wheels stop within 0.5 s (`/cmd_vel` timeout) |

> **NOTE:** Since 2026-12-26 the rover uses the wheel speed for its position indoors and must stand on the floor for it (§6.10.1a). This bench test can therefore not be done with a loaded indoor plan. The stops are proved on the floor instead, §2.5a. Lines (c) and (f) stay open.

2.5.1 Line (a) answers the open PX4 question: does PX4 keep the last throttle when the mode changes? The companion cannot help there, because its commands no longer reach the motors.

2.5.2 Lines (c) and (f) work only with the motion permit deployed (`autonav_mode`, `motion_permit.required:=true`). Without it a frozen manager does **not** stop the rover. Do not use `systemctl stop` for (c): that tests the polite cancel, not the guaranteed stop.

2.5.3 Record the result and the time to stop for each line. Repeat after any PX4 or companion update that touches AutoNav.

2.5a **Stop trials on the floor** (agreed 2026-12-26, all open). Only after the companion's review allows them and with the operator's own go for each drive. One person at the kill switch, one at G-Control. Straight free floor, speed 0.15 m/s.

| # | Drive | Stop | Result |
|---|---|---|---|
| 1 | about 0.3 m | RC kill switch | ☐ |
| 2 | about 0.3 m | RC to Manual, sticks centred | ☐ |
| 3 | about 0.3 m | **STOP** in G-Control | ☐ |
| 4 | 1 m goal | arrives and stops by itself | ☐ |
| 5 | 2 m goal | arrives and stops by itself | ☐ |

Passed = all wheels at rest within 1.0 s and 0.30 m of the action (proposed limits), then 3 s still. Any swinging, reversing or lost position: kill switch, no further drive that day.

Standing tests passed on 2026-12-26: disarmed on the floor (plan sent, floor confirmed, 3 min ready, cancelled, repeated); 25 s armed in AutoNav without Start, wheels at rest, position uncertainty at most 0.29 m.

2.6 **WARNING — Hold does not stop the rover indoors.** PX4 allows Hold only with a valid global position (GPS). Without it an ARMED rover refuses the change and **stays in AutoNav**, still driving. The **Pause** button of the original QGroundControl also requests Hold and is refused the same way. PX4 then reports "Switching to Hold is currently not available". Read in the PX4 source, not tried armed. Stop with G-Control **STOP**, RC to **Manual** with the sticks centred, or the RC kill switch (channel 12).

2.6a **Installers are run by the operator only.** Builds are handed over with the install command; nobody installs on the operator's PC on their behalf.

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

5.0 **Which build is running.** The title bar and the menu (G-Control icon, top left) show the build, for example `build 2026-12-26 11:10 (18bd12de6)`: date and time of the build on the build PC, and the source commit. A `+` after the commit = built with changes that were not committed. Give this line with every fault report.

5.0a **System Control panel** (tab `‹` at the right edge): stays below the Video and Photo buttons. Closed, only the tab is shown.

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

6.1.1 Indoor work is done in this order:

| Stage | Tab | Result | Rover moves? |
|---|---|---|---|
| 1. Record | Mapping | a sensor recording (bag) on ROZ-NAV2 | yes — **operator drives in Manual** |
| 2. Build | Mapping | a saved map (`<name>.yaml` + PNG); starts by itself after the recording | no |
| 2a. Blocked areas | Blocked | glass, mirrors and steps down marked, or confirmed that there are none | no |
| 2b. Accept | Mapping | the operator accepts the map; only accepted maps are used for the position | no |
| 3. Mark | Places | named places on that map, stored on the rover | no |
| 4. Plan | Mission | an ordered route through places, stored on this PC | no |

6.1.2 Where the data lives:

| Data | Location | Shared? |
|---|---|---|
| Recordings | ROZ-NAV2 | rover |
| Saved maps | `~/rover_data/maps/<map>.yaml` + image | rover (Terra and ROZ-NAV2) |
| Places, blocked areas | rover, next to the map | rover — every G-Control sees the same ones |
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

6.3.1 In **Mapping**, enter a **Map name** (1–40 characters: letters, digits, `_`, `-`). The default is `map_YYYYMMDD_HHMM`.

6.3.2 Press **Record a new map** and confirm. If the name is already used, G-Control proposes the next free one. The recorder starts in 10–15 s. The status changes to `● Recording. Drive slowly in Manual.` and the **MAP REC** chip appears.

6.3.3 Drive the rover by RC, in Manual:
- slowly (walking pace or less), with smooth turns
- along every wall and through every room you want on the map
- pass the same spots twice where you can (helps the map builder close loops)
- **finish where you started**

> **NOTE** — Set the mast down before the drive.

6.3.4 Watch the recording window (it can be dragged and closed; the MAP REC chip reopens it). It shows elapsed time, recording size, free space, sensor health and a mini lidar view.

> **CAUTION** — A red sensor row (`✗ Dead: …`) means a required sensor stopped. The recording continues but may be useless. Stop, find the cause, record again.

6.3.5 G-Control warns at **15 minutes** and when the rover has **less than 5 GB** free: `Return to the start point and stop.`

6.3.6 Back at the start point, press **Stop & save** and confirm. Expected: `✓ Saved <size> GB, <time> min → <folder>`. The rover then starts to make the map by itself (§6.4).

### 6.4 Procedure B — From the recording to an accepted map

6.4.1 The card **New map: `<name>`** in the **Mapping** tab shows the steps. The work runs on the rover. G-Control may be closed; after a power-off the rover continues an interrupted build.

| Step | Shown | Operator action |
|---|---|---|
| 1 Record | §6.3 | drive in Manual, **Stop & save** |
| 2 Build | `Building the map <n> % · about <m> min left`, `Removing false points`, `Making the map picture` | none; about 3.3 × the drive time |
| 3 Blocked areas | `Mark glass, mirrors and steps down, or confirm there are none.` | **Open this map**, **Mark blocked areas** (§6.7a) |
| 4 Accept | `Look at the map, then accept it.` | check the picture, then **Accept this map** |

6.4.2 Before **Accept**, check: walls straight, nothing drawn twice, all glass marked. The button works only while exactly this version of the map is open and its blocked areas are read and saved. Accept covers both: if the map or its blocked areas change later, accept the map again. After Accept the rover uses the map to find its position.

> **CAUTION** — Accept only **one** map of the same place. With two, the rover cannot decide after a power-on and asks each time (`More than one map fits: choose …`).

6.4.3 **Stop making this map** stops the work; the recording is kept. After `Stopped` or `✗ Not finished: <reason>`, press **Try again with the same recording**.

6.4.4 Recording is not possible while the rover builds or checks a map. The live position pauses during that time.

6.4.5 A map can also be made from an older recording: **Maps → Build map**, choose the recording and a new map name. It then follows the same steps.

**Which map the rover uses.** Opening a map (**Choose map…**, or Maps → View) only shows it. The map the rover finds its place on can be another one; the line above the map says `✓ rover is on this map` or `⚠ Rover is on: <map>`, and the Maps tab marks it. **Accept** does not change it. To change it: open the map, press **Switch rover to this map** (line above the map, Indoor view or Fly View) and confirm. The button is also there while the rover still searches for its place on another map (after a power-on). The rover then keeps to the chosen map until its next power-on. Not possible during a recording or while AutoNav moves. A place set by hand (**The rover is here**) is tried for about 30 seconds; if the lidar points were not on the walls, the rover searches by itself again and the line above the map says that the place was not recognised: set it once more. **Weak spots** (off at first) shows orange circles: places the rover often did not recognise in the test drives. They are information, not obstacles, and block nothing. Building a map by hand from a recording and the pass value are in the Maps tab under **More options**.

**AutoNav window (Fly View).** Drag it by its title `⠿ AutoNav`; **–** makes it small (status and STOP stay), **Open** brings it back. Place and size are remembered. If you look at another map than the one the rover is on, it says only that.

**Safety line.** With a confirmed position, a line is drawn round the rover: its planning outline plus the distance the route planner keeps (normal 0.10 m). Each side has its own colour: green = clear, yellow = less than 0.10 m outside the line, red = something is inside it. The cells or lidar points inside the line are drawn red, and a text says at which corner. AutoNav then finds no path from there: move the rover a little by hand. A place or goal where the rover does not fit in any direction is marked `⚠ too narrow here`, `on an obstacle` or `not mapped`.

> **CAUTION:** The safety line is information only. It shows where the planned ROUTE keeps clear, not a distance that is guaranteed while driving: the rover follows with its plain outline, and its position can be off by about 0.2 m. The lidar sees one height; an object below or above it, and glass, can be missing. Green does not mean that the way is free.

### 6.4a Procedure B2 — Test drive (optional)

6.4a.1 **One mapping drive is enough** (operator decision 2026-12-25; the two mandatory test drives of revisions E–H are withdrawn). A test drive shows **where the rover does not know the map well**. It never blocks Accept and never allows driving.

6.4a.2 On the card, press **Record a test drive (optional)** and confirm. Start at another place, turned another way. Drive slowly in Manual for 1 to 2 minutes, then **Stop & save**. The rover checks the drive by itself.

6.4a.3 A test passes when all of these are true:
1. at least 100 pictures after the first match;
2. at least the **pass value** of them matched the map (normal 80 %);
3. the position was never lost.

6.4a.4 Results:

| Shown | Meaning | Action |
|---|---|---|
| `Not tested. A test drive is optional.` | no test drive yet | none needed |
| `✓ Test 1 · 149/157` | passed | none |
| `✗ Test 1 · 95/115 · the position was lost during the drive` | failed | look at the orange spots |
| `⚠ In the test drives the rover often did not know its place at <n> spots` | orange circles on the map, `lost 19 of 20` | drive slowly there; do not start AutoNav from there |
| `the check broke off` | no result | **Check again**; no new drive needed |

6.4a.5 The pass value is set in **Maps → More options**, line **Test drive pass value**: **Read**, change it (50 to 100), **Set**. It is stored on the rover and changes the warning only.

> **NOTE** — Light changes the result. On 2026-12-25 two daylight drives on `Trial_House`, a map recorded at night, matched 95 of 115 and 149 of 157; night drives had matched everything. Doors and objects had moved too, so the cause is not proven.

### 6.5 Procedure C — View and check a map

6.5.1 **Maps → Saved maps on the rover** lists the maps. **Show all maps** also lists older experiments. Each row shows size, node count and its state:

| Shown | Meaning |
|---|---|
| `✓ accepted` | the operator accepted this map; the rover uses it |
| `ready to accept` | finished; open **Mapping** and accept it |
| `not finished` | still being made, stopped or failed |
| `✓ reloc passed` / `✗ reloc failed` / `no test result saved` | older map with or without a test result; information only |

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

6.7a.3a The blocked areas are read as soon as a map is opened and are drawn in the Indoor view and on the Fly View map. `⚠ BLOCKED AREAS NOT SHOWN` means they could not be read yet: do not judge the map as free then.

6.7a.4 Nothing is saved by itself. `⚠ Not saved on the rover` stays until the rover has confirmed. Changes made on one map are kept when another map is opened, and offered again as **Restore unsaved changes from before**. They are also kept on this PC when G-Control is closed or crashes, and offered again when the same map (same version) is opened. They are never sent to the rover by themselves: press **Restore**, check, then **Save on the rover**. A map can have up to 50 areas.

6.7a.5 `Drawn on another version of this map`: check every area, then save again.

6.7a.6 The rover refuses an area on a place where false points were removed from the map (`zone_on_cleaned_cell`), and any change while it drives.

6.7a.7 **＋ Obstacle removed** — for an object that stood there during mapping and is gone now, so that AutoNav may use the floor again. The button appears only when the rover software supports it.

| Step | Action |
|---|---|
| 1 | Look at the spot itself, not only at the map: the object must be gone |
| 2 | Press **＋ Obstacle removed** and click the corners of just that spot (at most 1 m², at most 10 spots per map) |
| 3 | **Finish**, give it a name, **Save on the rover** |
| 4 | Accept the map again (Maps): the rover drives only on an accepted set |

The spot is drawn dashed blue. Blocked areas and the live sensors always win over it. The map picture itself is not changed. **Delete** and **Save** bring the old obstacle back.

> **WARNING** — Never use it for a wall, glass or an object that is still there.

> **WARNING** — Drawing an area does not block it by itself. The rover's planner must enforce it, and that has not been driven yet (§13.25).

### 6.8 Procedure F — Indoor map in Fly View

6.8.1 The **Map** button (top centre) has three modes; the choice is remembered:

| Mode | Behaviour |
|---|---|
| **Auto** (default) | Ground rover: shows the indoor map after **5 s without a 3D GPS fix**, and the outdoor map after 5 s with one.  |
| **Indoor** | the indoor map, ground rover only |
| **Outdoor** | always the normal satellite map |

6.8.1a With a drone or any other vehicle connected, the Fly View always shows the normal outdoor map (`Map: Outdoor (not a rover)`), also if **Indoor** was picked before. The indoor map covers the native map with its geofence, trajectory and obstacle display.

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
| `No accepted map on the rover` | no map has been accepted | §6.4 |
| `Connecting…` | the status stream has just started | wait 2–3 s |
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

6.9.2 **Status line** (`Rover: …`) — from the rover's nav manager, refreshed about once a second. This stream is also the rover's **keep-alive**: if G-Control closes, hangs or loses the link, the rover holds after about 5 to 7 s (`holding`, `G-Control link lost`). Every heartbeat must carry the number of a fresh answer from the rover, so old data in a slow link cannot keep the rover driving. Typical lines:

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

6.9.7 **■ STOP** — always available while a ground rover is connected. The rover stops at once and **keeps the plan**; slide Start to continue. Pressing it twice is harmless. G-Control sends it ahead of anything else; a Start still waiting to be sent is dropped. While the rover drives, or when its status is lost after driving, a red **■ AutoNav STOP** button also appears at the bottom centre of Fly View in every map view (also outdoor and picture-in-picture), in full-screen video, and in the **Indoor**, **Plan** and settings views. It stays when another vehicle is selected. `STOP not confirmed: use RC` = the rover did not answer.

6.9.7a The Start slide names the plan **on the rover** (`Slide to START <name>`, `Slide to CONTINUE <name> (step n)`). If that is not the goal or mission selected in the panel, an amber line says so: Send the selection first. Each Start carries the plan id and the stop counter G-Control showed; the rover refuses a Start that a later Stop or another plan made stale (`stale_start`, `plan_changed`; companion ros2_ws `ee41761`, live since 2026-12-25). Start also carries the position session and the SHA-256 of the map picture on the screen; the rover refuses it when one of them changed (`position_changed`, `map_changed`). There is no automatic second try. If G-Control is busy with another command, Start is not sent and must be slid again; it never waits in a queue. The stop counter starts at a random value each time the nav manager starts, so a Start from before a restart can never match. Without these two values from the rover, G-Control does not offer Start. If a Start gets no answer, the status line says `⚠ Start outcome unknown … Press STOP to settle it` and Start stays blocked until the rover's stop counter changes.

6.9.8 **Cancel plan** — the rover stops and the plan is **dropped**.

6.9.9 Status `⚠ NO STATUS — rover may still be moving` — the status stream stopped after the rover was driving. G-Control stops the keep-alive at once (the rover holds within ~5 s) and reconnects. Watch the rover; STOP or use the RC if unsure.

6.9.10 Feedback line (green / red) — the result of the last action. `⚠ … the rover did not answer` means the result is **unknown**: watch the rover and the status line; if unsure, STOP and use the RC.

> **WARNING** — STOP, Cancel and the keep-alive depend on the data link. The RC kill switch (channel 12) and the RC mode switch to **Manual** with the sticks centred do not, and always come first in an emergency. **Do not use Hold to stop** (§2.6).

### 6.10 Autonomous start sequence

6.10.1 Agreed with the operator on 2026-12-24 for "Go here" and missions, indoor and outdoor alike. **Arming never starts driving, and neither does switching to AutoNav. Only the operator's Start does.**

| Step | Vehicle state | Operator action | Rover |
|---|---|---|---|
| 1 | Manual, **disarmed** | choose a mission or "Go here"; check the planned path G-Control shows; press **Send to rover** | does not move; companion checks the plan |
| 1a | Manual, **disarmed**, on the floor | press **Terra is on the floor** and answer the question (§6.10.1a) | takes the wheel speed for its position; shows `Ready to arm` |
| 2 | Manual | after `Ready to arm`: **arm** | does not move (sticks centred) |
| 3 | armed | switch to **AutoNav** (RC or G-Control) | **does not move**: companion holds zero speed |
| 4 | AutoNav, armed | **slide Start** in G-Control | drives, with path planning and obstacle avoidance |
| any | AutoNav | **■ STOP** in G-Control | stops; the plan is **kept** |
| any | — | RC mode switch to Manual (sticks centred), or RC kill switch | stops; the plan is **kept** |
| 5 | armed, back in AutoNav | **slide Start** again | continues the same plan from where the rover is |

6.10.1a **Terra is on the floor.** Indoors PX4 needs the wheel speed for its position. With a wheel in the air this speed makes the motors swing, so the rover uses it only after the operator's word. The button appears after **Send**, only disarmed and only with rover software that asks for it. The word counts for this plan only and is never remembered; after a disarm the next plan needs its own. Do not arm before `Ready to arm`.

> **WARNING** — Never confirm with a wheel off the ground, for example on a stand.

6.10.2 Setup is the same as PX4 Mission mode (plan and send in Manual, disarmed). One difference on purpose: in PX4, entering Mission mode starts the route at once; here entering AutoNav does not — only the Start slide does. As in PX4, a stopped plan stays loaded and can be continued.

6.10.3 **Rover side (companion `rover_nav_manager`, ros2_ws `ee41761`, companion `4d6f8cd`)** — commands live on the rover. Start was unlocked by the operator on 2026-12-25; the stop trials (§2.5a) are still open. When the rover is set to `display_only`, it refuses every Start:

| Command | Effect | Moves the rover? |
|---|---|---|
| `plan-preview` | planned path for a goal | no |
| `goto-load` / `mission-load` | store and check a goal / mission; no Nav2 goal is created | no |
| `nav-start` | start the loaded plan; refused unless armed, in AutoNav, plan loaded and position fresh | **yes** |
| `nav-floor` | the operator's word that the rover stands on its wheels, for one loaded plan (`{plan_id, on_floor: true}`); refused while armed | no |
| `nav-status` | state and reason; G-Control must call it at least every 1 s (keep-alive) | no |
| `nav-stop` | stop now, keep the plan (Start = continue); idempotent | stops |
| `nav-cancel` | cancel every goal, drop the plan | stops |

6.10.4 Rover behaviour:
- Armed in AutoNav with no started plan → zero velocity, state `waiting_start`.
- A loaded plan is **kept** after a stop: leaving AutoNav or disarm (operator decision 2026-12-24, PX4 Mission style). To continue: back to AutoNav, slide Start; the rover continues from its current position (Nav2 re-plans, no return to the first point). There is never an automatic resume.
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
- the Fly View map stays outdoor (`Map: Outdoor (not a rover)`), whatever was picked for the rover (§6.8.1a)
- AutoNav functions are ground-rover only
- the Indoor tab talks to the companion set in Settings → PXLABS; it never sends anything to the drone's PX4

> **CAUTION** — PX4 parameters shared by rover and drone firmware (for example `EKF2_*`) must not be changed for rover AutoNav without checking the effect on the drone.

---

## 9. (Withdrawn)

9.1 The HOLD button was removed in revision C at the operator's request. Stop the rover with the RC mode switch to Manual (sticks centred) or the RC kill switch (§2.2), not with Hold (§2.6).

---

## 10. Technical reference

### 10.1 Source files (PXLABS additions, `src/`)

| File | Purpose |
|---|---|
| `FlyView/PXLABSIndoorView.qml` | Indoor tab: Mapping, Maps, Places, Blocked, Mission |
| `FlyView/PXLABSLocator.qml` | live position on / off, rover state messages, guess and "the rover is here" rules |
| `FlyView/PXLABSPlaceRover.qml` | grey marker, press-and-drag, buttons (both map views) |
| `FlyView/PXLABSZones.qml`, `PXLABSZoneCanvas.qml` | blocked areas: model and drawing |
| `FlyView/PXLABSSafety.qml` | safety line and `too narrow here`: reads the raw map, blocked areas, removed obstacles and lidar; information only |
| `Utilities/PXLABSChildProcess.h` | helper programs inherit only stdin / stdout / stderr (§10.7) |
| `FlyView/PXLABSMappingRecorder.qml` | recorder state machine (start/stop/status, sensor health) |
| `FlyView/PXLABSMapCreate.qml` | new map step by step, optional test drives, pass value |
| `FlyView/PXLABSNavStop.qml` | AutoNav STOP button (Fly, Indoor, Plan) |
| `Toolbar/PXLABSIndicators.qml` | PXLABS toolbar chips |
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
| `map-record-start` / `-status` / `-stop` | recording; `--purpose map` makes the map after Stop, `--purpose test --name <map>` is a test drive |
| `map-build-start` / `-status` / `-stop` | map build |
| `map-create` / `-status` / `-stop` | make a map from a recording; job on the rover |
| `map-accept` | accept a finished map with its blocked areas (`{sha256, zones_id}` on stdin; `zones_id` optional) |
| `map-test` | check a recorded test drive again |
| `map-pass-rule` (`--percent`) | read / set the pass value of the test drives |
| `map-list` (`--all`) | list saved maps |
| `map-get` | download a map into the local cache (SHA-256 checked) |
| `map-live` | live lidar stream (display only) |
| `map-places-get` / `map-places-put` | read / write the places of one map (max 256 KB, 500 places) |
| `map-missions-get` / `map-missions-put` | read / write the missions stored on the rover (not used by the panel yet) |
| `nav-plan-preview` / `nav-goto-load` / `nav-mission-load` | path preview, store a goal / mission (JSON on stdin, max 64 KB); never drive |
| `nav-start` | start or continue the loaded plan (`plan_id`, `stop_seq`, `epoch`, `sha256` on stdin, all four required) |
| `nav-stop` / `nav-cancel` | stop and keep the plan / stop and drop it; jump the G-Control queue |
| `nav-status` | one status reply |
| `map-loc-start` / `-stop` / `-status` | live position on the rover: start on a map, stop, state |
| `map-loc-here` (`--name --x --y --yaw`) | "the rover is here": metres and radians in the map frame; the lidar must agree |
| `map-zones-get` / `map-zones-put` | read / write the blocked areas and, if supported, the removed obstacles (`cleared`) of one map (whole set, JSON on stdin) |
| `nav-watch` | status stream over one SSH session. G-Control sends `<heartbeat>:<ack>` about every 0.5 s; `ack` = number of an answer received less than 3 s ago. Without a valid acknowledgement the keep-alive is not renewed; the rover side ends 2 s after the last heartbeat |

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
| `pxlabs_unsaved_zones`, `pxlabs_unsaved_places` | edits the rover has not confirmed yet (crash protection) |
| `PXLABSTracker/stationApp` | Tracker Station app selected with right-click on the `TRK` chip |
| `PXLABSTracker/host`, `port` | tracker bridge address (default `127.0.0.1`, `7411`) |

### 10.5 Build and test (developer)

| Item | Command / path |
|---|---|
| Qt | `E:\qgc-autonav-qt\6.11.1\msvc2022_64` |
| Build | `cmake --build E:\g-control-build-5.1.5 --config Release --target G-Control` |
| Test runtime | `E:\gc6-release\rc7-test\bin\G-Control.exe` (copy the built exe there) |
| QML tests | `tools/tests/pxlabs_mapping/run_qml_tests.sh` (282 pass) |
| CLI tests | `python3 test_pxlabs_mapping_cli.py` (39 pass) |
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

### 10.8 Comparison with the original QGroundControl

Checked 2026-12-25 against tag `qgc-v5.1.5-base` by reading every changed line. All other PXLABS files are additions. The comparison is by source code; the drone and a full native function test were not run (§13.31).

| Original file | Change | Effect on native functions |
|---|---|---|
| `Vehicle/Vehicle.*`, `StandardModes.*` | two read-only properties (`groundRover`, `selectableModeNames`) | none; arming, mode change and commands unchanged |
| `AutoPilotPlugins/PX4/PX4FlightModes.qml` | external modes shown with their name | display text only; stored values unchanged |
| `FlightMap/FlightMap.qml` | no pan / zoom while the indoor map covers it | outdoor map unchanged |
| `FlyView/FlyView.qml`, `FlyViewCustomLayer.qml` | indoor map, panels, STOP | instruments, tool strip and warnings stay above the map; the movable PXLABS panels are hidden while QGC asks to confirm an action |
| `Toolbar/FlyViewToolBar.qml` | PXLABS chips beside the native indicators | when there is no room, the native indicators come first |
| `Toolbar/SelectViewDropdown.qml`, `AppSettings` | extra menu entries | none removed |
| `MainWindow/MainWindow.qml` | Indoor view, red warning bar below the toolbar | closing is refused while a radio change runs, and asks before unsaved blocked areas or places are lost |
| `QGCApplication.cc` | settings folder `PXLABS`, import of the old settings at first start | none |
| `GstVideoReceiver.cc` | 10 s more for the first UDP picture | §10.7 |
| `nullsoft_installer.nsi` | own folder and names, installs beside version 3; crash dumps go to `%LOCALAPPDATA%\PXLABS\G-Control4\CrashDumps` | no upgrade in place: uninstall first |

10.8.1 Unchanged source: guided actions and confirm slider, emergency stop, arming indicator, pre-flight checklist, vehicle warnings, critical message window, geofence and rally editors, GPS / battery / RC indicators, parameters, firmware, joystick.

10.8.2 No PXLABS screen arms the vehicle, changes its mode or sends it a MAVLink command.

10.8.3 While the indoor map is shown (ground rover), the native obstacle display, geofence and trajectory on the map are covered. The live lidar is shown instead.

---

## 11. Troubleshooting

| Symptom | Likely cause | Action |
|---|---|---|
| G-Control does not open | an instance is still starting (≈2.5 min) or hidden | wait; check Task Manager for one `G-Control.exe`; do not start a second |
| Video missing, link up | `streamEnabled=false` | close G-Control, set it `true` in the settings file, reopen |
| `WAITING FOR VIDEO` stays for more than 15 s, link up, `streamEnabled=true` | build older than `1502d4128` (§10.7) | close and reopen G-Control; use the fixed build |
| Video late | companion overloaded, or a short pause on the link | do not drive by video; wait. If it stays late, report the time to the companion operator |
| Grey rover on the map | the rover only guesses its place after a power-off | §6.8.6 |
| **Blocked** tab: `The rover software does not support blocked areas yet` | old companion software | update the companion |
| `✗ Not finished: <reason>` on the new-map card | the reason is in the line, for example `the rover's disk is full` | solve it, then **Try again with the same recording** |
| `No clear answer from the rover: checking.` | the reply was lost | wait; G-Control asks again. Do not press again |
| Native toolbar indicators on the left, PXLABS chips off the edge | window too narrow | normal; drag the toolbar sideways or widen the window |
| G-Control freezes about 15–20 s after start | build older than `61b3e7b24` with a saved map loaded (§10.6) | use the fixed build. Workaround: close G-Control, set `pxlabs_fly_indoor_mapview=` (empty) in the settings file, do not press **Maps → View** |
| `no Qt platform plugin could be initialized` | the runtime folder was copied to another location | start G-Control from its original folder |
| **Record a new map** refused or not available | the rover is building or checking a map | wait until it has finished (§6.4.4) |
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
| 12.5 | Wait for the build (Procedure B) | step 2 gets a tick, step 3 is active | ☐ |
| 12.6 | Maps → View; Clean on/off | floor plan and raw map both correct | ☐ |
| 12.19 | Saved map open, Clean on, live lidar on, 2 minutes | G-Control stays responsive | ☐ |
| 12.20 | Record a new map (Procedures A and B) with one drive | card goes through all steps; after **Accept** the list shows `✓ accepted` | ☐ |
| 12.33 | Record a test drive, wait for the check | result on the card; orange circles only where the rover was lost; Accept still possible | ☐ |
| 12.34 | Close G-Control during a build and reopen it | card shows the running or finished build | ☐ |
| 12.35 | Make the window narrow | battery, GPS and RC indicators stay visible | ☐ |
| 12.21 | `TRK` chip, tracker bridge not running | grey `TRK OFF`; click opens Tracker Station; right-click opens the file selection | ☐ |
| 12.22 | `TRK` chip, tracker bridge running | same state, bearing and distance as Tracker Station | ☐ |
| 12.23 | AutoNav Start before the rover has found its position (companion update deployed) | Start not available: `Rover position not found on this map yet`; rover not drawn on the map | ☐ |
| 12.24 | Position function running, rover parked on its map | green rover at its real place, red points on the walls | ☐ |
| 12.25 | Drive slowly in Manual through a doorway | rover on the map moves the same way; points stay on the walls | ☐ |
| 12.26 | Open another map while the function runs | no rover; the button reads `Open map <name>` | ☐ |
| 12.28 | **Stop position**, then **Show position**, rover parked | position off; then the rover comes back on the map by itself | ☐ |
| 12.29 | Switch the rover off and on, push it a little | position comes back without typing; video comes back without reopening G-Control | ☐ |
| 12.30 | As 12.29, camera facing a cupboard | grey rover; **Yes, the rover is here** → position confirmed | ☐ |
| 12.31 | **Blocked** tab: draw, save, reopen G-Control | areas come back from the rover | ☐ |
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
| 12.12 | Pick **Map: Indoor** with the rover, then connect the drone (when available) | outdoor map with geofence; `Map: Outdoor (not a rover)` | ☐ |

### 12.A Before the first drone flight with this version (propellers removed, or simulator)

| # | Check | Expected | Pass |
|---|---|---|---|
| 12.36 | Rover with **Map: Indoor**, then select the drone, disconnect, reconnect | outdoor map with fence and trajectory; instruments visible; no AutoNav STOP left over the drone | ☐ |
| 12.37 | Narrow window, toolbar scrolled fully, change vehicle; open the battery, GPS, RC and mode pages | arming state visible again; every page opens | ☐ |
| 12.38 | Pre-flight checklist, arm, disarm, mode change | as in the original QGroundControl | ☐ |
| 12.39 | Simulator: takeoff, pause, RTL, land, emergency stop, each once confirmed and once cancelled | slider free, not covered by a panel or the red warning bar | ☐ |
| 12.40 | Upload a mission and a geofence and read them back; close G-Control with unsaved edits, answer No, then Yes | same data; closes only after Yes | ☐ |
| 12.41 | Video: start, loss, return, small picture, full screen; telemetry loss and return | warnings and controls stay usable | ☐ |

---

## 13. Known limits and open items

| # | Item | Owner |
|---|---|---|
| 13.1 | Live position: check while driving in Manual. Start / stop button: done (rev H) | operator |
| 13.2 | Rover nav manager: unlocked by the operator 2026-12-25 and stays so after a restart. Not proven in motion | companion + operator |
| 13.3 | AutoNav panel: Preview, Send, floor question, Cancel used with the rover 2026-12-26. Start, STOP and Continue open (§2.5a) | operator |
| 13.11 | Keep the plan after a stop, `nav-stop`, Start guard (`stop_seq` + `plan_id`): done by the companion (offline, `ee41761`) | — |
| 13.13 | Status stream: rover's own `nav-watch` only, with acknowledged heartbeat, live 2026-12-25. Check before installation: 81 of 81 answers | done |
| 13.14 | Position uncertainty indoors, measured 2026-12-26 at standstill: 0.09 to 0.71 m in 3 min disarmed, 0.13 to 0.29 m in 25 s armed. The rover refuses above 3.0 m. While driving: open | operator + companion |
| 13.4 | 🔴 Stop trials on the floor (§2.5a). Lines (c) and (f) of §2.5 have no agreed replacement yet | operator + companion |
| 13.5 | Outdoor safety tests: RC loss, kill switch, standoff | operator |
| 13.6 | Speed / time limits confirmed by the operator | operator |
| 13.7 | GPS-degraded outdoor policy: change `EKF2_*` (shared with drone) or rover AutoNav code only | operator decision |
| 13.8 | Missions stored on the rover (rover commands exist; panel still uses this PC's copy and sends the steps) | G-Control |
| 13.9 | RGB-D 3D view from a real moving mapping drive | companion |
| 13.10 | RC8 installer | G-Control, after runtime acceptance |
| 13.12 | **Move to MAVLink (to plan, operator 2026-12-24):** AutoNav (preview, Send, Start, STOP, Cancel, status/keep-alive) and the other functions that use SSH today (mapping, places, missions, camera, WFB tools), so that everything runs over the one vehicle link. SSH stays only as a maintenance path. | G-Control + companion |
| 13.15 | Test drive rule: 80 % and position never lost, warning only (operator decision 2026-12-25, §6.4a). Replaces the 95 % rule of 2026-12-24 | done |
| 13.21 | Closed: the display-only mode ended 2026-12-25 (see 13.2) | done |
| 13.22 | Start guard (`plan_id` + `stop_seq`): the message did not appear any more on 2026-12-26 with a loaded plan. Final check with the first Start | companion + operator |
| 13.26 | Create a map from G-Control alone: built on both sides. Open: one complete run with a recording started from G-Control | operator |
| 13.24 | First video picture came about 4 minutes after opening once: probably the fault of §10.7 (fixed); watch for it | operator |
| 13.25 | 🔴 Blocked areas for the glass balcony door and the bureaus: storing works. **No indoor AutoNav on the floor before the areas are saved on the map in use and a test shows that the rover keeps out of them** | companion + operator |
| 13.23 | Manual drive with live matching 2026-12-25: 394 of 394 frames after the first match, 18.5 m, three rooms; one position jump at the upper doorway, cause unknown, one slow repeat wanted | operator + companion |
| 13.16 | After **Stop & save**, verify the recording on the rover (folder, size, duration) before reporting success | G-Control |
| 13.17 | Test drive as a guided step: done, optional (§6.4a) | done |
| 13.18 | Log of every companion command with time and result | G-Control + companion |
| 13.19 | "Mast DOWN?" check before Start for indoor AutoNav | G-Control |
| 13.20 | Map `Indoor_House`: evaluated 2026-12-24, setup visicp, after the first match: 320/320 and 140/140; second build without the old image crop (`Indoor_House_nocrop`): 319/319 and 144/144. Both meet the rule. **Operator yes, choice of map, and rover config (visicp, no crop) still open** | operator + companion |
| 13.27 | Video pauses of 1–2 s, now and then, after the fix of §10.7: the rover kept sending and no packet was lost, so the cause is after the rover (relay or PC) | G-Control + companion |
| 13.28 | Codex review 2026-12-25 of `d83dbc8a4`–`1502d4128`: GitHub and supervised Manual driving conditionally OK, **AutoNav and installer NO-GO**. Still open: a map can open late after the rover matched another one; a restored map picture is not checked again; data already late at connection is not noticed; very large maps untested. Later commits are not reviewed yet | G-Control |
| 13.29 | `Trial_House` is a test map: do not use it for missions | operator |
| 13.30 | **Future work (operator 2026-12-25): obstacle ring** in Fly View, fed by the PX4 obstacle topic over MAVLink. On the rover it needs PX4 1.18 with rover collision prevention, or a patch for 1.17. Code parked on the local branch `future/obstacle-ring`; not in the application | later |
| 13.31 | Native QGroundControl functions with the drone (arming, modes, geofence, Plan View, video) not run with this build | operator |
| 13.32 | Installer: crash dump set-up restored in the script; check with the next installer | G-Control |
| 13.33 | Link: about 8 % of the pings to the rover lost on 2026-12-25, cause unknown | G-Control + companion |
| 13.34 | Codex full review 2026-12-25: no native function removed. Confirmed points fixed in the same revision (STOP always reachable, age of status answers, Start never queued, panels away from the confirm slider, blocked areas never dropped, old map state gives no button). Second check of `3a510449c` the same day: native functions and Manual driving conditional GO, building an installer for testing GO, **drone flight NO-GO until §12.36–12.41 have passed**. Still needed: the native functions of §13.31 tried in the running application, and the AutoNav stop test (§2.5) | operator + G-Control |
| 13.35 | Unsaved blocked areas and places survive a crash of G-Control (copy on this PC, §6.7a.4). Edits of the last half second can be lost. An area drawn on another version of the map is not offered again | done |
| 13.36 | Movable PXLABS panels can be dragged over native controls. Keep them at the edge; the native controls below cannot be pressed there | operator |
| 13.37 | **Future work (operator 2026-12-25): "Add an area to this map"**: drive only an unexplored room, starting and ending inside the known map; the rover builds a new copy with the room added, the old map stays. Not built. Until then record the whole place again in one drive (§6.3) | G-Control + companion |
| 13.38 | Never-mapped floor counted as free for the route planner until 2026-12-25 23:11. Corrected on the rover, measured: 0 of 35,297 cells open; the rover checks it live and refuses Start (`unknown_space_open`) | done |
| 13.39 | Before the first drive the companion adds: Start only with a running wheel speed bridge, stop when PX4 no longer uses the wheel speed, overspeed stop, no reverse, 0.15 m/s. New reason words are then added to G-Control | companion, G-Control |
| 13.40 | Link loss while driving: the rover holds only after 5 s, at 0.30 m/s up to 1.5 m | operator + companion |
| 13.41 | PX4 on the rover pauses for about 45 or 270 ms when it reports `Accelerometer sensor #N failure: Timeout`; cause open. Behaviour of the wheels during a pause not measured | companion |
| 13.42 | The planning distance (0.10 m) will become adjustable from 0.10 to 0.30 m; G-Control already reads `safety_m` | companion |
| 13.43 | `px4_unknown` when the live position is started is shown as the bare word: text comes with the next build (= the flight controller does not answer) | G-Control |
| 13.44 | PX4 1.18 (`v1.18.0-3.0.0-beta1`) is built and published, not flashed. Needs companion software for 1.18; after the first mission | operator + companion |
| 13.45 | **Future work (operator 2026-12-26), parked until the indoor work is finished: Ground Station page** for the Relay Station and the WSL Station (one active at a time), own addresses for each, About pages, later the setup of a new PC. Full description: `PXL-GC-FW-001_Ground_Station_Future_Work.md`. Draft on the branch `future/ground-station`; not in the application | later |
