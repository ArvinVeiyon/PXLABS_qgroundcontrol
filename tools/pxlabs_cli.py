#!/usr/bin/env python3
"""
pxlabs_cli.py  —  v2.2
CLI bridge for QGC PXLABS pages and pxlabs_cli integration.

Sudo credentials are sent through SSH standard input.

New subcommands vs v2.1 (multi-camera, vision_config_manager v2.0.0):
  companion camera-list [--all]     — camera inventory as JSON (stable id, alias,
                                      formats, role_lock, active primary/secondary)
  companion camera-set-alias --id --name   — store user alias companion-side
  companion camera-apply --primary [--secondary]  — select stream by id/alias
                                      (guarded: depth/IR nodes refused companion-side)

New subcommands vs v2.0:
  config show                       — print resolved config
  companion camera-apply            — apply camera settings via vision_config_manager
  companion camera-query --device   — query camera details via vision_config_manager list-details
  companion camera-params --device --resolution --fps --format  — set resolution/fps/format
"""

import argparse
import json
import os
import re
import shlex
import socket
import subprocess
import sys
import time
import threading
from datetime import datetime
from pathlib import Path

# Force UTF-8 output so Unicode chars from remote (●, …, etc.) don't crash on cp1252 Windows console
if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
if hasattr(sys.stderr, "reconfigure"):
    sys.stderr.reconfigure(encoding="utf-8", errors="replace")

import keyring
import paramiko

# When frozen by PyInstaller (onefile), __file__ is inside the temp extraction dir.
# Use sys.executable to get the real exe location so config is found next to the exe.
if getattr(sys, "frozen", False):
    ROOT = Path(sys.executable).resolve().parents[1]   # ..\  relative to tools\pxlabs_cli.exe
else:
    ROOT = Path(__file__).resolve().parents[1]
CONFIG_PATH = ROOT / "config" / "ssh_config.json"
LEGACY_PATH = CONFIG_PATH
if sys.platform == "win32":
    CONFIG_PATH = Path(os.environ["APPDATA"]) / "PXLABS/G-Control4/ssh_config.json"
    LEGACY_PATH = Path(os.environ.get("PROGRAMW6432") or os.environ["PROGRAMFILES"]) / "G-Control/config/ssh_config.json"

# Full path confirmed in companion repo
WFB_RLYCTL = "/usr/local/sbin/wfb-rlyctl"

# Companion-side mapping command, contract v1 (companion Claude,
# ~/pxlabs_docs/codex/outbox/2026-12-23_rover_map_contract.md). Runs on the
# companion; the recorder itself runs on ROZ-NAV2. Exactly one JSON line on
# stdout. Exit 0 = read "ok", 1 = refused/failed ("error"), 2 = usage,
# 3 = ROZ-NAV2 unreachable. Absolute path: ~/bin is only on PATH in login shells.
MAP_CMD = "/home/roz/bin/rover-map"
MAP_ACTIONS = {"map-record-start": "record-start", "map-record-status": "record-status",
               "map-record-stop": "record-stop", "map-list": "list"}
# Contract v1: 1-40 of [A-Za-z0-9_-]. G-Control also requires a leading letter or
# digit (stricter than v1, never looser). Used with fullmatch: no trailing newline.
MAP_LABEL_RE = re.compile(r"[A-Za-z0-9][A-Za-z0-9_-]{0,39}")
# End-to-end SSH deadline per action (s); the G-Control bus watchdog is a few s longer.
MAP_DEADLINE_S = {"map-record-start": 50, "map-record-status": 20,
                  "map-record-stop": 75, "map-list": 30}   # stop: companion ceiling 60 s
# Exit code when the companion itself was not reached or the reply was lost
# (SSH error / timeout): the remote outcome is UNKNOWN. 0-3 are rover-map's own.
MAP_EXIT_SSH = 4
MAP_BUILD_ACTIONS = {"map-build-start": "build-start", "map-build-status": "build-status",
                     "map-build-stop": "build-stop"}
# Live rover position on a saved map, display only (companion codex-work 5f58e88, 2026-12-25).
MAP_LOC_ACTIONS = {"map-loc-start": "loc-start", "map-loc-stop": "loc-stop", "map-loc-status": "loc-status",
                   "map-loc-here": "loc-here"}
# Making a map: job on ROZ-NAV2 (contract final 2026-12-25). map-accept: {"sha256"} on stdin.
MAP_CREATE_ACTIONS = {"map-create": "map-create", "map-create-status": "map-create-status",
                      "map-create-stop": "map-create-stop", "map-accept": "map-accept",
                      "map-test": "map-test", "map-pass-rule": "pass-rule"}
MAP_BAG_RE = re.compile(r"[A-Za-z0-9_-]{1,80}")      # bag folder name, no paths (contract R3)
MAP_DEADLINE_S.update({"map-build-start": 40, "map-build-status": 20, "map-build-stop": 40,
                       "map-get": 230})            # map-get: companion ceiling 180 s + fetch
MAP_DEADLINE_S.update({"map-create": 40, "map-create-status": 20, "map-create-stop": 40, "map-accept": 30,
                       "map-test": 40, "map-pass-rule": 20})
MAP_DEADLINE_S.update({"map-loc-start": 190, "map-loc-stop": 65, "map-loc-status": 25, "map-loc-here": 80})
# Named places per map (companion 2026-12-24, codex-work 049598d): stored next to the
# map on ROZ-NAV2, written atomically. put replaces the whole set; JSON on stdin.
MAP_PLACES_ACTIONS = {"map-places-get": "places-get", "map-places-put": "places-put",
                      # Blocked areas (glass, no-go), companion contract 2026-12-25.
                      "map-zones-get": "zones-get", "map-zones-put": "zones-put"}
MAP_DEADLINE_S.update({"map-zones-get": 20, "map-zones-put": 25})
MAP_DEADLINE_S.update({"map-places-get": 20, "map-places-put": 25})
MAP_PLACES_MAX_BYTES = 256 * 1024                  # companion limit
# Saved missions per map (companion 2026-12-24, codex-work 17b7630): whole set, atomic.
MAP_MISSIONS_ACTIONS = {"map-missions-get": "missions-get", "map-missions-put": "missions-put"}
MAP_DEADLINE_S.update({"map-missions-get": 20, "map-missions-put": 25})

# AutoNav navigation (companion rover_nav_manager, contract "Navigation", 2026-12-24).
# Only nav-start can make the rover drive, and the rover refuses it unless PX4 is armed
# AND in AutoNav AND the position is good. Loads / preview never drive. JSON on stdin.
NAV_MAP_ACTIONS = {"nav-plan-preview": "plan-preview", "nav-goto-load": "goto-load",
                   "nav-mission-load": "mission-load"}            # take <map> + JSON on stdin
NAV_ACTIONS = {"nav-start": "nav-start", "nav-floor": "nav-floor", "nav-status": "nav-status",
               "nav-stop": "nav-stop", "nav-cancel": "nav-cancel"}  # no arguments
MAP_DEADLINE_S.update({"nav-plan-preview": 45, "nav-goto-load": 25, "nav-mission-load": 25,
                       "nav-start": 20, "nav-floor": 20, "nav-status": 15, "nav-stop": 15, "nav-cancel": 15})
NAV_MAX_BYTES = 64 * 1024
# Driving status: the rover's own nav-watch answers every beat from one process. A beat is "<id>:<ack>",
# ack = id of the newest answer G-Control has received. The rover renews its keep-alive only if it sent
# that answer less than 3 s ago; "<id>:" is answered but renews nothing (companion 2026-12-25).
NAV_WATCH_CMD = MAP_CMD + " nav-watch"
NAV_BEAT_RE = re.compile(r"[0-9]{1,12}:[0-9]{0,12}")


# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------
def _default_config():
    return {
        "primary_ip": "10.5.6.100",
        "primary_port": "2222",
        "secondary_ip": None,
        "secondary_port": "22",
        "username": "roz",
        "relay_ip": "10.5.6.100",
        "relay_ssh_port": "22",
        "relay_username": "vind-admin",
    }


def load_config():
    cfg = _default_config()
    path = CONFIG_PATH if CONFIG_PATH.exists() else LEGACY_PATH
    if path.exists():
        with path.open("r", encoding="utf-8") as f:
            data = json.load(f)
        cfg.update(data)
    return cfg


def get_password(username, env_key):
    pw = os.environ.get(env_key, "")
    if pw:
        return pw
    return keyring.get_password("Drone-Control", username) or ""


# ---------------------------------------------------------------------------
# Network helpers
# ---------------------------------------------------------------------------
def is_reachable(ip, port, timeout=5):
    try:
        socket.create_connection((ip, int(port)), timeout=timeout).close()
        return True
    except Exception:
        return False


def pick_companion_host(cfg):
    primary_ip   = cfg.get("primary_ip")
    primary_port = cfg.get("primary_port", "22")
    secondary_ip   = cfg.get("secondary_ip")
    secondary_port = cfg.get("secondary_port", "22")

    if primary_ip and is_reachable(primary_ip, primary_port):
        return primary_ip, primary_port
    if secondary_ip and is_reachable(secondary_ip, secondary_port):
        return secondary_ip, secondary_port
    return primary_ip, primary_port


# ---------------------------------------------------------------------------
# SSH helpers
# ---------------------------------------------------------------------------
def _trusted_client():
    client = paramiko.SSHClient()
    client.load_system_host_keys()
    client.set_missing_host_key_policy(paramiko.RejectPolicy())
    return client


def ssh_exec(host, port, username, password, command, *, until=None, input_bytes=None):
    """Use a monotonic cutoff across the SSH handshake, command and response.
    input_bytes: sent to the remote command's stdin (not with sudo)."""
    ssh = _trusted_client()
    timer = None

    def budget(cap):
        if until is None:
            return cap
        left = until - time.monotonic()
        if left <= 0:
            raise TimeoutError("SSH deadline expired")
        return min(cap, left)

    try:
        if until is not None:
            timer = threading.Timer(budget(3600), ssh.close)
            timer.daemon = True
            timer.start()
        ssh.connect(host, int(port), username, password, timeout=budget(10),
                    banner_timeout=budget(10), auth_timeout=budget(10), channel_timeout=budget(10))
        sudo = command.startswith("sudo ")
        cmd = "sudo -Sk -p '' " + command[5:] if sudo else command
        stdin, stdout, _ = ssh.exec_command(cmd, timeout=budget(15))
        if sudo:
            budget(15)
            stdin.write(password + "\n")
            stdin.flush()
        elif input_bytes:
            stdin.write(input_bytes)
            stdin.flush()
        channel = stdout.channel
        channel.shutdown_write()
        deadline = time.monotonic() + 60
        if until is not None:
            deadline = min(deadline, until)
        out, err = bytearray(), bytearray()
        while True:
            if time.monotonic() >= deadline:
                raise TimeoutError("Remote command timed out")
            if channel.recv_ready():
                out.extend(channel.recv(32768))
            if channel.recv_stderr_ready():
                err.extend(channel.recv_stderr(32768))
            if channel.exit_status_ready() and not channel.recv_ready() and not channel.recv_stderr_ready():
                break
            time.sleep(0.01)
        status = channel.recv_exit_status()
        budget(1)
        return status == 0, out.decode(errors="ignore"), err.decode(errors="ignore"), status
    except Exception as e:
        return False, "", f"SSH error: {e}", 1
    finally:
        if timer is not None:
            timer.cancel()
        try:
            ssh.close()
        except Exception:
            pass


def sftp_get(host, port, username, password, remote_path, local_path):
    ssh = _trusted_client()
    try:
        ssh.connect(host, int(port), username, password, timeout=10,
                    banner_timeout=10, auth_timeout=10, channel_timeout=10)
        sftp = ssh.open_sftp()
        sftp.get_channel().settimeout(15)
        sftp.get(remote_path, local_path)
        sftp.close()
        return True
    except Exception as e:
        print(f"ERROR: file transfer failed: {e}", file=sys.stderr)
        return False
    finally:
        try:
            ssh.close()
        except Exception:
            pass


def sftp_put_text(host, port, username, password, text, remote_path):
    ssh = _trusted_client()
    try:
        ssh.connect(host, int(port), username, password, timeout=10,
                    banner_timeout=10, auth_timeout=10, channel_timeout=10)
        sftp = ssh.open_sftp()
        sftp.get_channel().settimeout(15)
        with sftp.open(remote_path, "w") as f:
            f.write(text)
        sftp.close()
        return True
    except Exception as e:
        print(f"ERROR: upload failed: {e}", file=sys.stderr)
        return False
    finally:
        try:
            ssh.close()
        except Exception:
            pass


def run_cmd(ok, out, err, exit_status):
    if out:
        print(out.strip(), flush=True)
    if err:
        print(err.strip(), file=sys.stderr, flush=True)
    return 0 if ok else (exit_status if exit_status is not None else 1)


# ---------------------------------------------------------------------------
# WFB config editing (wifibroadcast.cfg on companion/relay)
# ---------------------------------------------------------------------------
WFB_CFG_PATH     = "/etc/wifibroadcast.cfg"
WFB_CFG_DEFAULT  = "/etc/wifibroadcast.cfg.default"
WFB_CFG_APPLY    = "/usr/local/sbin/wfb-cfg-apply"
WFB_CFG_CONFIRM  = "/run/wfb-cfg-confirm"

# TIER1: safe to change one side; monitor-mode RX adapts (TX announces per session/packet).
# TIER2: MUST match both ends — mismatch permanently kills the link. Gated.
WFB_TIER1 = {
    "common.wifi_txpower": (100, 3000),
    "base.mcs_index":      (0, 7),
    "base.stbc":           (0, 3),   # spatial streams; init_radiotap_header rejects >3
    "base.ldpc":           (0, 1),
    "video.fec_k":         (1, 12),
    "video.fec_n":         (2, 16),
    "mavlink.fec_k":       (1, 12),
    "mavlink.fec_n":       (2, 16),
    "tunnel.fec_k":        (1, 12),
    "tunnel.fec_n":        (2, 16),
}
WFB_TIER2 = {
    "common.wifi_channel": (1, 177),
    "base.bandwidth":      (20, 40),
}
WFB_ALL_PARAMS = {**WFB_TIER1, **WFB_TIER2}

# ---------------------------------------------------------------------------
# Live radio tuning via wfb_tx_cmd (no cfg edit, no service restart)
#
# stbc/ldpc/mcs_index/short_gi/bandwidth are TX-only radiotap flags: they shape
# what THIS node transmits and say nothing about what it receives. wfb_tx keeps
# them in a radiotap header that CMD_SET_RADIO rebuilds in place, so a change
# applies immediately and a unit restart puts the cfg values back.
#
# Each stream is its own wfb_tx process with its own control port. Ports are
# ephemeral unless control_port is pinned per stream in wifibroadcast.cfg.
# ---------------------------------------------------------------------------
WFB_TX_CMD        = "/usr/bin/wfb_tx_cmd"
WFB_RADIO_CONFIRM = "/run/wfb-radio-confirm"
WFB_STREAMS       = ("video", "mavlink", "tunnel")

WFB_RADIO_RANGES = {
    "stbc":      (0, 3),
    "ldpc":      (0, 1),
    "mcs_index": (0, 7),
    "short_gi":  (0, 1),
    "bandwidth": (20, 40),
}


def _wfb_control_ports(host, port, user, pw):
    """{stream: control_port} for the running wfb_tx processes.

    services.py logs one of these per stream at startup:
        video use wfb_tx ports {0: 52807, 1: 53080}, control_port 34062
        video use wfb_tx control_port 34062
    Later lines overwrite earlier ones, so the newest boot wins.

    Needs sudo where the login user is outside the adm/systemd-journal groups
    (true on the relay, not on the companion) — otherwise journalctl silently
    returns nothing at all rather than erroring.
    """
    units = "-u 'wifibroadcast@*' -u 'wifibroadcast-cluster@*'"
    tail = f"--no-pager {units} 2>/dev/null | grep -a 'use wfb_tx' | tail -60"
    ports = {}
    # Plain "sudo " prefix on purpose: ssh_exec turns it into "sudo -S" and
    # pipes the password in. A "-n" here would make sudo refuse to read it.
    for journal in (f"sudo journalctl {tail}", f"journalctl {tail}"):
        ok, out, _err, _st = ssh_exec(host, port, user, pw, journal)
        if ok and out:
            for line in out.splitlines():
                m = re.search(r"(\w+) use wfb_tx (?:ports .*?, )?control_port (\d+)", line)
                if m and m.group(1) in WFB_STREAMS:
                    ports[m.group(1)] = int(m.group(2))
        if ports:
            break
    return ports


def _wfb_parse_radio(text):
    """wfb_tx_cmd get_radio output -> {key: int}."""
    vals = {}
    for line in (text or "").splitlines():
        m = re.match(r"\s*(\w+)\s*=\s*(-?\d+)\s*$", line)
        if m:
            vals[m.group(1)] = int(m.group(2))
    return vals


def _wfb_radio_args(vals):
    """{'stbc': 1, ...} -> '-S 1 -L 0 -M 1 -B 20 -G long' for wfb_tx_cmd."""
    parts = []
    for key, flag in (("stbc", "-S"), ("ldpc", "-L"),
                      ("mcs_index", "-M"), ("bandwidth", "-B")):
        if key in vals:
            parts += [flag, str(vals[key])]
    if "short_gi" in vals:
        parts += ["-G", "short" if vals["short_gi"] else "long"]
    if vals.get("vht_mode"):
        parts.append("-V")
        if "vht_nss" in vals:
            parts += ["-N", str(vals["vht_nss"])]
    return " ".join(parts)


def _wfb_radio_get(host, port, user, pw, streams):
    """{stream: (values, control_port)} for every stream whose port resolved."""
    ports = _wfb_control_ports(host, port, user, pw)
    res = {}
    for name in streams:
        cport = ports.get(name)
        if cport is None:
            continue
        ok, out, _err, _st = ssh_exec(host, port, user, pw,
                                      f"{WFB_TX_CMD} {cport} get_radio")
        if ok:
            res[name] = (_wfb_parse_radio(out), cport)
    return res


# Chipset families we can recognise from the driver name. LDPC matters here:
# master.cfg (still true in 25.4.27) says it is "Currently available only for
# 8812au and must be supported both on TX and RX" — so it is a property of the
# whole link, not of one card.
WFB_CHIP_FAMILIES = (
    ("rtl88xxau", "AU"),     # rtl88xxau_wfb — RTL8812AU
    ("8812au",    "AU"),
    ("rtl88x2eu", "EU"),     # RTL8812EU / RTL8822EU
    ("8812eu",    "EU"),
    ("ath9k",     "ATH9K"),  # CPE510/610 and friends
)


def _wfb_chip_family(driver):
    d = (driver or "").lower()
    for needle, family in WFB_CHIP_FAMILIES:
        if needle in d:
            return family
    return "UNKNOWN"


def _wfb_nic_info(host, port, user, pw):
    """[(iface, driver, family, mode)] for local wl* interfaces.

    Only monitor-mode cards are actually carrying WFB traffic; a managed card
    (e.g. the Pi's onboard brcmfmac) is listed but should not drive the verdict.
    """
    cmd = ("for i in $(ls /sys/class/net 2>/dev/null | grep -E '^wl'); do "
           "  d=$(ethtool -i \"$i\" 2>/dev/null | awk '/^driver:/{print $2}'); "
           "  t=$(iw dev \"$i\" info 2>/dev/null | awk '/^\\ttype/{print $2}'); "
           "  echo \"$i|${d:-unknown}|${t:-unknown}\"; done")
    ok, out, _err, _st = ssh_exec(host, port, user, pw, cmd)
    nics = []
    if ok and out:
        for line in out.splitlines():
            parts = line.strip().split("|")
            if len(parts) == 3 and parts[0]:
                iface, driver, mode = parts
                nics.append((iface, driver, _wfb_chip_family(driver), mode))
    return nics


# ---------------------------------------------------------------------------
# Per-mode RF profiles (relay standalone vs cluster)
#
# wfb-rlyctl use-standalone/use-cluster ONLY enable/disable systemd units — both
# modes read the SAME /etc/wifibroadcast.cfg. So RF settings follow you across a
# mode switch, which is wrong here: standalone is a single card that can run a
# faster/richer radio config, while cluster spans mixed radios (incl. the
# CPE610/ath9k) and wants the conservative all-cards baseline.
#
# We snapshot the mode you leave and restore the mode you enter.
# wifi_channel/bandwidth are deliberately NOT part of a profile: they must match
# the drone, and changing them on a mode switch would break the link silently.
# ---------------------------------------------------------------------------
WFB_PROFILE_KEYS = ("base.stbc", "base.ldpc", "base.mcs_index", "common.wifi_txpower")
WFB_PROFILE_PATH = "/etc/wfb-profile.%s"          # % mode
WFB_PREMODE_BAK  = "/etc/wifibroadcast.cfg.premode"

# Used only the first time a mode is entered, before a profile exists.
WFB_MODE_DEFAULTS = {
    # Mixed cluster: stbc/ldpc off for all-card compatibility (upstream uses the
    # same reasoning for [bind_base]); MCS 0 is field-proven here and the uplink
    # only carries ~200 kbit/s, so the lower rate costs nothing.
    "cluster":    {"base.stbc": 0, "base.ldpc": 0, "base.mcs_index": 0},
    # Standalone: no opinion — keep whatever is already configured.
    "standalone": {},
}


def _wfb_relay_mode(host, port, user, pw):
    """'standalone' | 'cluster' | None, from which unit is actually active."""
    cmd = ("sa=$(systemctl is-active wifibroadcast@gs.service 2>/dev/null); "
           "ca=$(systemctl is-active wifibroadcast-cluster@gs.service 2>/dev/null); "
           'echo "SA:$sa CA:$ca"')
    ok, out, _err, _st = ssh_exec(host, port, user, pw, cmd)
    if not ok or not out:
        return None
    sa = "SA:active" in out
    ca = "CA:active" in out
    if ca and not sa:
        return "cluster"
    if sa:
        return "standalone"
    return None


def _wfb_profile_read(host, port, user, pw, mode):
    """{section.key: value} from the device's saved profile, {} if none."""
    path = WFB_PROFILE_PATH % mode
    ok, out, _err, _st = ssh_exec(host, port, user, pw,
                                  f"cat {path} 2>/dev/null || true")
    vals = {}
    if ok and out:
        for line in out.splitlines():
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            k = k.strip()
            if k in WFB_PROFILE_KEYS:
                vals[k] = v.strip()
    return vals


def _wfb_profile_write(host, port, user, pw, mode, params):
    """Snapshot the RF subset of `params` into the device's profile for `mode`."""
    lines = [f"# wfb RF profile for {mode} mode — written by pxlabs_cli",
             "# channel/bandwidth are intentionally excluded (must match the drone)"]
    for key in WFB_PROFILE_KEYS:
        if key in params:
            lines.append(f"{key}={params[key]}")
    body = "\n".join(lines) + "\n"
    path = WFB_PROFILE_PATH % mode
    tmp = f"/tmp/wfb-profile.{mode}"
    if not sftp_put_text(host, port, user, pw, body, tmp):
        return False
    ok, _o, _e, _s = ssh_exec(host, port, user, pw, f"sudo cp {tmp} {path}")
    return ok


def _wfb_mode_switch(args, cfg):
    """Snapshot the current mode's RF settings, restore the target mode's, switch."""
    target_mode = args.mode
    if target_mode not in ("standalone", "cluster"):
        print("ERROR: --mode standalone|cluster required", file=sys.stderr)
        return 1

    host, port, user, pw = _wfb_target_conn("relay", cfg)

    current = _wfb_relay_mode(host, port, user, pw)
    if current is None:
        print("ERROR: could not determine the relay's current WFB mode", file=sys.stderr)
        return 1
    print(f"MODE:{current} -> {target_mode}", flush=True)

    ok, cfg_text, err, st = ssh_exec(host, port, user, pw, f"cat {WFB_CFG_PATH}")
    if not ok:
        return run_cmd(ok, cfg_text, err, st)
    live = _wfb_extract_params(cfg_text)

    # 1. Remember the mode we are leaving.
    if current != target_mode:
        if _wfb_profile_write(host, port, user, pw, current, live):
            saved = ", ".join(f"{k}={live[k]}" for k in WFB_PROFILE_KEYS if k in live)
            print(f"SAVED_PROFILE:{current} [{saved}]", flush=True)
        else:
            print(f"WARNING: could not save the {current} profile — continuing",
                  file=sys.stderr)

    # 2. Work out what the target mode should look like.
    wanted = _wfb_profile_read(host, port, user, pw, target_mode)
    source = "profile"
    if not wanted:
        wanted = {k: str(v) for k, v in WFB_MODE_DEFAULTS[target_mode].items()}
        source = "defaults"
    edits = {k: v for k, v in wanted.items()
             if k in live and str(v) != str(live[k])}

    if edits:
        print(f"RESTORE_FROM:{source} " +
              " ".join(f"{k}:{live[k]}->{v}" for k, v in edits.items()), flush=True)
        try:
            spec = ",".join(f"{k}={v}" for k, v in edits.items())
            new_text = _wfb_cfg_edit(cfg_text, _wfb_parse_params(spec))
        except ValueError as e:
            print(f"ERROR: {e}", file=sys.stderr)
            return 1
        # No wfb-cfg-apply watchdog here: the unit is about to be swapped anyway,
        # and the relay stays reachable over the local network independently of
        # the WFB link. Keep a rollback copy instead.
        ok, _o, _e, _s = ssh_exec(host, port, user, pw,
                                  f"sudo cp {WFB_CFG_PATH} {WFB_PREMODE_BAK}")
        if not ok:
            print("ERROR: could not back up the config — aborting", file=sys.stderr)
            return 1
        if not sftp_put_text(host, port, user, pw, new_text, "/tmp/wifibroadcast.cfg.new"):
            return 1
        ok, o, e, s = ssh_exec(host, port, user, pw,
                               f"sudo cp /tmp/wifibroadcast.cfg.new {WFB_CFG_PATH}")
        if not ok:
            print("ERROR: could not install the config — aborting", file=sys.stderr)
            return run_cmd(ok, o, e, s)
    else:
        print(f"RESTORE_FROM:{source} (nothing to change)", flush=True)

    # 3. Flip the unit. This restarts WFB, which picks up the config above.
    ok, o, e, s = ssh_exec(host, port, user, pw,
                           f"sudo {WFB_RLYCTL} use-{target_mode}")
    if not ok:
        print(f"SWITCH_FAILED — config rollback available at {WFB_PREMODE_BAK}",
              file=sys.stderr)
        return run_cmd(ok, o, e, s)
    print(o.strip() if o else "", flush=True)
    print(f"MODE_ACTIVE:{target_mode}", flush=True)
    return 0


def _wfb_target_conn(target, cfg):
    """(host, port, username, password) for companion or relay."""
    if target == "relay":
        user = cfg.get("relay_username", "vind-admin")
        return (cfg.get("relay_ip"), cfg.get("relay_ssh_port", "22"),
                user, get_password(user, "PXLABS_RELAY_PASSWORD"))
    ip, port = pick_companion_host(cfg)
    user = cfg.get("username", "roz")
    return ip, port, user, get_password(user, "PXLABS_COMPANION_PASSWORD")


def _wfb_parse_params(spec):
    """'base.mcs_index=2,video.fec_k=8' -> {(section, key): int_value}; validates."""
    out = {}
    for part in (spec or "").split(","):
        part = part.strip()
        if not part:
            continue
        if "=" not in part or "." not in part.split("=", 1)[0]:
            raise ValueError(f"bad param '{part}' (expected section.key=value)")
        name, val = part.split("=", 1)
        name = name.strip()
        if name not in WFB_ALL_PARAMS:
            raise ValueError(f"unknown/blocked param '{name}' "
                             f"(allowed: {', '.join(sorted(WFB_ALL_PARAMS))})")
        try:
            ival = int(val.strip())
        except ValueError:
            raise ValueError(f"{name}: value must be an integer")
        lo, hi = WFB_ALL_PARAMS[name]
        if not lo <= ival <= hi:
            raise ValueError(f"{name}: {ival} out of range [{lo}..{hi}]")
        if name == "base.bandwidth" and ival not in (20, 40):
            raise ValueError("base.bandwidth must be 20 or 40")
        section, key = name.split(".", 1)
        out[(section, key)] = ival
    if not out:
        raise ValueError("no parameters given")
    # cross-check FEC sanity: n > k whenever both are set
    for stream in ("video", "mavlink", "tunnel"):
        k = out.get((stream, "fec_k"))
        n = out.get((stream, "fec_n"))
        if k is not None and n is not None and n <= k:
            raise ValueError(f"{stream}: fec_n ({n}) must be > fec_k ({k})")
    return out


def _wfb_cfg_edit(text, edits):
    """Apply {(section,key): value} edits to cfg text; error if a key is missing."""
    lines = text.splitlines()
    cur = None
    pending = dict(edits)
    for i, line in enumerate(lines):
        m = re.match(r"\s*\[(\w+)\]", line)
        if m:
            cur = m.group(1)
            continue
        for (section, key), val in list(pending.items()):
            if cur == section and re.match(rf"\s*{re.escape(key)}\s*=", line):
                cm = re.search(r"(#.*)$", line)
                comment = f"  {cm.group(1)}" if cm else ""
                lines[i] = f"{key} = {val}{comment}"
                del pending[(section, key)]
    if pending:
        missing = ", ".join(f"{s}.{k}" for s, k in pending)
        raise ValueError(f"keys not found in remote cfg: {missing}")
    return "\n".join(lines) + "\n"


def _wfb_extract_params(text):
    """Print current values of all tunable params as section.key=value lines."""
    vals = {}
    cur = None
    for line in text.splitlines():
        m = re.match(r"\s*\[(\w+)\]", line)
        if m:
            cur = m.group(1)
            continue
        m = re.match(r"\s*(\w+)\s*=\s*([^#]+)", line)
        if m and cur:
            name = f"{cur}.{m.group(1)}"
            if name in WFB_ALL_PARAMS:
                vals[name] = m.group(2).strip()
    return vals


def _wfb_secondary_ok(cfg):
    sec_ip = cfg.get("secondary_ip")
    sec_port = cfg.get("secondary_port", "22")
    return bool(sec_ip) and is_reachable(sec_ip, sec_port, timeout=4)


def _wfb_confirm_loop(routes, user, pw, deadline, marker=WFB_CFG_CONFIRM):
    """Never start a late confirmation. Reserve time for subsequent phases."""
    while time.monotonic() < deadline:
        time.sleep(min(3, max(0, deadline - time.monotonic())))
        for host, port in routes:
            left = deadline - time.monotonic()
            if left <= 0:
                return False
            if not is_reachable(host, port, timeout=min(3, left)):
                continue
            if time.monotonic() >= deadline:
                return False
            ok, _, _, _ = ssh_exec(host, port, user, pw, f"sudo touch {marker}", until=deadline)
            if ok and time.monotonic() < deadline:
                return True
    return False


def _wfb_set_both(args, cfg):
    """Apply both before confirming. A lost acknowledgement can leave either end uncertain."""
    timeout      = int(args.timeout or 60)   # relay watchdog + confirm window
    comp_timeout = timeout * 2 + 60          # companion must outlive the relay phase

    try:
        edits = _wfb_parse_params(args.params)
    except ValueError as e:
        print(f"ERROR: {e}", file=sys.stderr)
        return 1
    if ("common", "wifi_txpower") in edits:
        print("ERROR: common.wifi_txpower is per-side (drone thermal vs ground amp) — "
              "use 'set --target', not set-both", file=sys.stderr)
        return 1
    danger = [f"{s}.{k}" for (s, k) in edits if f"{s}.{k}" in WFB_TIER2]
    if danger:
        if not args.danger_ack:
            print(f"ERROR: {', '.join(danger)} affects BOTH ends — "
                  f"requires --danger-ack", file=sys.stderr)
            return 1
        if not _wfb_secondary_ok(cfg):
            print("ERROR: secondary connection to companion not reachable — "
                  "refusing dangerous change (channel/bandwidth) without a "
                  "recovery path", file=sys.stderr)
            return 1

    conns = {"companion": _wfb_target_conn("companion", cfg),
             "relay":     _wfb_target_conn("relay", cfg)}

    # Read + edit BOTH cfgs up front so a missing key or unreachable side
    # aborts before anything is touched.
    new_texts, orig_texts = {}, {}
    for name in ("companion", "relay"):
        host, port, user, pw = conns[name]
        ok, out, err, st = ssh_exec(host, port, user, pw, f"cat {WFB_CFG_PATH}")
        if not ok:
            print(f"ERROR: cannot read {name} cfg: {err.strip()}", file=sys.stderr)
            return 1
        try:
            new_texts[name] = _wfb_cfg_edit(out, edits)
        except ValueError as e:
            print(f"ERROR ({name}): {e}", file=sys.stderr)
            return 1
        orig_texts[name] = out

    deadlines = {}

    def push_apply(name, text, tmo):
        host, port, user, pw = conns[name]
        if not sftp_put_text(host, port, user, pw, text, "/tmp/wfb-new.cfg"):
            return False
        # Conservative start before the remote watchdog is armed, not after SSH returns.
        deadlines[name] = time.monotonic() + tmo
        ok, out, err, st = ssh_exec(host, port, user, pw,
                                    f"sudo {WFB_CFG_APPLY} /tmp/wfb-new.cfg {tmo}")
        print(out.strip(), flush=True)
        if not ok:
            print(err.strip(), file=sys.stderr, flush=True)
        return ok

    # Companion confirm routes: primary, plus secondary if configured (during a
    # channel change the primary only returns after the relay side flips too).
    chost, cport, cuser, cpw = conns["companion"]
    comp_routes = [(chost, cport)]
    sec_ip = cfg.get("secondary_ip")
    if sec_ip:
        comp_routes.append((sec_ip, cfg.get("secondary_port", "22")))

    print(f"[1/4] applying to companion (watchdog {comp_timeout}s, unconfirmed)…",
          flush=True)
    if not push_apply("companion", new_texts["companion"], comp_timeout):
        print("ABORTED: companion apply failed — relay untouched, companion "
              "watchdog restores its previous config", flush=True)
        return 1

    print(f"[2/4] applying to relay (watchdog {timeout}s)…", flush=True)
    if time.monotonic() + timeout >= deadlines["companion"] or not push_apply("relay", new_texts["relay"], timeout):
        print("OUTCOME UNKNOWN: relay apply incomplete. Verify rollback on both ends.", flush=True)
        return 1

    print("[3/4] waiting for companion, then confirming…", flush=True)
    cutoff = min(deadlines.values())
    if not _wfb_confirm_loop(comp_routes, cuser, cpw, cutoff - 20):
        print("OUTCOME UNKNOWN: companion confirmation missing. Check both ends after rollback.", flush=True)
        return 1

    print("[4/4] confirming relay…", flush=True)
    rhost, rport, ruser, rpw = conns["relay"]
    ok, _o, _e, _s = ssh_exec(rhost, rport, ruser, rpw,
                              f"sudo touch {WFB_CFG_CONFIRM}", until=cutoff - 3)
    if ok:
        print("APPLIED_BOTH (companion + relay confirmed — new config kept)",
              flush=True)
        return 0

    # Companion kept the new cfg but the relay will roll back — revert the
    # companion so the ends match again.
    print("relay confirm failed (relay rolls back) — reverting companion to the "
          "previous config…", file=sys.stderr, flush=True)
    if push_apply("companion", orig_texts["companion"], timeout) and \
       _wfb_confirm_loop(comp_routes, cuser, cpw,
                         deadlines["companion"] - 8):
        print("OUTCOME UNKNOWN: companion revert acknowledged. Verify relay rollback", flush=True)
        return 1
    print("MISMATCH_DANGER: relay rolled back but companion may still run the new "
          "config — verify both wifibroadcast.cfg manually!",
          file=sys.stderr, flush=True)
    return 1


def _wfb_radio_action(args, cfg, target):
    """radio-get / radio-set: live TX radiotap tuning, no cfg edit, no restart."""
    host, port, user, pw = _wfb_target_conn(target, cfg)

    streams = WFB_STREAMS if args.stream in (None, "all") else (args.stream,)
    current = _wfb_radio_get(host, port, user, pw, streams)

    if not current:
        print("ERROR: no wfb_tx control ports found. Either the WFB unit is not "
              "running, or the journal has rotated past the startup lines. Pin "
              "control_port per stream in wifibroadcast.cfg to make this "
              "deterministic (see [base] control_port in master.cfg).",
              file=sys.stderr)
        return 1

    if args.action == "radio-get":
        for name in streams:
            if name not in current:
                print(f"{name}: UNRESOLVED", flush=True)
                continue
            vals, cport = current[name]
            fields = " ".join(f"{k}={vals[k]}" for k in
                              ("stbc", "ldpc", "mcs_index", "short_gi",
                               "bandwidth", "vht_mode", "vht_nss") if k in vals)
            print(f"{name}: control_port={cport} {fields}", flush=True)
        return 0

    # ---- radio-set ----
    edits = {}
    for key in WFB_RADIO_RANGES:
        val = getattr(args, key, None)
        if val is None:
            continue
        lo, hi = WFB_RADIO_RANGES[key]
        if not lo <= int(val) <= hi:
            print(f"ERROR: {key}: {val} out of range [{lo}..{hi}]", file=sys.stderr)
            return 1
        edits[key] = int(val)
    if not edits:
        print("ERROR: nothing to set (use --stbc/--ldpc/--mcs-index/--short-gi/--bandwidth)",
              file=sys.stderr)
        return 1
    if "bandwidth" in edits and edits["bandwidth"] not in (20, 40):
        print("ERROR: bandwidth must be 20 or 40", file=sys.stderr)
        return 1

    revert_after = int(args.revert_after if args.revert_after is not None else 30)

    # Bandwidth here only rewrites the radiotap header — it does NOT re-run
    # `iw set channel`, so the card keeps transmitting on its current width.
    # Use wfb-config set for a real bandwidth change.
    if "bandwidth" in edits:
        print("WARNING: --bandwidth changes the radiotap header only; the card's "
              "channel width is untouched. Use 'wfb-config set' for a real change.",
              file=sys.stderr)

    # Build per-stream apply + revert command lists from the CURRENT values, so
    # the revert restores exactly what was running rather than the cfg defaults.
    apply_cmds, revert_cmds, planned = [], [], []
    for name in streams:
        if name not in current:
            print(f"WARNING: {name}: control port unresolved, skipping", file=sys.stderr)
            continue
        vals, cport = current[name]
        new_vals = dict(vals)
        new_vals.update(edits)
        apply_cmds.append(f"{WFB_TX_CMD} {cport} set_radio {_wfb_radio_args(new_vals)}")
        revert_cmds.append(f"{WFB_TX_CMD} {cport} set_radio {_wfb_radio_args(vals)}")
        planned.append((name, cport, vals, new_vals))

    if not apply_cmds:
        print("ERROR: no streams to apply to", file=sys.stderr)
        return 1

    for name, cport, old, new in planned:
        changed = " ".join(f"{k}:{old.get(k)}->{new[k]}" for k in edits
                           if old.get(k) != new[k]) or "(no change)"
        print(f"{name}: control_port={cport} {changed}", flush=True)

    # Arm a detached revert watchdog BEFORE applying: if the change kills the
    # link we can never send the confirm, so the device restores itself.
    # Same contract as wfb-cfg-apply, but purely in-memory (nothing on disk
    # changes, so a unit restart is also a valid escape hatch).
    deadline = time.monotonic() + revert_after - 5
    if revert_after > 0:
        watchdog = (
            f"sudo rm -f {WFB_RADIO_CONFIRM}; "
            f"sudo nohup setsid bash -c 'sleep {revert_after}; "
            f"[ -e {WFB_RADIO_CONFIRM} ] || {{ " + "; ".join(revert_cmds) + "; }; "
            f"rm -f {WFB_RADIO_CONFIRM}' >/dev/null 2>&1 </dev/null &"
        )
        ok, out, err, st = ssh_exec(host, port, user, pw, watchdog)
        if not ok:
            print("ERROR: could not arm revert watchdog — refusing to change radio",
                  file=sys.stderr)
            return run_cmd(ok, out, err, st)
        print(f"REVERT_ARMED:{revert_after}s", flush=True)

    ok, out, err, st = ssh_exec(host, port, user, pw, "; ".join(apply_cmds))
    if not ok:
        print("APPLY_FAILED (watchdog will restore)", file=sys.stderr)
        return run_cmd(ok, out, err, st)

    if revert_after <= 0:
        print("APPLIED (no revert armed; restart the WFB unit to undo)", flush=True)
        return 0

    # Re-reach the device to prove the link survived, then keep the change.
    confirmed = _wfb_confirm_loop([(host, port)], user, pw, deadline, WFB_RADIO_CONFIRM)
    if confirmed:
        print("APPLIED_CONFIRMED (live only — restart the WFB unit to undo)", flush=True)
        return 0

    print("NOT_CONFIRMED — device is reverting to the previous radio settings",
          file=sys.stderr)
    return 1


def wfb_config_actions(args, cfg):
    action = args.action

    if action == "check-secondary":
        ok = _wfb_secondary_ok(cfg)
        print(f"SECONDARY:{'reachable' if ok else 'unreachable'}", flush=True)
        return 0 if ok else 1

    if action == "set-both":
        return _wfb_set_both(args, cfg)

    if action == "mode-switch":
        return _wfb_mode_switch(args, cfg)

    if action == "mode-profiles":
        host, port, user, pw = _wfb_target_conn("relay", cfg)
        cur = _wfb_relay_mode(host, port, user, pw)
        print(f"CURRENT_MODE:{cur or 'unknown'}", flush=True)
        for mode in ("standalone", "cluster"):
            saved = _wfb_profile_read(host, port, user, pw, mode)
            if saved:
                print(f"{mode}: " + " ".join(f"{k}={v}" for k, v in sorted(saved.items())),
                      flush=True)
            else:
                dflt = WFB_MODE_DEFAULTS[mode]
                shown = (" ".join(f"{k}={v}" for k, v in sorted(dflt.items()))
                         or "(keep current)")
                print(f"{mode}: (no profile yet — would use defaults: {shown})", flush=True)
        return 0

    target = args.target
    if target not in ("companion", "relay"):
        print("ERROR: --target companion|relay required", file=sys.stderr)
        return 1
    if action in ("radio-get", "radio-set"):
        return _wfb_radio_action(args, cfg, target)

    if action == "nic-info":
        host, port, user, pw = _wfb_target_conn(target, cfg)
        nics = _wfb_nic_info(host, port, user, pw)
        if not nics:
            print("ERROR: no wireless interfaces found", file=sys.stderr)
            return 1
        for iface, driver, family, mode in nics:
            print(f"{iface} driver={driver} chip={family} mode={mode}", flush=True)
        # Only monitor-mode cards carry WFB. LDPC is AU-only per master.cfg.
        wfb = [n for n in nics if n[3] == "monitor"] or nics
        fams = sorted({n[2] for n in wfb})
        print(f"WFB_CHIPS:{','.join(fams)}", flush=True)
        print(f"LDPC_CAPABLE:{'yes' if fams == ['AU'] else 'no'}", flush=True)
        return 0

    host, port, user, pw = _wfb_target_conn(target, cfg)

    if action == "get":
        ok, out, err, st = ssh_exec(host, port, user, pw, f"cat {WFB_CFG_PATH}")
        return run_cmd(ok, out, err, st)

    if action == "params":
        ok, out, err, st = ssh_exec(host, port, user, pw, f"cat {WFB_CFG_PATH}")
        if not ok:
            return run_cmd(ok, out, err, st)
        for name, val in sorted(_wfb_extract_params(out).items()):
            tier = "TIER2" if name in WFB_TIER2 else "TIER1"
            print(f"{name}={val} [{tier}]", flush=True)
        return 0

    if action == "confirm":
        ok, out, err, st = ssh_exec(host, port, user, pw,
                                    f"sudo touch {WFB_CFG_CONFIRM}")
        print("CONFIRMED" if ok else "CONFIRM_FAILED", flush=True)
        return 0 if ok else 1

    if action in ("set", "restore-default"):
        timeout = int(args.timeout or 60)

        if action == "set":
            try:
                edits = _wfb_parse_params(args.params)
            except ValueError as e:
                print(f"ERROR: {e}", file=sys.stderr)
                return 1
            danger = [f"{s}.{k}" for (s, k) in edits
                      if f"{s}.{k}" in WFB_TIER2]
            if danger:
                if not args.danger_ack:
                    print(f"ERROR: {', '.join(danger)} affects BOTH ends — "
                          f"requires --danger-ack", file=sys.stderr)
                    return 1
                if target == "companion" and not _wfb_secondary_ok(cfg):
                    print("ERROR: secondary connection to companion not reachable — "
                          "refusing dangerous change (channel/bandwidth) without a "
                          "recovery path", file=sys.stderr)
                    return 1
            ok, out, err, st = ssh_exec(host, port, user, pw, f"cat {WFB_CFG_PATH}")
            if not ok:
                return run_cmd(ok, out, err, st)
            try:
                new_text = _wfb_cfg_edit(out, edits)
            except ValueError as e:
                print(f"ERROR: {e}", file=sys.stderr)
                return 1
            if not sftp_put_text(host, port, user, pw, new_text, "/tmp/wfb-new.cfg"):
                return 1
            src = "/tmp/wfb-new.cfg"
        else:
            src = WFB_CFG_DEFAULT

        deadline = time.monotonic() + timeout - 8
        ok, out, err, st = ssh_exec(
            host, port, user, pw,
            f"sudo {WFB_CFG_APPLY} {src} {timeout}")
        if not ok:
            print(out.strip(), flush=True)
            print(err.strip(), file=sys.stderr, flush=True)
            return 1
        print(out.strip(), flush=True)

        # Poll until the device is reachable again, then send confirm so the
        # watchdog keeps the new cfg. If it never comes back, the device
        # rolls itself back at the timeout.
        if _wfb_confirm_loop([(host, port)], user, pw, deadline):
            print("APPLIED (confirmed — new config kept)", flush=True)
            return 0
        print("OUTCOME UNKNOWN: no confirmation. Verify rollback before retrying.", flush=True)
        return 1

    print(f"ERROR: unknown wfb-config action '{action}'", file=sys.stderr)
    return 1


# ---------------------------------------------------------------------------
# Camera device mapping
# ---------------------------------------------------------------------------
def companion_camera_device(swap, front=True):
    if swap:
        return "/dev/video2" if front else "/dev/video0"
    return "/dev/video0" if front else "/dev/video2"


# ---------------------------------------------------------------------------
# companion subcommand
# ---------------------------------------------------------------------------
def ssh_stream_lines(host, port, username, password, command):
    """Run a remote command and copy its stdout to ours line by line until it ends.
    Used for display streams (rover-map live). Returns the remote exit status,
    MAP_EXIT_SSH if the companion could not be reached or the link dropped."""
    ssh = _trusted_client()
    try:
        ssh.connect(host, int(port), username, password, timeout=10,
                    banner_timeout=10, auth_timeout=10, channel_timeout=10)
        transport = ssh.get_transport()
        transport.set_keepalive(2)
        channel = transport.open_session(timeout=10)
        channel.exec_command(command)
        channel.shutdown_write()
        buf = b""
        last_rx = time.monotonic()
        while True:
            if channel.recv_ready():
                data = channel.recv(65536)
                if data:
                    last_rx = time.monotonic()
                    buf += data
                    while b"\n" in buf:
                        line, buf = buf.split(b"\n", 1)
                        sys.stdout.write(line.decode(errors="ignore") + "\n")
                    sys.stdout.flush()
            if channel.recv_stderr_ready():
                sys.stderr.write(channel.recv_stderr(65536).decode(errors="ignore"))
                sys.stderr.flush()
            if channel.exit_status_ready() and not channel.recv_ready():
                break
            if not transport.is_active() or time.monotonic() - last_rx > 15:
                print("ERROR: live stream lost (no data for 15 s)", file=sys.stderr, flush=True)
                return MAP_EXIT_SSH
            time.sleep(0.02)
        if buf.strip():
            sys.stdout.write(buf.decode(errors="ignore") + "\n")
            sys.stdout.flush()
        return channel.recv_exit_status()
    except Exception as e:
        print(f"SSH error: {e}", file=sys.stderr, flush=True)
        return MAP_EXIT_SSH
    finally:
        try:
            ssh.close()
        except Exception:
            pass


def _map_cache_dir():
    base = os.environ.get("LOCALAPPDATA") or os.environ.get("APPDATA") or str(Path.home())
    return Path(base) / "PXLABS" / "G-Control4" / "maps"


def map_get_fetch(ip, port, username, password, name):
    """rover-map map-get <name> on the companion, then fetch the PNG + YAML to
    %LOCALAPPDATA%/PXLABS/G-Control4/maps/<sha256>/ and verify the PNG sha256.
    Prints one JSON line (the companion's keys + local_png / local_yaml)."""
    import hashlib
    until = time.monotonic() + MAP_DEADLINE_S["map-get"]
    cmd = " ".join(shlex.quote(a) for a in [MAP_CMD, "map-get", name])
    ok, out, err, st = ssh_exec(ip, port, username, password, cmd, until=until)
    if not out and err.startswith("SSH error"):
        print(err.strip() + "\nOUTCOME UNKNOWN: the companion did not answer.", file=sys.stderr, flush=True)
        return MAP_EXIT_SSH
    if not ok:
        return run_cmd(ok, out, err, st)
    try:
        meta = json.loads([l for l in out.splitlines() if l.strip().startswith("{")][-1])
    except Exception:
        print(out.strip(), flush=True)
        print("ERROR: unexpected map-get reply", file=sys.stderr, flush=True)
        return 1
    sha = str(meta.get("sha256") or "")
    png, yml = meta.get("png"), meta.get("yaml")
    if not (meta.get("ok") is True and re.fullmatch(r"[0-9a-fA-F]{64}", sha) and png and yml):
        print(json.dumps(meta), flush=True)
        print("ERROR: map-get reply is missing png/yaml/sha256", file=sys.stderr, flush=True)
        return 1
    dest = _map_cache_dir() / sha.lower()
    dest.mkdir(parents=True, exist_ok=True)
    local_png, local_yaml = dest / (name + ".png"), dest / (name + ".yaml")
    have = local_png.exists() and hashlib.sha256(local_png.read_bytes()).hexdigest() == sha.lower()
    # Download to a temp name and replace atomically: an interrupted transfer never
    # leaves a partial final file (Codex R2-7).
    def fetch(remote, final):
        tmp = final.with_name(final.name + ".part")
        tmp.unlink(missing_ok=True)
        if not sftp_get(ip, port, username, password, remote, str(tmp)):
            tmp.unlink(missing_ok=True)
            return None
        return tmp
    if not have:
        tmp = fetch(png, local_png)
        if tmp is None:
            return MAP_EXIT_SSH
        if hashlib.sha256(tmp.read_bytes()).hexdigest() != sha.lower():
            tmp.unlink(missing_ok=True)
            print("ERROR: map PNG checksum mismatch after transfer", file=sys.stderr, flush=True)
            return 1
        os.replace(tmp, local_png)
    # The YAML (origin, resolution) is small and has no checksum: always refresh it.
    tmp = fetch(yml, local_yaml)
    if tmp is None:
        return MAP_EXIT_SSH
    os.replace(tmp, local_yaml)
    meta["local_png"] = str(local_png)
    meta["local_yaml"] = str(local_yaml)
    meta["fetched"] = not have
    print(json.dumps(meta), flush=True)
    return 0


def _nav_num(v):
    return isinstance(v, (int, float)) and not isinstance(v, bool) and v == v and abs(v) < 1e6


def _nav_xy(d):
    """x, y numbers; yaw absent, null or a number."""
    return (isinstance(d, dict) and _nav_num(d.get("x")) and _nav_num(d.get("y")) and
            (d.get("yaw") is None or _nav_num(d.get("yaw"))))


def nav_validate(action, doc):
    """Shape check before anything is sent (the rover validates fully). -> error text or ''."""
    if not isinstance(doc, dict):
        return "JSON must be one object"
    if action in ("nav-plan-preview", "nav-goto-load"):
        has_goal, has_place = "goal" in doc, "place" in doc
        if has_goal == has_place:
            return 'give exactly one of {"goal":{x,y,yaw}} or {"place":id}'
        if has_goal and not _nav_xy(doc["goal"]):
            return "goal needs numeric x, y (yaw number or null)"
        if has_place and not (isinstance(doc["place"], str) and 0 < len(doc["place"]) <= 80):
            return "place must be a place id"
        if "start" in doc and (action != "nav-plan-preview" or not _nav_xy(doc["start"])):
            return "start (plan-preview only) needs numeric x, y"
        return ""
    if action == "nav-mission-load":
        if ("mission" in doc) == ("steps" in doc):
            return 'give exactly one of {"mission":id} or {"steps":[...]}'
        if "mission" in doc:
            return "" if isinstance(doc["mission"], str) and 0 < len(doc["mission"]) <= 80 else "mission must be an id"
        steps = doc["steps"]
        if not isinstance(steps, list) or not 1 <= len(steps) <= 100:
            return "steps must be a list of 1-100 steps"
        for st in steps:
            if not isinstance(st, dict) or not (_nav_num(st.get("wait_s", 0)) and 0 <= st.get("wait_s", 0) <= 600):
                return "each step needs wait_s 0-600"
            if ("place" in st) == ("x" in st or "y" in st):
                return "each step needs a place id or x, y"
            if "place" in st and not (isinstance(st["place"], str) and st["place"]):
                return "place must be a place id"
            if "place" not in st and not _nav_xy(st):
                return "step x, y must be numbers"
        return ""
    return "unexpected input"


NAV_BEAT_MAX_AGE_S = 3.5     # G-Control refuses an answer older than 4 s; an old beat must never renew the keep-alive


def ssh_stream_heartbeat(host, port, username, password, command):
    """Like ssh_stream_lines, but keeps the remote stdin open. Each beat id G-Control writes to OUR
    stdin is forwarded once (only the newest if several are waiting); nothing is ever sent on our own.
    Our stdin closed -> close the session.
    A beat that waited too long is dropped."""
    ssh = _trusted_client()
    lock = threading.Lock()
    state = {"pending": None, "eof": False}

    def pump():
        try:
            for line in sys.stdin:
                beat = line.strip()
                if NAV_BEAT_RE.fullmatch(beat):
                    with lock:
                        state["pending"] = (beat, time.monotonic())
        finally:
            state["eof"] = True

    threading.Thread(target=pump, daemon=True).start()
    try:
        ssh.connect(host, int(port), username, password, timeout=10,
                    banner_timeout=10, auth_timeout=10, channel_timeout=10)
        transport = ssh.get_transport()
        transport.set_keepalive(2)
        channel = transport.open_session(timeout=10)
        channel.exec_command(command)
        buf = b""
        last_rx = time.monotonic()
        while True:
            if state["eof"]:
                return 0                                   # G-Control closed us: end the session
            with lock:
                beat, state["pending"] = state["pending"], None
            if beat is not None:
                beat = beat[0] if time.monotonic() - beat[1] <= NAV_BEAT_MAX_AGE_S else None
            if beat is not None:
                channel.sendall(beat.encode() + b"\n")
            if channel.recv_ready():
                data = channel.recv(65536)
                if data:
                    last_rx = time.monotonic()
                    buf += data
                    while b"\n" in buf:
                        line, buf = buf.split(b"\n", 1)
                        sys.stdout.write(line.decode(errors="ignore") + "\n")
                    sys.stdout.flush()
            if channel.recv_stderr_ready():
                sys.stderr.write(channel.recv_stderr(65536).decode(errors="ignore"))
                sys.stderr.flush()
            if channel.exit_status_ready() and not channel.recv_ready():
                return channel.recv_exit_status()
            if not transport.is_active() or time.monotonic() - last_rx > 15:
                print("ERROR: nav status stream lost (no data for 15 s)", file=sys.stderr, flush=True)
                return MAP_EXIT_SSH
            time.sleep(0.02)
    except Exception as e:
        print(f"SSH error: {e}", file=sys.stderr, flush=True)
        return MAP_EXIT_SSH
    finally:
        try:
            ssh.close()
        except Exception:
            pass


def companion_actions(args, cfg):
    ip, port = pick_companion_host(cfg)
    username = cfg.get("username", "roz")
    action   = args.action

    # SSH terminal and wifi-temp don't require stored password (use SSH key / attempt)
    if action == "ssh-terminal":
        print(f"Opening SSH terminal: ssh -p {port} {username}@{ip}", flush=True)
        terminal = ["ssh", "-o", "StrictHostKeyChecking=yes", "-p", str(int(port)), "-l", username, "--", ip]
        if sys.platform == "win32":
            subprocess.Popen(terminal, creationflags=subprocess.CREATE_NEW_CONSOLE)
        else:
            subprocess.Popen(["gnome-terminal", "--", *terminal])
        return 0

    password = get_password(username, "PXLABS_COMPANION_PASSWORD") or ""

    if action == "wifi-temp":
        if not password:
            print("N/A", flush=True)
            return 0
        # falls through to wifi-temp handler below

    if action not in ("wifi-temp",) and not password:
        print("ERROR: companion password not found (keyring or PXLABS_COMPANION_PASSWORD env)", file=sys.stderr)
        return 1

    swap = getattr(args, "swap", False)

    if action == "map-live":
        return ssh_stream_lines(ip, port, username, password,
                                " ".join(shlex.quote(a) for a in [MAP_CMD, "live"]))

    if action == "map-get":
        if not MAP_LABEL_RE.fullmatch(args.name or ""):
            print("ERROR: map name must be 1-40 chars: letters, digits, _ or -", file=sys.stderr)
            return 2
        return map_get_fetch(ip, port, username, password, args.name)

    if action == "nav-watch":
        return ssh_stream_heartbeat(ip, port, username, password, NAV_WATCH_CMD)

    if action in NAV_MAP_ACTIONS or action in NAV_ACTIONS or action in MAP_MISSIONS_ACTIONS:
        argv = [MAP_CMD, {**NAV_MAP_ACTIONS, **NAV_ACTIONS, **MAP_MISSIONS_ACTIONS}[action]]
        data = None
        if action in NAV_MAP_ACTIONS or action in MAP_MISSIONS_ACTIONS:
            name = args.name or ""
            if not MAP_LABEL_RE.fullmatch(name):
                print("ERROR: map name must be 1-40 chars: letters, digits, _ or -", file=sys.stderr)
                return 2
            argv.append(name)
        if action == "nav-start":
            # Optional guard for the rover (requested 2026-12-24): {"plan_id": str, "stop_seq": int} from
            # the status G-Control showed. The rover refuses the start if a stop came after it or the plan
            # changed. Always one JSON object on stdin ("{}" = no guard).
            raw = sys.stdin.buffer.read(4097)
            try:
                guard = json.loads(raw.decode("utf-8") or "{}")
            except Exception:
                guard = None
            # Both required (Codex R14B-1): no unguarded start from G-Control's CLI.
            if (not isinstance(guard, dict) or len(raw) > 4096 or set(guard) != {"plan_id", "stop_seq", "epoch", "sha256"} or
                    not isinstance(guard["epoch"], int) or isinstance(guard["epoch"], bool) or guard["epoch"] < 0 or
                    not (isinstance(guard["sha256"], str) and re.fullmatch(r"[0-9a-f]{64}", guard["sha256"])) or
                    ("plan_id" in guard and not (isinstance(guard["plan_id"], str) and 0 < len(guard["plan_id"]) <= 80)) or
                    ("stop_seq" in guard and not (isinstance(guard["stop_seq"], int) and not isinstance(guard["stop_seq"], bool)))):
                print("ERROR: nav-start input must be {\"plan_id\": str, \"stop_seq\": int, \"epoch\": int, \"sha256\": hex} (all required)", file=sys.stderr)
                return 2
            data = json.dumps(guard, separators=(",", ":")).encode("utf-8")
        if action == "nav-floor":
            # The operator's word that the rover stands on its wheels, for exactly one loaded plan. Moves nothing.
            raw = sys.stdin.buffer.read(1025)
            try:
                doc = json.loads(raw.decode("utf-8"))
            except Exception:
                doc = None
            if (not isinstance(doc, dict) or len(raw) > 1024 or set(doc) != {"plan_id", "on_floor"} or doc["on_floor"] is not True or
                    not isinstance(doc["plan_id"], str) or not 0 < len(doc["plan_id"]) <= 80):
                print("ERROR: nav-floor input must be {\"plan_id\": str, \"on_floor\": true}", file=sys.stderr)
                return 2
            data = json.dumps(doc, separators=(",", ":")).encode("utf-8")
        if action in NAV_MAP_ACTIONS or action == "map-missions-put":
            limit = MAP_PLACES_MAX_BYTES if action == "map-missions-put" else NAV_MAX_BYTES
            data = sys.stdin.buffer.read(limit + 1)
            if len(data) > limit:
                print("ERROR: JSON input too large", file=sys.stderr)
                return 2
            try:
                doc = json.loads(data.decode("utf-8"))
            except Exception:
                print("ERROR: input must be one JSON object on stdin", file=sys.stderr)
                return 2
            if action == "map-missions-put":
                if not isinstance(doc, dict) or doc.get("map") != args.name or not isinstance(doc.get("missions"), list):
                    print("ERROR: missions JSON must be {\"map\": <name>, \"missions\": [...]} for this map", file=sys.stderr)
                    return 2
            else:
                bad = nav_validate(action, doc)
                if bad:
                    print("ERROR: " + bad, file=sys.stderr)
                    return 2
            data = json.dumps(doc, separators=(",", ":")).encode("utf-8")
        until = time.monotonic() + MAP_DEADLINE_S[action]
        ok, out, err, st = ssh_exec(ip, port, username, password,
                                    " ".join(shlex.quote(a) for a in argv), until=until, input_bytes=data)
        if not out and err.startswith("SSH error"):
            print(err.strip() + "\nOUTCOME UNKNOWN: the companion did not answer.", file=sys.stderr, flush=True)
            return MAP_EXIT_SSH
        return run_cmd(ok, out, err, st)

    if action in MAP_PLACES_ACTIONS:
        name = args.name or ""
        if not MAP_LABEL_RE.fullmatch(name):
            print("ERROR: map name must be 1-40 chars: letters, digits, _ or -", file=sys.stderr)
            return 2
        data = None
        if action in ("map-places-put", "map-zones-put"):
            data = sys.stdin.buffer.read(MAP_PLACES_MAX_BYTES + 1)
            if len(data) > MAP_PLACES_MAX_BYTES:
                print("ERROR: JSON over 256 KB", file=sys.stderr)
                return 2
            try:
                doc = json.loads(data.decode("utf-8"))
            except Exception:
                print("ERROR: input must be one JSON object on stdin", file=sys.stderr)
                return 2
            if action == "map-zones-put":
                if (not isinstance(doc, dict) or set(doc) - {"cleared"} != {"sha256", "zones", "no_glass"} or
                        not isinstance(doc.get("cleared", []), list) or
                        not isinstance(doc["zones"], list) or not isinstance(doc["no_glass"], bool) or
                        not re.fullmatch(r"[0-9a-f]{64}", str(doc["sha256"])) or not (doc["zones"] or doc["no_glass"])):
                    print("ERROR: zones JSON must be {\"sha256\", \"zones\": [...], \"no_glass\", optional \"cleared\": [...]}; no zones needs no_glass", file=sys.stderr)
                    return 2
            elif not isinstance(doc, dict) or doc.get("map") != name or not isinstance(doc.get("places"), list):
                print("ERROR: places JSON must be {\"map\": <name>, \"places\": [...]} for this map", file=sys.stderr)
                return 2
            data = json.dumps(doc, separators=(",", ":")).encode("utf-8")
        until = time.monotonic() + MAP_DEADLINE_S[action]
        ok, out, err, st = ssh_exec(ip, port, username, password,
                                    " ".join(shlex.quote(a) for a in [MAP_CMD, MAP_PLACES_ACTIONS[action], name]),
                                    until=until, input_bytes=data)
        if not out and err.startswith("SSH error"):
            print(err.strip() + "\nOUTCOME UNKNOWN: the companion did not answer.", file=sys.stderr, flush=True)
            return MAP_EXIT_SSH
        return run_cmd(ok, out, err, st)

    if action in MAP_BUILD_ACTIONS or action in MAP_LOC_ACTIONS or action in MAP_CREATE_ACTIONS:
        argv = [MAP_CMD, {**MAP_BUILD_ACTIONS, **MAP_LOC_ACTIONS, **MAP_CREATE_ACTIONS}[action]]
        data = None
        if action == "map-accept":
            try:
                doc = json.loads(sys.stdin.buffer.read(1025).decode("utf-8"))
            except Exception:
                doc = None
            if not (isinstance(doc, dict) and set(doc) in ({"sha256"}, {"sha256", "zones_id"}) and isinstance(doc["sha256"], str) and
                    re.fullmatch(r"[0-9a-f]{64}", doc["sha256"]) and
                    isinstance(doc.get("zones_id", "x"), str) and re.fullmatch(r"[A-Za-z0-9_.:-]{1,80}", doc.get("zones_id", "x"))):
                print("ERROR: map-accept input must be {\"sha256\": hex, \"zones_id\": id (optional)}", file=sys.stderr)
                return 2
            data = json.dumps(doc, separators=(",", ":")).encode("utf-8")
        if action in ("map-loc-start", "map-loc-here", "map-accept") or (action == "map-create-status" and args.name):
            if not MAP_LABEL_RE.fullmatch(args.name or ""):
                print("ERROR: map name must be 1-40 chars: letters, digits, _ or -", file=sys.stderr)
                return 2
            argv.append(args.name)
        if action == "map-loc-here":
            for value, limit in ((args.x, 10000.0), (args.y, 10000.0), (args.yaw, 6.3)):
                if not re.fullmatch(r"-?[0-9]{1,5}(\.[0-9]{1,6})?", str(value)) or abs(float(value)) > limit:
                    print("ERROR: map-loc-here needs --x --y (metres) and --yaw (radians)", file=sys.stderr)
                    return 2
                argv.append(str(value))
        if action == "map-pass-rule" and args.percent:
            if not re.fullmatch(r"[1-9][0-9]{0,2}", args.percent) or not 50 <= int(args.percent) <= 100:
                print("ERROR: --percent must be a whole number from 50 to 100", file=sys.stderr)
                return 2
            argv.append(args.percent)
        if action in ("map-build-start", "map-create", "map-test"):
            if not MAP_BAG_RE.fullmatch(args.bag or ""):
                print("ERROR: bag must be the recording folder name (letters, digits, _ or -, max 80)", file=sys.stderr)
                return 2
            if not MAP_LABEL_RE.fullmatch(args.map_name or ""):
                print("ERROR: map name must be 1-40 chars: letters, digits, _ or - (start with a letter or digit)", file=sys.stderr)
                return 2
            argv += [args.bag, args.map_name]
        until = time.monotonic() + MAP_DEADLINE_S[action]
        ok, out, err, st = ssh_exec(ip, port, username, password,
                                    " ".join(shlex.quote(a) for a in argv), until=until,
                                    **({"input_bytes": data} if data is not None else {}))
        if not out and err.startswith("SSH error"):
            print(err.strip() + "\nOUTCOME UNKNOWN: the companion did not answer.", file=sys.stderr, flush=True)
            return MAP_EXIT_SSH
        return run_cmd(ok, out, err, st)

    if action in MAP_ACTIONS:
        argv = [MAP_CMD, MAP_ACTIONS[action]]
        if action == "map-record-start":
            if not MAP_LABEL_RE.fullmatch(args.label or ""):
                print("ERROR: map label must be 1-40 chars: letters, digits, _ or - (start with a letter or digit)", file=sys.stderr)
                return 2
            argv.append(args.label)
            if args.purpose:
                argv += ["--purpose", args.purpose]
            if (args.purpose == "test") != bool(args.name) or (args.name and not MAP_LABEL_RE.fullmatch(args.name)):
                print("ERROR: --purpose=test needs --name=<map>; no other purpose takes a map", file=sys.stderr)
                return 2
            if args.name:
                argv += ["--map", args.name]
        if action == "map-record-status" and getattr(args, "fast", False):
            argv.append("--fast")   # companion R1: no rate measurement (~0.5 s)
        if action == "map-list" and getattr(args, "all", False):
            argv.append("--all")    # every .db, not only G-Control's maps
        until = time.monotonic() + MAP_DEADLINE_S[action]
        ok, out, err, st = ssh_exec(ip, port, username, password,
                                    " ".join(shlex.quote(a) for a in argv), until=until)
        if not out and err.startswith("SSH error"):
            print(err.strip() + "\nOUTCOME UNKNOWN: the companion did not answer.", file=sys.stderr, flush=True)
            return MAP_EXIT_SSH
        if st == 127 or "No such file" in err or "command not found" in err:
            err = (err.strip() + "\nERROR: companion mapping command '" + MAP_CMD +
                   "' not found on the companion.").strip()
        return run_cmd(ok, out, err, st)

    if action == "front-switch":
        device = companion_camera_device(swap, front=True)
        return run_cmd(*ssh_exec(ip, port, username, password, f"sudo vision_config_manager {device}"))

    if action == "bottom-switch":
        device = companion_camera_device(swap, front=False)
        return run_cmd(*ssh_exec(ip, port, username, password, f"sudo vision_config_manager {device}"))

    if action == "split-front-bottom":
        d1, d2 = ("/dev/video2", "/dev/video0") if swap else ("/dev/video0", "/dev/video2")
        return run_cmd(*ssh_exec(ip, port, username, password, f"sudo vision_config_manager {d1} {d2}"))

    if action == "split-bottom-front":
        d1, d2 = ("/dev/video0", "/dev/video2") if swap else ("/dev/video2", "/dev/video0")
        return run_cmd(*ssh_exec(ip, port, username, password, f"sudo vision_config_manager {d1} {d2}"))

    if action == "wifi-temp":
        clamp_min, clamp_max = -40.0, 130.0
        try:
            ssh = _trusted_client()
            ssh.connect(ip, int(port), username, password, timeout=10)

            def _read(cmd):
                _, stdout, _ = ssh.exec_command(cmd)
                stdout.channel.settimeout(10)
                return stdout.read().decode(errors="ignore").strip()

            # Detect WFB interface: 1) wifibroadcast config, 2) procfs
            iface = _read(r"""sh -lc '
if [ -r /etc/default/wifibroadcast ]; then
  v=$(grep -E "^[[:space:]]*WFB_NICS=" /etc/default/wifibroadcast | tail -n1 | cut -d= -f2-)
  v=${v#\"}; v=${v%\"}; v=${v#\'}; v=${v%\'}; set -- $v; echo "${1:-}"
fi'""")
            if not iface:
                iface = _read(r"sh -lc 'ls -1 /proc/net/rtl88x2eu 2>/dev/null | grep -E ^wl | head -n1 || true'")

            # A) procfs thermal_state
            if iface:
                out = _read(f"sh -lc 'timeout 2s cat /proc/net/rtl88x2eu/{iface}/thermal_state 2>/dev/null || true'")
                temps = [float(m.group(1)) for m in re.finditer(r"temperature:\s*(-?\d+(?:\.\d+)?)", out)
                         if clamp_min <= float(m.group(1)) <= clamp_max]
                if temps:
                    print(f"{max(temps):.1f}", flush=True)
                    ssh.close()
                    return 0

            # B) wfb-cli drone
            out = _read(r"""sh -lc '
TO=2
out=$((timeout ${TO}s /usr/local/sbin/wfb-cli drone || timeout ${TO}s /usr/local/bin/wfb-cli drone || timeout ${TO}s wfb-cli drone) 2>/dev/null)
echo "$out" | grep -iE "temp|temperature" | head -n 20 || true'""")
            m = re.search(r"(-?\d+(?:\.\d+)?)\s*°?\s*[Cc]\b", out)
            if m:
                val = float(m.group(1))
                if clamp_min <= val <= clamp_max:
                    print(f"{val:.1f}", flush=True)
                    ssh.close()
                    return 0

            # C) sysfs hwmon
            out = _read(r"""sh -lc '
for p in /sys/class/ieee80211/*/device/hwmon/*/temp1_input /sys/class/hwmon/hwmon*/temp1_input; do
  [ -r "$p" ] || continue
  v=$(timeout 2s cat "$p" 2>/dev/null) || continue
  echo "$v"; break
done'""")
            if out:
                try:
                    v = float(out)
                    if v > 200:
                        v /= 1000.0
                    if clamp_min <= v <= clamp_max:
                        print(f"{v:.1f}", flush=True)
                        ssh.close()
                        return 0
                except Exception:
                    pass

            print("N/A", flush=True)
            ssh.close()
            return 0
        except Exception as e:
            print(f"N/A", flush=True)
            print(f"wifi-temp error: {e}", file=sys.stderr, flush=True)
            return 0

    if action == "camera-list":
        # Machine-readable inventory: stable ids, aliases, formats, role_lock,
        # active primary/secondary. Stdout carries only the JSON object.
        flag = " --all" if getattr(args, "all", False) else ""
        return run_cmd(*ssh_exec(ip, port, username, password,
                                  f"sudo vision_config_manager list --json{flag}"))

    if action == "camera-set-alias":
        cam_id = getattr(args, "id", "") or ""
        name   = (getattr(args, "name", "") or "").strip()
        if not cam_id or not name:
            print("ERROR: camera-set-alias requires --id and --name", file=sys.stderr)
            return 1
        return run_cmd(*ssh_exec(ip, port, username, password,
                                  f"sudo vision_config_manager set-alias "
                                  f"{shlex.quote(cam_id)} {shlex.quote(name)} 2>&1"))

    if action == "camera-apply":
        primary   = getattr(args, "primary", "") or ""
        secondary = getattr(args, "secondary", "") or ""
        if primary:
            # v2 path: id/alias/dev resolved companion-side, guarded against
            # non-streamable (depth/IR) devices. Guard message lands on stdout.
            cmd = f"sudo vision_config_manager apply {shlex.quote(primary)}"
            if secondary:
                cmd += f" {shlex.quote(secondary)}"
            return run_cmd(*ssh_exec(ip, port, username, password, cmd + " 2>&1"))
        # Legacy path (--device): positional mode, same resolve+guard since v2.
        # No fallback device — /dev/videoN is not a stable identity on the
        # companion (Orbbec/rover-camera claim/release it depending on service
        # state), so silently defaulting can hit the wrong node entirely.
        device = getattr(args, "device", None)
        if not device:
            print("ERROR: camera-apply requires --primary (preferred) or --device "
                  "(no default device)", file=sys.stderr)
            return 1
        return run_cmd(*ssh_exec(ip, port, username, password,
                                  f"sudo vision_config_manager {shlex.quote(device)}"))

    if action == "camera-query":
        device = getattr(args, "device", None)
        if not device:
            print("ERROR: camera-query requires --device (stable id/alias or "
                  "/dev/videoN — no default)", file=sys.stderr)
            return 1
        return run_cmd(*ssh_exec(ip, port, username, password,
                                  f"sudo vision_config_manager list-details {shlex.quote(device)} 2>&1"))

    if action == "camera-params":
        device = getattr(args, "device", None)
        if not device:
            print("ERROR: camera-params requires --device (stable id/alias or "
                  "/dev/videoN — no default)", file=sys.stderr)
            return 1
        resolution = getattr(args, "resolution", "1920x1080")
        fps        = getattr(args, "fps",        "60")
        fmt        = getattr(args, "format",     "MJPG")
        cmd = (f"sudo vision_config_manager set-cam-params {shlex.quote(device)} "
               f"{shlex.quote(resolution)} {shlex.quote(fps)} --format {shlex.quote(fmt)} 2>&1")
        return run_cmd(*ssh_exec(ip, port, username, password, cmd))

    if action in ("capture-front", "capture-bottom"):
        front = action == "capture-front"
        device = companion_camera_device(swap, front=front)
        timestamp = datetime.now().strftime("%Y%m%d_%H%M%S")
        remote_path = f"/home/{username}/Model_image/Rozcam_{timestamp}.jpg"
        local_path = Path.home() / "Pictures" / f"Rozcam_{timestamp}.jpg"
        local_path.parent.mkdir(parents=True, exist_ok=True)
        ok, out, err, code = ssh_exec(ip, port, username, password, f"Rozcam -i {device}")
        if not ok:
            return run_cmd(ok, out, err, code)
        time.sleep(2)
        if sftp_get(ip, port, username, password, remote_path, str(local_path)):
            print(f"Saved: {local_path}")
            return 0
        return 1

    if action == "reboot":
        # systemd-run schedules via transient timer, detached from SSH session
        # so recv_exit_status() returns before the connection is killed
        return run_cmd(*ssh_exec(ip, port, username, password,
                                 "sudo systemd-run --on-active=0 systemctl reboot"))

    if action == "shutdown":
        return run_cmd(*ssh_exec(ip, port, username, password,
                                 "sudo systemd-run --on-active=0 systemctl poweroff"))

    print("ERROR: unknown companion action", file=sys.stderr)
    return 1


# ---------------------------------------------------------------------------
# relay subcommand
# ---------------------------------------------------------------------------
def relay_actions(args, cfg):
    ip       = cfg.get("relay_ip", "")
    port     = cfg.get("relay_ssh_port", "22")
    username = cfg.get("relay_username", "vind-admin")
    action   = args.action

    # SSH terminal needs no stored password — open an interactive window
    if action == "ssh-terminal":
        print(f"Opening SSH terminal: ssh -p {port} {username}@{ip}", flush=True)
        terminal = ["ssh", "-o", "StrictHostKeyChecking=yes", "-p", str(int(port)), "-l", username, "--", ip]
        if sys.platform == "win32":
            subprocess.Popen(terminal, creationflags=subprocess.CREATE_NEW_CONSOLE)
        else:
            subprocess.Popen(["gnome-terminal", "--", *terminal])
        return 0

    # The WSL station is this PC's own Linux: a "relay" power command would stop WSL itself.
    if action in ("reboot", "shutdown") and station_state(cfg)[0] == "wsl":
        print("ERROR: the WSL Station is active; it has no reboot / shutdown. Use Repair link.", file=sys.stderr)
        return 1

    password = get_password(username, "PXLABS_RELAY_PASSWORD")
    if not password:
        print("ERROR: relay password not found (keyring or PXLABS_RELAY_PASSWORD env)", file=sys.stderr)
        return 1

    if action == "reboot":
        return run_cmd(*ssh_exec(ip, port, username, password,
                                 "sudo systemd-run --on-active=0 systemctl reboot"))
    if action == "shutdown":
        return run_cmd(*ssh_exec(ip, port, username, password,
                                 "sudo systemd-run --on-active=0 systemctl poweroff"))

    if action == "wfb":
        wfb = args.wfb_action
        if wfb == "refresh":
            cmd = (
                "bash -lc '"
                f"sa=$(systemctl is-active wifibroadcast@gs.service 2>/dev/null || echo unknown); "
                f"ca=$(systemctl is-active wifibroadcast-cluster@gs.service 2>/dev/null || echo unknown); "
                f"n=$({WFB_RLYCTL} get-nics 2>/dev/null || true); "
                f'echo "SA:$sa"; echo "CA:$ca"; echo "NICS:$n"\''
            )
            return run_cmd(*ssh_exec(ip, port, username, password, cmd))
        if wfb == "switch":
            if args.mode not in ("standalone", "cluster"):
                print("ERROR: --mode standalone|cluster", file=sys.stderr)
                return 1
            cmd = (f"sudo {WFB_RLYCTL} use-standalone" if args.mode == "standalone"
                   else f"sudo {WFB_RLYCTL} use-cluster")
            return run_cmd(*ssh_exec(ip, port, username, password, cmd))
        if wfb == "status":
            return run_cmd(*ssh_exec(ip, port, username, password, f"{WFB_RLYCTL} status"))
        if wfb == "logs":
            cmd = (
                'sh -lc "echo \\"### wifibroadcast@gs.service\\"; '
                'journalctl -u wifibroadcast@gs.service -n 120 --no-pager 2>&1; echo; '
                'echo \\"### wifibroadcast-cluster@gs.service\\"; '
                'journalctl -u wifibroadcast-cluster@gs.service -n 120 --no-pager 2>&1"'
            )
            return run_cmd(*ssh_exec(ip, port, username, password, cmd))
        if wfb == "view-config":
            cmd = r'''bash -lc "
printf '%s\n' '### /etc/default/wifibroadcast';
(sudo -n cat /etc/default/wifibroadcast 2>/dev/null || cat /etc/default/wifibroadcast 2>/dev/null || echo '(missing or no permission)');
echo;
printf '%s\n' '### /etc/wifibroadcast.cfg';
(sudo -n cat /etc/wifibroadcast.cfg 2>/dev/null || cat /etc/wifibroadcast.cfg 2>/dev/null || echo '(missing or no permission)');
echo;
printf '%s\n' '### /etc/wifibroadcast.cfg ([cluster])';
if [ -f /etc/wifibroadcast.cfg ]; then
  sed -n '/^\[cluster\]/{:a;p;n;/^\[/{q};ba}' /etc/wifibroadcast.cfg 2>/dev/null || echo '(parse error)';
else
  echo '(missing)';
fi
"'''
            return run_cmd(*ssh_exec(ip, port, username, password, cmd))
        if wfb == "list-nics":
            return run_cmd(*ssh_exec(ip, port, username, password, f"{WFB_RLYCTL} list-nics"))
        if wfb == "set-nics":
            if not args.nics:
                print("ERROR: --nics required", file=sys.stderr)
                return 1
            return run_cmd(*ssh_exec(ip, port, username, password,
                                      f"sudo {WFB_RLYCTL} set-nics {args.nics}"))

    print("ERROR: unknown relay action", file=sys.stderr)
    return 1


# ---------------------------------------------------------------------------
# services subcommand
# ---------------------------------------------------------------------------
COMPANION_SERVICES = [
    "avahi-daemon.service",
    "cron.service",
    "dbus.service",
    "mavlink.router.service",
    "microxrce-agent.service",
    "polkit.service",
    "rc_control_node.service",
    "ros2_external_node_reg.service",
    "ros2_px4_translation_node.service",
    "rsyslog.service",
    "ssh.service",
    "systemd-journald.service",
    "systemd-logind.service",
    "systemd-resolved.service",
    "systemd-timesyncd.service",
    "systemd-udevd.service",
    "tfmini.service",
    "vision_streaming.service",
    "wifibroadcast@drone.service",
]

RELAY_SERVICES = [
    "avahi-daemon.service",
    "cron.service",
    "dbus.service",
    "isc-dhcp-server.service",
    "isc-dhcp-server6.service",
    "mavlink.router.service",
    "mediamtx.service",
    "polkit.service",
    "relay_files_sync.timer",
    "rsyslog.service",
    "ssh.service",
    "ssh-tunnel-to-companion.service",
    "systemd-journald.service",
    "systemd-logind.service",
    "systemd-resolved.service",
    "systemd-timesyncd.service",
    "systemd-udevd.service",
    "wfb-cluster.service",
    "wifibroadcast.service",
    "wifibroadcast@gs.service",
]


def services_actions(args, cfg):
    target = args.target
    default_services = RELAY_SERVICES if target == "relay" else COMPANION_SERVICES
    services = cfg.get("important_services") or default_services

    if target == "companion":
        ip, port = pick_companion_host(cfg)
        username = cfg.get("username", "roz")
        password = get_password(username, "PXLABS_COMPANION_PASSWORD")
    else:
        ip       = cfg.get("relay_ip", "")
        port     = cfg.get("relay_ssh_port", "22")
        username = cfg.get("relay_username", "vind-admin")
        password = get_password(username, "PXLABS_RELAY_PASSWORD")

    if not password:
        print("ERROR: password not found for target", file=sys.stderr)
        return 1

    if args.action == "refresh":
        svc_list = " ".join(f'"{s}"' for s in services)
        cmd = (
            f"bash -lc 'for s in {svc_list}; do "
            f'a=$(systemctl is-active "$s" 2>/dev/null); a=${{a:-unknown}}; '
            f'e=$(systemctl is-enabled "$s" 2>/dev/null); e=${{e:-unknown}}; '
            f'echo "$s|$a|$e"; done\''
        )
        return run_cmd(*ssh_exec(ip, port, username, password, cmd))

    if args.action in ("start", "stop", "restart", "enable", "disable"):
        if not args.service:
            print("ERROR: --service required", file=sys.stderr)
            return 1
        if args.action == "enable":
            cmd = f"sudo systemctl enable --now {args.service}"
        elif args.action == "disable":
            cmd = f"sudo systemctl disable --now {args.service}"
        else:
            cmd = f"sudo systemctl {args.action} {args.service}"
        return run_cmd(*ssh_exec(ip, port, username, password, cmd))

    print("ERROR: unknown services action", file=sys.stderr)
    return 1


# ---------------------------------------------------------------------------
# station subcommand - which ground station carries the vehicle link
#
# ssh_config.json keeps the flat keys (primary_ip, relay_ip, ...) that every other command
# reads. They are always the ACTIVE station. "stations" holds one profile per station and
# "station" the active name; "use" copies a profile into the flat keys.
# The WSL station is controlled with wsl.exe as root on this PC: no password, no network.
# ---------------------------------------------------------------------------
STATION_KEYS = ("primary_ip", "primary_port", "secondary_ip", "secondary_port", "username",
                "relay_ip", "relay_ssh_port", "relay_username")
STATION_DEFAULTS = {
    "relay": {"primary_ip": "10.5.6.101", "primary_port": "2222", "secondary_ip": None, "secondary_port": "22",
              "username": "roz", "relay_ip": "10.5.6.101", "relay_ssh_port": "22", "relay_username": "vind-admin"},
    "wsl":   {"primary_ip": "127.0.0.1", "primary_port": "2222", "secondary_ip": None, "secondary_port": "22",
              "username": "roz", "relay_ip": "127.0.0.1", "relay_ssh_port": "2200", "relay_username": "pxlabs"},
}
WSL_DISTRO_DEFAULT = "Ubuntu-24.04"
WSL_DISTRO_RE = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,63}")
WSL_SERVICES = ("wifibroadcast@gs.service", "wifibroadcast-cluster@gs.service", "mavlink.router.service",
                "pxlabs-companion-ssh-fwd.service", "pxlabs-wfb-driver.service", "pxlabs-wfb-watchdog.service",
                "pxlabs-alfa-attach-guard.service", "antenna-tracker.service")
WSL_PICK_UNIT = ("u=wifibroadcast@gs.service\n"
                 "systemctl is-enabled -q wifibroadcast-cluster@gs.service 2>/dev/null && u=wifibroadcast-cluster@gs.service\n")
WSL_CARD = ("card() { for d in /sys/bus/usb/devices/*; do "
            "[ \"$(cat $d/idVendor 2>/dev/null):$(cat $d/idProduct 2>/dev/null)\" = 0bda:8812 ] && return 0; done; return 1; }\n")
WSL_STATUS = (WSL_CARD + "for s in " + " ".join(WSL_SERVICES) + "; do\n"
              "a=$(systemctl is-active $s 2>/dev/null); e=$(systemctl is-enabled $s 2>/dev/null)\n"
              "echo \"SVC|$s|${a:-unknown}|${e:-missing}\"; done\n"
              "card && echo 'CARD|yes' || echo 'CARD|no'\n"
              "grep -q '^88XXau_wfb ' /proc/modules && echo 'DRIVER|yes' || echo 'DRIVER|no'\n")
# Start only what is stopped; --no-block: the unit waits up to 60 s for the card by itself.
WSL_LINK_START = (WSL_PICK_UNIT + "systemctl start --no-block mavlink.router.service pxlabs-companion-ssh-fwd.service "
                  "pxlabs-alfa-attach-guard.service $u && echo \"started $u\"\n")
WSL_LINK_STOP = ("systemctl stop wifibroadcast@gs.service wifibroadcast-cluster@gs.service && echo 'radio link stopped'\n")
# Repair never stops or restarts anything that runs: it cannot break a working link.
WSL_REPAIR = (WSL_CARD + WSL_PICK_UNIT + """systemctl start pxlabs-alfa-attach-guard.service
n=0; while ! card && [ $n -lt 45 ]; do sleep 1; n=$((n+1)); done
if ! card; then echo 'FAIL|The Alfa card is not in WSL. Is it plugged in?'
  journalctl -u pxlabs-alfa-attach-guard.service -n 2 -o cat --no-pager; exit 3; fi
echo 'OK|Alfa card is in WSL'
grep -q '^88XXau_wfb ' /proc/modules || systemctl restart pxlabs-wfb-driver.service
grep -q '^88XXau_wfb ' /proc/modules || { echo 'FAIL|Card driver is not loaded'; exit 3; }
echo 'OK|Card driver is loaded'
systemctl start --no-block mavlink.router.service pxlabs-companion-ssh-fwd.service pxlabs-wfb-watchdog.service $u
n=0; while ! systemctl is-active -q $u && [ $n -lt 40 ]; do sleep 1; n=$((n+1)); done
systemctl is-active -q $u || { echo "FAIL|Radio link does not start ($u)"; exit 3; }
echo "OK|Radio link runs ($u)"
for i in $(iw dev | awk '$1=="Interface"{i=$2} $1=="type"&&$2=="monitor"{print i}'); do
  iw dev $i set monitor otherbss && echo "OK|Receiver of $i reset"; done
exit 0
""")


def _loopback(host):
    return str(host or "").strip().lower() in ("127.0.0.1", "localhost", "::1")


def station_state(cfg):
    """(active name, {name: profile}). Files from before the stations: the flat keys decide."""
    active = cfg.get("station")
    if active not in STATION_DEFAULTS:
        active = "wsl" if _loopback(cfg.get("relay_ip")) else "relay"
    saved = cfg.get("stations") if isinstance(cfg.get("stations"), dict) else {}
    stations = {}
    for name, defaults in STATION_DEFAULTS.items():
        own = saved.get(name) if isinstance(saved.get(name), dict) else {}
        stations[name] = {**defaults, **{k: v for k, v in own.items() if k in STATION_KEYS}}
    stations[active].update({k: cfg[k] for k in STATION_KEYS if k in cfg})   # flat keys = active station
    return active, stations


def save_config(cfg):
    """Whole file or nothing: a crash must not leave half a file."""
    CONFIG_PATH.parent.mkdir(parents=True, exist_ok=True)
    tmp = CONFIG_PATH.with_name(CONFIG_PATH.name + ".tmp")
    with tmp.open("w", encoding="utf-8") as f:
        json.dump(cfg, f, indent=2)
        f.flush()
        os.fsync(f.fileno())
    os.replace(tmp, CONFIG_PATH)


def _wsl_exe(args, data=None, timeout=30):
    flags = {"creationflags": subprocess.CREATE_NO_WINDOW} if sys.platform == "win32" else {}
    return subprocess.run(["wsl.exe", *args], input=data if data is not None else b"",
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout, **flags)


def _wsl_distro(cfg):
    name = cfg.get("wsl_distro") or WSL_DISTRO_DEFAULT
    if not isinstance(name, str) or not WSL_DISTRO_RE.fullmatch(name):
        raise ValueError("bad wsl_distro in ssh_config.json")
    return name


def wsl_running(cfg):
    """True / False = the station's Linux is running / stopped; None = WSL or that Linux is not installed.
    Never starts it."""
    distro = _wsl_distro(cfg)
    try:
        def names(*args):
            out = _wsl_exe(["--list", "--quiet", *args], timeout=15).stdout
            text = out.decode("utf-16-le" if b"\0" in out else "utf-8", errors="ignore")
            return [line.strip("\ufeff\r ") for line in text.splitlines()]
        return True if distro in names("--running") else (False if distro in names() else None)
    except OSError:
        return None


def wsl_sh(cfg, script, timeout=30):
    """Run a fixed script as root in the station's Linux (starts it if needed). (exit code, text)"""
    p = _wsl_exe(["-d", _wsl_distro(cfg), "-u", "root", "--exec", "sh", "-s"], script.encode(), timeout)
    return p.returncode, p.stdout.decode("utf-8", errors="replace").replace("\0", "").strip()


def station_actions(args, cfg):
    active, stations = station_state(cfg)
    action = args.action
    try:
        if action == "get":
            print(json.dumps({"ok": True, "active": active, "stations": stations}))
            return 0

        if action == "use":
            if args.name not in STATION_DEFAULTS:
                print("ERROR: --name relay|wsl", file=sys.stderr)
                return 2
            running = wsl_running(cfg)
            if args.name == "wsl" and running is None:
                print(json.dumps({"ok": False, "active": active, "error": "wsl_not_installed"}))
                return 1
            link_ok, note = True, ""
            # One station at a time: the radio of the WSL station is off BEFORE the relay becomes active.
            if args.name == "relay" and running:
                rc, note = wsl_sh(cfg, WSL_LINK_STOP, 40)
                if rc != 0:
                    print(json.dumps({"ok": False, "active": active, "error": "wsl_link_not_stopped", "note": note[-300:]}))
                    return 1
            cfg.update(stations[args.name])
            cfg.update(station=args.name, stations=stations)
            save_config(cfg)
            if args.name == "wsl":
                try:
                    rc, note = wsl_sh(cfg, WSL_LINK_START, 40)
                    link_ok = rc == 0
                except (OSError, subprocess.TimeoutExpired) as e:
                    link_ok, note = False, str(e)
            print(json.dumps({"ok": True, "active": args.name, "link_ok": link_ok, "note": note[-300:]}))
            return 0

        # --- WSL station only ---
        running = wsl_running(cfg)
        if running is None:
            print(json.dumps({"ok": False, "error": "wsl_not_installed"}))
            return 1
        if action == "wsl-status":
            doc = {"ok": True, "running": running, "services": [], "card": None, "driver": None}
            if running:                                  # a status must not start the station
                rc, text = wsl_sh(cfg, WSL_STATUS, 25)
                for line in text.splitlines():
                    f = line.strip().split("|")
                    if f[0] == "SVC" and len(f) == 4:
                        doc["services"].append({"name": f[1], "active": f[2], "enabled": f[3]})
                    elif f[0] in ("CARD", "DRIVER") and len(f) == 2:
                        doc[f[0].lower()] = f[1] == "yes"
                if rc != 0 or len(doc["services"]) != len(WSL_SERVICES):
                    doc = {"ok": False, "error": "no_answer", "note": text[-300:]}
            print(json.dumps(doc))
            return 0 if doc["ok"] else 1
        if action in ("wsl-logs", "wsl-service"):
            if args.service not in WSL_SERVICES:
                print("ERROR: unknown service", file=sys.stderr)
                return 2
            if action == "wsl-logs":
                if not running:
                    print("The WSL station is not running.")
                    return 1
                rc, text = wsl_sh(cfg, f"journalctl -u '{args.service}' -n 120 --no-pager 2>&1\n", 30)
            elif args.do in ("start", "stop", "restart"):
                if args.do != "stop" and args.service.startswith("wifibroadcast") and active != "wsl":
                    print("The Relay Station is active. Switch to the WSL Station first.")
                    return 1
                if args.do == "stop" and not running:
                    print("already stopped")
                    return 0
                check = "true" if args.do == "stop" else f"systemctl is-active '{args.service}'"
                rc, text = wsl_sh(cfg, f"systemctl {args.do} '{args.service}' && {check}\n", 80)
            else:
                print("ERROR: --do start|stop|restart", file=sys.stderr)
                return 2
            print(text)
            return 0 if rc == 0 else 1
        if action == "wsl-repair":
            if active != "wsl":
                print("The Relay Station is active. Switch to the WSL Station first.")
                return 1
            rc, text = wsl_sh(cfg, WSL_REPAIR, 125)
            print(text)
            return 0 if rc == 0 else 1
    except subprocess.TimeoutExpired:
        print(json.dumps({"ok": False, "error": "timeout"}))
        return 1
    except (OSError, ValueError) as e:
        print(json.dumps({"ok": False, "error": "failed", "note": str(e)}))
        return 1
    print("ERROR: unknown station action", file=sys.stderr)
    return 1


# ---------------------------------------------------------------------------
# config subcommand
# ---------------------------------------------------------------------------
def config_actions(args, cfg):
    if args.action == "show":
        safe = {k: ("***" if "password" in k.lower() else v) for k, v in cfg.items()}
        print(json.dumps(safe, indent=2))
        print(f"\nConfig file: {CONFIG_PATH}")
        return 0

    if args.action == "set":
        # Update non-password fields in ssh_config.json
        updates = {}
        if getattr(args, "primary_ip",      None) is not None: updates["primary_ip"]      = args.primary_ip
        if getattr(args, "primary_port",    None) is not None: updates["primary_port"]     = args.primary_port
        if getattr(args, "secondary_ip",    None) is not None: updates["secondary_ip"]     = args.secondary_ip
        if getattr(args, "secondary_port",  None) is not None: updates["secondary_port"]   = args.secondary_port
        if getattr(args, "username",        None) is not None: updates["username"]         = args.username
        if getattr(args, "relay_ip",        None) is not None: updates["relay_ip"]         = args.relay_ip
        if getattr(args, "relay_ssh_port",  None) is not None: updates["relay_ssh_port"]   = args.relay_ssh_port
        if getattr(args, "relay_username",  None) is not None: updates["relay_username"]   = args.relay_username

        # Each station has its own addresses; the flat keys follow only the active one.
        active, stations = station_state(cfg)
        name = getattr(args, "station", None) or active
        stations[name].update(updates)
        if name == active:
            cfg.update(updates)
        cfg.update(station=active, stations=stations)
        save_config(cfg)
        print(f"Config saved: {CONFIG_PATH}")

        # Save passwords to keyring
        comp_user  = stations[name].get("username",       "roz")
        relay_user = stations[name].get("relay_username", "vind-admin")
        if getattr(args, "companion_password", None) is not None and args.companion_password:
            keyring.set_password("Drone-Control", comp_user, args.companion_password)
            print(f"Companion password saved to keyring (user: {comp_user})")
        if getattr(args, "relay_password", None) is not None and args.relay_password:
            keyring.set_password("Drone-Control", relay_user, args.relay_password)
            print(f"Relay password saved to keyring (user: {relay_user})")
        return 0

    print("ERROR: unknown config action", file=sys.stderr)
    return 1


# ---------------------------------------------------------------------------
# status subcommand — fast TCP reachability check, no password needed
# ---------------------------------------------------------------------------
def status_actions(cfg):
    primary_ip     = cfg.get("primary_ip", "")
    primary_port   = cfg.get("primary_port", "22")
    secondary_ip   = cfg.get("secondary_ip")
    secondary_port = cfg.get("secondary_port", "22")
    relay_ip       = cfg.get("relay_ip", "")
    relay_port     = cfg.get("relay_ssh_port", "22")

    # Companion: try primary, fall back to secondary
    comp_ok = bool(primary_ip and is_reachable(primary_ip, primary_port, timeout=3))
    if not comp_ok and secondary_ip:
        comp_ok = is_reachable(secondary_ip, secondary_port, timeout=3)

    # Relay
    relay_ok = bool(relay_ip and is_reachable(relay_ip, relay_port, timeout=3))

    print(f"COMPANION:{'reachable' if comp_ok else 'unreachable'}", flush=True)
    print(f"RELAY:{'reachable' if relay_ok else 'unreachable'}", flush=True)
    return 0


# ---------------------------------------------------------------------------
# CLI parser
# ---------------------------------------------------------------------------
def main():
    parser = argparse.ArgumentParser(description="PXLABS CLI v2.2 — companion/relay control bridge")
    sub = parser.add_subparsers(dest="cmd", required=True)

    sub.add_parser("check-keyring", help="Probe the active credential backend without reading operator credentials")

    # companion
    p_comp = sub.add_parser("companion")
    p_comp.add_argument("action", choices=[
        "front-switch", "bottom-switch", "split-front-bottom", "split-bottom-front",
        "camera-list", "camera-set-alias",
        "camera-apply", "camera-query", "camera-params",
        "wifi-temp",
        "capture-front", "capture-bottom",
        "reboot", "shutdown", "ssh-terminal",
        "map-record-start", "map-record-status", "map-record-stop", "map-list",
        "map-build-start", "map-build-status", "map-build-stop", "map-get", "map-live",
        "map-create", "map-create-status", "map-create-stop", "map-accept", "map-test", "map-pass-rule",
        "map-loc-start", "map-loc-stop", "map-loc-status", "map-loc-here",
        "map-zones-get", "map-zones-put",
        "map-places-get", "map-places-put", "map-missions-get", "map-missions-put",
        "nav-plan-preview", "nav-goto-load", "nav-mission-load",
        "nav-start", "nav-floor", "nav-status", "nav-stop", "nav-cancel", "nav-watch",
    ])
    p_comp.add_argument("--swap",       action="store_true", help="swap camera mapping")
    p_comp.add_argument("--device",     default=None, help="camera device path or stable id/alias (no default — "
                                                            "/dev/videoN is not a stable identity on the companion)")
    p_comp.add_argument("--resolution", default="1920x1080",   help="resolution e.g. 1920x1080")
    p_comp.add_argument("--fps",        default="60",          help="frames per second")
    p_comp.add_argument("--format",     default="MJPG",        help="pixel format e.g. MJPG or UYVY")
    p_comp.add_argument("--all",        action="store_true",   help="camera-list: include non-streamable nodes; map-list: every map, not only G-Control's")
    p_comp.add_argument("--id",         default="",            help="camera-set-alias: stable camera id")
    p_comp.add_argument("--name",       default="",            help="camera-set-alias: alias (1-32 chars); map-get / map-places-* / map-missions-* / nav-*-load / nav-plan-preview: map name")
    p_comp.add_argument("--primary",    default="",            help="camera-apply: primary camera id/alias/dev")
    p_comp.add_argument("--secondary",  default="",            help="camera-apply: secondary PiP camera id/alias/dev")
    p_comp.add_argument("--x",          default="",            help="map-loc-here: metres on the map")
    p_comp.add_argument("--y",          default="",            help="map-loc-here: metres on the map")
    p_comp.add_argument("--yaw",        default="",            help="map-loc-here: radians, CCW from +x")
    p_comp.add_argument("--label",      default="",            help="map-record-start: recording label (letters, digits, _ -)")
    p_comp.add_argument("--fast",       action="store_true",   help="map-record-status: skip topic-rate measurement")
    p_comp.add_argument("--purpose",    default="", choices=["", "map", "test"], help="map-record-start: map = make the map after Stop, test = test drive for --name")
    p_comp.add_argument("--percent",    default="",            help="map-pass-rule: new pass value of the test drives, 50-100 (without: read)")
    p_comp.add_argument("--bag",        default="",            help="map-build-start: recording folder name")
    p_comp.add_argument("--map-name",   default="",            help="map-build-start: new map name")

    # relay
    p_relay = sub.add_parser("relay")
    p_relay.add_argument("action", choices=["reboot", "shutdown", "ssh-terminal", "wfb"])
    p_relay.add_argument("wfb_action", nargs="?",
                         choices=["refresh", "switch", "status", "logs",
                                  "view-config", "list-nics", "set-nics"])
    p_relay.add_argument("--mode",  choices=["standalone", "cluster"])
    p_relay.add_argument("--nics")

    # services
    p_svc = sub.add_parser("services")
    p_svc.add_argument("action", choices=["refresh", "start", "stop", "restart", "enable", "disable"])
    p_svc.add_argument("--target",  required=True, choices=["companion", "relay"])
    p_svc.add_argument("--service")

    # wfb-config — edit wifibroadcast.cfg safely (watchdog apply + rollback)
    p_wfb = sub.add_parser("wfb-config")
    p_wfb.add_argument("action", choices=[
        "get", "params", "set", "set-both", "restore-default", "confirm",
        "check-secondary", "radio-get", "radio-set", "nic-info",
        "mode-switch", "mode-profiles"])
    p_wfb.add_argument("--mode", choices=["standalone", "cluster"],
                       help="mode-switch: target relay WFB mode")
    p_wfb.add_argument("--target", choices=["companion", "relay"])
    p_wfb.add_argument("--params", help="comma list: section.key=value "
                       "(e.g. base.mcs_index=2,video.fec_k=8)")
    p_wfb.add_argument("--danger-ack", action="store_true",
                       help="acknowledge a TIER2 (both-ends) change")
    p_wfb.add_argument("--timeout", help="watchdog rollback timeout seconds (default 60)")

    # radio-get / radio-set — live TX radiotap tuning via wfb_tx_cmd
    p_wfb.add_argument("--stream", choices=list(WFB_STREAMS) + ["all"],
                       help="which wfb_tx stream to read/tune (default: all)")
    p_wfb.add_argument("--stbc", type=int, help="spatial streams 0-3 (TX diversity)")
    p_wfb.add_argument("--ldpc", type=int, help="1 to enable LDPC FEC, 0 to disable")
    p_wfb.add_argument("--mcs-index", dest="mcs_index", type=int, help="MCS index 0-7")
    p_wfb.add_argument("--short-gi", dest="short_gi", type=int, help="1 short GI, 0 long")
    p_wfb.add_argument("--bandwidth", type=int, help="radiotap width 20 or 40 (header only)")
    p_wfb.add_argument("--revert-after", dest="revert_after", type=int,
                       help="seconds before auto-revert unless confirmed "
                            "(default 30, 0 to disable)")

    # status — fast reachability check, no password needed
    sub.add_parser("status")

    # station - which ground station is active, and the WSL station on this PC
    p_sta = sub.add_parser("station")
    p_sta.add_argument("action", choices=["get", "use", "wsl-status", "wsl-service", "wsl-logs", "wsl-repair"])
    p_sta.add_argument("--name",    default="", help="use: relay | wsl")
    p_sta.add_argument("--service", default="", help="wsl-service / wsl-logs")
    p_sta.add_argument("--do",      default="", help="wsl-service: start | stop | restart")

    # config
    p_cfg = sub.add_parser("config")
    p_cfg.add_argument("action", choices=["show", "set"])
    p_cfg.add_argument("--primary-ip")
    p_cfg.add_argument("--primary-port")
    p_cfg.add_argument("--secondary-ip")
    p_cfg.add_argument("--secondary-port")
    p_cfg.add_argument("--username")
    p_cfg.add_argument("--credentials-stdin", action="store_true")
    p_cfg.add_argument("--relay-ip")
    p_cfg.add_argument("--relay-ssh-port")
    p_cfg.add_argument("--relay-username")
    p_cfg.add_argument("--station", choices=["relay", "wsl"], help="set: profile to change (default: the active one)")


    args = parser.parse_args()
    if args.cmd == "check-keyring":
        backend = keyring.get_keyring()
        print("Backend", type(backend).__module__, type(backend).__name__)
        if sys.platform == "win32" and type(backend).__module__ != "keyring.backends.Windows":
            return 1
        backend.get_password("PXLABS-RC-diagnostic", "nonexistent-" + os.urandom(12).hex())
        print("Keyring lookup succeeded")
        return 0
    if getattr(args, "credentials_stdin", False):
        credentials = json.loads(sys.stdin.buffer.read().decode("utf-8"))
        args.companion_password = credentials.get("companion-password")
        args.relay_password = credentials.get("relay-password")
    cfg  = load_config()

    if args.cmd == "companion":
        return companion_actions(args, cfg)
    if args.cmd == "relay":
        return relay_actions(args, cfg)
    if args.cmd == "services":
        return services_actions(args, cfg)
    if args.cmd == "wfb-config":
        return wfb_config_actions(args, cfg)
    if args.cmd == "config":
        return config_actions(args, cfg)
    if args.cmd == "status":
        return status_actions(cfg)
    if args.cmd == "station":
        return station_actions(args, cfg)
    return 1


if __name__ == "__main__":
    sys.exit(main())
