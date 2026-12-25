"""Offline tests for the mapping CLI actions. SSH and keyring are mocked."""
import importlib.util, sys, unittest
from pathlib import Path
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[3]
spec = importlib.util.spec_from_file_location("cli", ROOT / "tools/pxlabs_cli.py")
cli = importlib.util.module_from_spec(spec)
with patch.dict(sys.modules, keyring=Mock(), paramiko=Mock()):
    spec.loader.exec_module(cli)


def run(argv, ssh_result=(True, '{"ok":true}', "", 0)):
    calls = []
    def fake_ssh(host, port, user, pw, cmd, **kw):
        calls.append(cmd)
        return ssh_result
    with patch.object(sys, "argv", ["cli", *argv]), \
         patch.object(cli, "ssh_exec", side_effect=fake_ssh), \
         patch.object(cli, "get_password", return_value="pw"), \
         patch.object(cli, "load_config", return_value=cli._default_config()), \
         patch.object(cli, "pick_companion_host", return_value=("127.0.0.1", "2222")):
        rc = cli.main()
    return rc, calls


class Mapping(unittest.TestCase):
    def test_start_quotes_label(self):
        rc, calls = run(["companion", "map-record-start", "--label=house_v6"])
        self.assertEqual(rc, 0)
        self.assertEqual(calls, ["/home/roz/bin/rover-map record-start house_v6"])

    def test_bad_labels_rejected_before_ssh(self):
        for bad in ["", "a b", "x;reboot", "$(id)", "-rf", "a" * 41, "../x", "abc\n", "_x"]:
            rc, calls = run(["companion", "map-record-start", "--label=" + bad])
            self.assertEqual(rc, 2, bad)
            self.assertEqual(calls, [], bad)

    def test_status_stop_list(self):
        for action, remote in [("map-record-status", "record-status"), ("map-record-stop", "record-stop"), ("map-list", "list")]:
            rc, calls = run(["companion", action])
            self.assertEqual((rc, calls), (0, ["/home/roz/bin/rover-map " + remote]))

    def test_zones_put_is_checked_before_ssh(self):
        import io, json
        sha = "a" * 64
        good = {"sha256": sha, "zones": [{"id": "z1", "name": "Glass", "polygon": [[0, 0], [1, 0], [1, 1]]}], "no_glass": False}
        def put(doc):
            with patch.object(sys, "stdin", Mock(buffer=io.BytesIO(json.dumps(doc).encode()))), patch("sys.stderr"):
                return run(["companion", "map-zones-put", "--name=house"])
        self.assertEqual(put(good), (0, ["/home/roz/bin/rover-map zones-put house"]))
        self.assertEqual(put({**good, "zones": [], "no_glass": True})[0], 0)
        for bad in [{**good, "zones": []}, {**good, "sha256": "x"}, {**good, "no_glass": 1}, {"zones": []}, []]:
            self.assertEqual(put(bad), (2, []), bad)
        self.assertEqual(run(["companion", "map-zones-get", "--name=house"]), (0, ["/home/roz/bin/rover-map zones-get house"]))

    def test_live_position_commands(self):
        rc, calls = run(["companion", "map-loc-start", "--name=house_v6"])
        self.assertEqual((rc, calls), (0, ["/home/roz/bin/rover-map loc-start house_v6"]))
        for bad in ["", "a b", "x;reboot", "$(id)", "../x", "a\n"]:
            rc, calls = run(["companion", "map-loc-start", "--name=" + bad])
            self.assertEqual((rc, calls), (2, []), bad)
        here = ["companion", "map-loc-here", "--name=house"]
        self.assertEqual(run(here + ["--x=-1.250", "--y=3.000", "--yaw=-0.5236"]),
                         (0, ["/home/roz/bin/rover-map loc-here house -1.250 3.000 -0.5236"]))
        for bad in [["--x=1", "--y=2"], ["--x=nan", "--y=2", "--yaw=0"], ["--x=1;ls", "--y=2", "--yaw=0"], ["--x=1", "--y=2", "--yaw=90"]]:
            self.assertEqual(run(here + bad), (2, []), bad)
        for action, remote in [("map-loc-stop", "loc-stop"), ("map-loc-status", "loc-status")]:
            rc, calls = run(["companion", action])
            self.assertEqual((rc, calls), (0, ["/home/roz/bin/rover-map " + remote]))
        with patch("sys.stdout"), patch("sys.stderr"):
            rc, _ = run(["companion", "map-loc-start", "--name=x"], (False, "", "SSH error: timeout", -1))
        self.assertEqual(rc, cli.MAP_EXIT_SSH)

    def test_label_40_ok_41_rejected(self):
        rc, calls = run(["companion", "map-record-start", "--label=" + "a" * 40])
        self.assertEqual((rc, len(calls)), (0, 1))
        rc, calls = run(["companion", "map-record-start", "--label=" + "a" * 41])
        self.assertEqual((rc, calls), (2, []))

    def test_remote_exit_codes_pass_through(self):
        for code, out in [(1, '{"ok":false,"error":"already recording"}'),
                          (2, ""), (3, '{"ok":false,"error":"ROZ-NAV2 unreachable"}')]:
            with patch("sys.stdout"), patch("sys.stderr"):
                rc, _ = run(["companion", "map-record-status"], (False, out, "", code))
            self.assertEqual(rc, code)

    def test_died_status_exit0_prints_json(self):
        died = '{"ok":false,"recording":false,"died":true,"size_gb":2.0}'
        with patch("builtins.print") as pr:
            rc, _ = run(["companion", "map-record-status"], (True, died, "", 0))
        self.assertEqual(rc, 0)
        self.assertIn(died, [c.args[0] for c in pr.call_args_list])

    def test_ssh_failure_is_exit4_unknown(self):
        with patch("sys.stderr") as err:
            rc, _ = run(["companion", "map-record-stop"], (False, "", "SSH error: timed out", 1))
        self.assertEqual(rc, 4)
        self.assertIn("OUTCOME UNKNOWN", "".join(c.args[0] for c in err.write.call_args_list))

    def test_deadline_passed_per_action(self):
        seen = {}
        def fake_ssh(host, port, user, pw, cmd, **kw):
            seen[cmd.split()[1]] = kw.get("until")
            return (True, "{}", "", 0)
        for action in ["map-record-status", "map-list", "map-record-stop"]:
            with patch.object(sys, "argv", ["cli", "companion", action]), \
                 patch.object(cli, "ssh_exec", side_effect=fake_ssh), \
                 patch.object(cli, "get_password", return_value="pw"), \
                 patch.object(cli, "load_config", return_value=cli._default_config()), \
                 patch.object(cli, "pick_companion_host", return_value=("127.0.0.1", "2222")), \
                 patch.object(cli.time, "monotonic", return_value=1000.0), patch("builtins.print"):
                cli.main()
        self.assertEqual(seen, {"record-status": 1020.0, "list": 1030.0, "record-stop": 1075.0})

    def test_status_fast_flag(self):
        rc, calls = run(["companion", "map-record-status", "--fast"])
        self.assertEqual((rc, calls), (0, ["/home/roz/bin/rover-map record-status --fast"]))

    def test_build_start_validates_and_quotes(self):
        rc, calls = run(["companion", "map-build-start", "--bag=20261223_102407_map_x", "--map-name=map_x"])
        self.assertEqual((rc, calls), (0, ["/home/roz/bin/rover-map build-start 20261223_102407_map_x map_x"]))
        for bag, name in [("../etc", "m"), ("a b", "m"), ("ok", "_bad"), ("ok", "a" * 41), ("", "m")]:
            with patch("sys.stderr"):
                rc, calls = run(["companion", "map-build-start", "--bag=" + bag, "--map-name=" + name])
            self.assertEqual((rc, calls), (2, []), (bag, name))

    def test_build_status_stop_and_list_all(self):
        for argv, remote in [(["map-build-status"], "build-status"), (["map-build-stop"], "build-stop"),
                             (["map-list", "--all"], "list --all")]:
            rc, calls = run(["companion", *argv])
            self.assertEqual((rc, calls), (0, ["/home/roz/bin/rover-map " + remote]))

    def test_map_get_checks_sha_and_paths(self):
        import hashlib, json as _j, tempfile
        tmp = Path(tempfile.mkdtemp())
        png_bytes = b"PNGDATA"
        good = hashlib.sha256(png_bytes).hexdigest()
        reply = _j.dumps({"ok": True, "png": "/r/m.png", "yaml": "/r/m.yaml", "sha256": good,
                          "width": 2, "height": 2, "resolution": 0.05, "origin": [0, 0, 0]})
        def fake_get(h, p, u, pw, remote, local):
            Path(local).write_bytes(png_bytes if remote.endswith(".png") else b"yaml")
            return True
        with patch.object(cli, "_map_cache_dir", return_value=tmp), \
             patch.object(cli, "sftp_get", side_effect=fake_get), patch("builtins.print") as pr:
            rc, calls = run(["companion", "map-get", "--name=m"], (True, reply, "", 0))
        self.assertEqual(rc, 0)
        self.assertEqual(calls, ["/home/roz/bin/rover-map map-get m"])
        out = _j.loads([c.args[0] for c in pr.call_args_list if str(c.args[0]).startswith("{")][-1])
        self.assertTrue(out["local_png"].endswith("m.png"))
        # checksum mismatch -> exit 1 and the file is removed
        bad = reply.replace(good, "0" * 64)
        with patch.object(cli, "_map_cache_dir", return_value=tmp), \
             patch.object(cli, "sftp_get", side_effect=fake_get), patch("builtins.print"):
            rc, _ = run(["companion", "map-get", "--name=m"], (True, bad, "", 0))
        self.assertEqual(rc, 1)
        self.assertFalse((tmp / ("0" * 64) / "m.png").exists())

    def test_map_get_interrupted_yaml_leaves_no_file(self):
        import hashlib, json as _j, tempfile
        tmp = Path(tempfile.mkdtemp())
        png_bytes = b"PNG2"
        good = hashlib.sha256(png_bytes).hexdigest()
        reply = _j.dumps({"ok": True, "png": "/r/m.png", "yaml": "/r/m.yaml", "sha256": good,
                          "width": 2, "height": 2, "resolution": 0.05, "origin": [0, 0, 0]})
        def flaky(h, p, u, pw, remote, local):
            Path(local).write_bytes(png_bytes if remote.endswith(".png") else b"partial")
            return remote.endswith(".png")          # YAML transfer "fails" after a partial write
        with patch.object(cli, "_map_cache_dir", return_value=tmp), \
             patch.object(cli, "sftp_get", side_effect=flaky), patch("builtins.print"):
            rc, _ = run(["companion", "map-get", "--name=m"], (True, reply, "", 0))
        self.assertEqual(rc, 4)
        d = tmp / good
        self.assertTrue((d / "m.png").exists())
        self.assertFalse((d / "m.yaml").exists())
        self.assertFalse(any(x.name.endswith(".part") for x in d.iterdir()))

    def test_map_get_bad_name_rejected(self):
        with patch("sys.stderr"):
            rc, calls = run(["companion", "map-get", "--name=../x"])
        self.assertEqual((rc, calls), (2, []))

    def test_map_live_uses_stream(self):
        seen = []
        with patch.object(sys, "argv", ["cli", "companion", "map-live"]), \
             patch.object(cli, "ssh_stream_lines", side_effect=lambda *a: seen.append(a[-1]) or 0), \
             patch.object(cli, "get_password", return_value="pw"), \
             patch.object(cli, "load_config", return_value=cli._default_config()), \
             patch.object(cli, "pick_companion_host", return_value=("127.0.0.1", "2222")):
            rc = cli.main()
        self.assertEqual((rc, seen), (0, ["/home/roz/bin/rover-map live"]))

    def test_missing_wrapper_is_explained(self):
        with patch("sys.stderr") as err:
            rc, _ = run(["companion", "map-list"], (False, "", "bash: /home/roz/bin/rover-map: No such file or directory", 127))
        self.assertEqual(rc, 127)
        self.assertIn("not found on the companion", "".join(c.args[0] for c in err.write.call_args_list))


class Places(unittest.TestCase):
    def _put(self, stdin_bytes, name="house_map_v5"):
        import io
        seen = []
        def fake_ssh(host, port, user, pw, cmd, **kw):
            seen.append((cmd, kw.get("input_bytes")))
            return (True, '{"ok":true,"count":1}', "", 0)
        stdin = Mock(); stdin.buffer = io.BytesIO(stdin_bytes)
        with patch.object(sys, "argv", ["cli", "companion", "map-places-put", "--name=" + name]), \
             patch.object(sys, "stdin", stdin), \
             patch.object(cli, "ssh_exec", side_effect=fake_ssh), \
             patch.object(cli, "get_password", return_value="pw"), \
             patch.object(cli, "load_config", return_value=cli._default_config()), \
             patch.object(cli, "pick_companion_host", return_value=("127.0.0.1", "2222")):
            rc = cli.main()
        return rc, seen

    def test_get_quotes_name(self):
        rc, calls = run(["companion", "map-places-get", "--name=house_map_v5"])
        self.assertEqual((rc, calls), (0, ["/home/roz/bin/rover-map places-get house_map_v5"]))

    def test_get_bad_name_rejected(self):
        for bad in ["", "a b", "$(id)", "../x", "-rf"]:
            rc, calls = run(["companion", "map-places-get", "--name=" + bad])
            self.assertEqual((rc, calls), (2, []), bad)

    def test_put_sends_json_on_stdin(self):
        doc = b'{"map":"house_map_v5","sha256":"ab","places":[{"id":"p1","name":"Kitchen","x":1,"y":2,"yaw":null}]}'
        rc, seen = self._put(doc)
        self.assertEqual(rc, 0)
        self.assertEqual(seen[0][0], "/home/roz/bin/rover-map places-put house_map_v5")
        import json
        self.assertEqual(json.loads(seen[0][1])["places"][0]["name"], "Kitchen")

    def test_put_rejects_wrong_map_bad_json_and_size(self):
        for data in [b'{"map":"other","places":[]}', b'not json', b'[]', b'{"map":"house_map_v5"}',
                     b'{"map":"house_map_v5","places":[],"x":"' + b"a" * (256 * 1024) + b'"}']:
            rc, seen = self._put(data)
            self.assertEqual((rc, seen), (2, []), data[:40])


class Nav(unittest.TestCase):
    """AutoNav commands (companion contract "Navigation" 2026-12-24)."""
    def _call(self, argv, stdin_bytes=b"", result=(True, '{"ok":true}', "", 0)):
        import io
        seen = []
        def fake_ssh(host, port, user, pw, cmd, **kw):
            seen.append((cmd, kw.get("input_bytes"), kw.get("until")))
            return result
        stdin = Mock(); stdin.buffer = io.BytesIO(stdin_bytes)
        with patch.object(sys, "argv", ["cli", "companion", *argv]), \
             patch.object(sys, "stdin", stdin), \
             patch.object(cli, "ssh_exec", side_effect=fake_ssh), \
             patch.object(cli, "get_password", return_value="pw"), \
             patch.object(cli, "load_config", return_value=cli._default_config()), \
             patch.object(cli, "pick_companion_host", return_value=("127.0.0.1", "2222")), \
             patch("sys.stderr"), patch("builtins.print"):
            rc = cli.main()
        return rc, seen

    def test_no_arg_commands(self):
        for action in ["nav-status", "nav-stop", "nav-cancel"]:
            rc, seen = self._call([action])
            self.assertEqual(rc, 0)
            self.assertEqual(seen[0][0], "/home/roz/bin/rover-map " + action)
            self.assertIsNone(seen[0][1])
            self.assertIsNotNone(seen[0][2])          # end-to-end deadline always set

    def test_goal_forms_sent_on_stdin(self):
        import json
        for action, remote in [("nav-plan-preview", "plan-preview"), ("nav-goto-load", "goto-load")]:
            for body in [{"goal": {"x": 1.5, "y": -2, "yaw": None}}, {"place": "p1"}, {"goal": {"x": 0, "y": 0}}]:
                rc, seen = self._call([action, "--name=house_map_v4"], json.dumps(body).encode())
                self.assertEqual(rc, 0, (action, body))
                self.assertEqual(seen[0][0], "/home/roz/bin/rover-map %s house_map_v4" % remote)
                self.assertEqual(json.loads(seen[0][1]), body)

    def test_preview_start_allowed_only_for_preview(self):
        body = b'{"place":"p2","start":{"x":1,"y":2,"yaw":null}}'
        rc, seen = self._call(["nav-plan-preview", "--name=m1"], body)
        self.assertEqual((rc, len(seen)), (0, 1))
        rc, seen = self._call(["nav-goto-load", "--name=m1"], body)
        self.assertEqual((rc, seen), (2, []))

    def test_bad_goal_rejected_before_ssh(self):
        for data in [b"", b"[]", b"not json", b'{"goal":{"x":"1","y":2}}', b'{"goal":{"x":1}}',
                     b'{"goal":{"x":1,"y":2},"place":"p"}', b'{}', b'{"place":""}',
                     b'{"goal":{"x":1e9,"y":0}}', b'{"goal":{"x":true,"y":0}}', b'{"goal":{"x":1,"y":2,"yaw":"n"}}']:
            rc, seen = self._call(["nav-goto-load", "--name=m1"], data)
            self.assertEqual((rc, seen), (2, []), data)

    def test_bad_map_name_rejected(self):
        for bad in ["", "a b", "$(id)", "../x", "-rf"]:
            rc, seen = self._call(["nav-goto-load", "--name=" + bad], b'{"place":"p"}')
            self.assertEqual((rc, seen), (2, []), bad)

    def test_mission_load_forms(self):
        import json
        ok = [{"mission": "m1"}, {"steps": [{"place": "p1", "wait_s": 0}, {"x": 1, "y": 2, "wait_s": 30}]},
              {"steps": [{"place": "p1"}]}]
        for body in ok:
            rc, seen = self._call(["nav-mission-load", "--name=m1"], json.dumps(body).encode())
            self.assertEqual(rc, 0, body)
            self.assertEqual(seen[0][0], "/home/roz/bin/rover-map mission-load m1")
        bad = [{"steps": []}, {"steps": [{"place": "p", "wait_s": 601}]}, {"steps": [{"wait_s": 1}]},
               {"steps": [{"place": "p", "x": 1, "y": 2}]}, {"mission": "m", "steps": []},
               {"steps": [{"place": "p"}] * 101}, {"mission": ""}]
        for body in bad:
            rc, seen = self._call(["nav-mission-load", "--name=m1"], json.dumps(body).encode())
            self.assertEqual((rc, seen), (2, []), body)

    def test_start_guard(self):
        import json
        rc, seen = self._call(["nav-start"], b'{"plan_id":"p-1","stop_seq":4}')
        self.assertEqual((rc, json.loads(seen[0][1])), (0, {"plan_id": "p-1", "stop_seq": 4}))
        for bad in [b'{}', b'', b'{"plan_id":"a"}', b'{"stop_seq":1}', b'{"plan_id":5,"stop_seq":1}', b'{"stop_seq":"4"}', b'{"stop_seq":true}', b'{"x":1}', b'[]', b'junk']:
            rc, seen = self._call(["nav-start"], bad)
            self.assertEqual((rc, seen), (2, []), bad)

    def test_ssh_failure_is_unknown_exit4(self):
        rc, _ = self._call(["nav-start"], b'{"plan_id":"a","stop_seq":1}', result=(False, "", "SSH error: timed out", None))
        self.assertEqual(rc, cli.MAP_EXIT_SSH)

    def test_refusal_passes_exit1(self):
        rc, _ = self._call(["nav-start"], b'{"plan_id":"a","stop_seq":1}', result=(False, '{"ok":false,"error":"refused","reason":"not_armed"}', "", 1))
        self.assertEqual(rc, 1)

    def test_missions_get_put(self):
        rc, seen = self._call(["map-missions-get", "--name=m1"])
        self.assertEqual(seen[0][0], "/home/roz/bin/rover-map missions-get m1")
        rc, seen = self._call(["map-missions-put", "--name=m1"], b'{"map":"m1","missions":[]}')
        self.assertEqual((rc, seen[0][0]), (0, "/home/roz/bin/rover-map missions-put m1"))
        rc, seen = self._call(["map-missions-put", "--name=m1"], b'{"map":"other","missions":[]}')
        self.assertEqual((rc, seen), (2, []))

    def test_watch_remote_loop_is_heartbeat_gated(self):
        r = cli.NAV_WATCH_REMOTE
        self.assertTrue(r.startswith("bash -c "))
        self.assertIn("read -r -t 2 hb", r)       # ends ~2 s after the last heartbeat
        self.assertIn('{"hb":"%s"}', r)           # echoes the newest beat id before each status
        self.assertIn("read -r -t 0.05", r)       # drains a backlog: a dead G-Control cannot keep it alive
        self.assertIn("/home/roz/bin/rover-map nav-status", r)
        with patch.object(sys, "argv", ["cli", "companion", "nav-watch"]), \
             patch.object(cli, "ssh_stream_heartbeat", return_value=0) as sh, \
             patch.object(cli, "get_password", return_value="pw"), \
             patch.object(cli, "load_config", return_value=cli._default_config()), \
             patch.object(cli, "pick_companion_host", return_value=("127.0.0.1", "2222")):
            self.assertEqual(cli.main(), 0)
        self.assertEqual(sh.call_args[0][4], r)


class NavWatchPrefer(unittest.TestCase):
    """The rover's own nav-watch is used only if its answers carry the beat id."""
    def _run(self, native, beats=5, tail=0.0):
        import io, os, threading, time as _t
        cmds, out = [], io.StringIO()
        class Chan:
            def __init__(s): s.q = []; s.cmd = None; s.done = False
            def exec_command(s, c):
                s.cmd = c; cmds.append(c)
                s.done = native is None and c == cli.NAV_WATCH_NATIVE
            def sendall(s, b):
                if s.done: raise OSError("Socket is closed")
                hb = b.decode().strip()
                if s.cmd == cli.NAV_WATCH_NATIVE:
                    if native: s.q.append((native % hb).encode() + b"\n")
                else:
                    s.q.append(('{"hb":"%s"}\n{"ok":true,"state":"old"}\n' % hb).encode())
            def recv_ready(s): return bool(s.q)
            def recv(s, n): return s.q.pop(0)
            def recv_stderr_ready(s): return False
            def exit_status_ready(s): return s.done
            def recv_exit_status(s): return 2
            def close(s): pass
        class Tr:
            def set_keepalive(s, n): pass
            def open_session(s, timeout=None): return Chan()
            def is_active(s): return True
        class Cli:
            def connect(s, *a, **k): pass
            def get_transport(s): return Tr()
            def close(s): pass
        r, w = os.pipe(); rf = os.fdopen(r); wf = os.fdopen(w, "w")
        def feed():
            for i in range(1, beats + 1): wf.write("%d\n" % i); wf.flush(); _t.sleep(0.15)
            _t.sleep(tail)
            wf.close()
        threading.Thread(target=feed, daemon=True).start()
        with patch.object(cli, "_trusted_client", return_value=Cli()), patch.object(sys, "stdin", rf), patch.object(sys, "stdout", out):
            rc = cli.ssh_stream_heartbeat("h", 22, "u", "p", cli.NAV_WATCH_REMOTE, prefer=cli.NAV_WATCH_NATIVE)
        return rc, cmds, out.getvalue()

    BOTH = [cli.NAV_WATCH_REMOTE, cli.NAV_WATCH_NATIVE]       # the proven way always starts first

    def test_native_with_beat_id_takes_over(self):
        rc, cmds, out = self._run('{"ok":true,"state":"new","hb":"%s"}', beats=8)
        self.assertEqual((rc, cmds), (0, self.BOTH))
        self.assertTrue(out.startswith('{"hb":"1"}'))
        self.assertGreaterEqual(out.count('"new"'), 4)
        self.assertLessEqual(out.count('"old"'), 3)
        self.assertGreater(out.rindex('"new"'), out.rindex('"old"'))
    def test_native_without_beat_id_is_never_shown(self):
        for line in ['{"ok":true,"state":"new","x":"%s"}', '{"ok":false,"error":"%s"}', 'text %s', '{"ok":true,"state":"new","hb":""}%.0s']:
            rc, cmds, out = self._run(line)
            self.assertEqual(cmds, self.BOTH)
            self.assertNotIn('"new"', out); self.assertNotIn("error", out); self.assertNotIn("text", out)
            self.assertEqual(out.count('"old"'), 5)           # not one answer of the proven way is lost
    def test_one_probe_beat_is_answered(self):
        # G-Control sends one beat and waits for its answer (broken on the real rover, 2026-12-25).
        for native in ['{"ok":true,"state":"new","x":"%s"}', '{"ok":true,"state":"new","hb":"%s"}', None]:
            rc, cmds, out = self._run(native, beats=1, tail=0.5)
            self.assertTrue(out.startswith('{"hb":"1"}\n{"ok":true,"state":"old"}\n'), out)
            self.assertEqual(out.count('"old"'), 1)
    def test_rover_without_nav_watch(self):
        rc, cmds, out = self._run(None)
        self.assertEqual(cmds, self.BOTH)
        self.assertEqual(out.count('"old"'), 5)


class NavWatchHeartbeat(unittest.TestCase):
    """ssh_stream_heartbeat: forwards each beat id once (newest only), never on its own; ends on stdin EOF."""
    def _run(self, feed_lines, gap_s, tail_s, connect_delay=0.0):
        import threading, time as _t, os
        sent = []
        class Chan:
            def exec_command(s, c): pass
            def sendall(s, b): sent.append((_t.monotonic(), b))
            def recv_ready(s): return False
            def recv_stderr_ready(s): return False
            def exit_status_ready(s): return False
        class Tr:
            def set_keepalive(s, n): pass
            def open_session(s, timeout=None): return Chan()
            def is_active(s): return True
        class Cli:
            def connect(s, *a, **k): _t.sleep(connect_delay)
            def get_transport(s): return Tr()
            def close(s): pass
        r, w = os.pipe()
        rf = os.fdopen(r, "r"); wf = os.fdopen(w, "w")
        def feeder():
            for x in feed_lines:
                wf.write(x + "\n"); wf.flush(); _t.sleep(gap_s)
            _t.sleep(tail_s)
            wf.close()
        t0 = _t.monotonic()
        threading.Thread(target=feeder, daemon=True).start()
        with patch.object(cli, "_trusted_client", return_value=Cli()), patch.object(sys, "stdin", rf):
            rc = cli.ssh_stream_heartbeat("h", 1, "u", "p", "cmd")
        return rc, [(t - t0, b) for t, b in sent]

    def test_forwards_each_beat_once_and_nothing_on_its_own(self):
        rc, sent = self._run(["1", "2", "3"], 0.4, 2.0)
        self.assertEqual(rc, 0)
        self.assertEqual([b for _, b in sent], [b"1\n", b"2\n", b"3\n"])
        self.assertLess(max(t for t, _ in sent), 1.5)         # nothing after the last beat

    def test_no_stdin_no_beat(self):
        rc, sent = self._run([], 0, 1.0)
        self.assertEqual((rc, sent), (0, []))

    def test_slow_connect_sends_only_newest_queued_beat(self):
        rc, sent = self._run(["1", "2", "3", "4"], 0.1, 1.0, connect_delay=1.0)
        self.assertEqual([b for _, b in sent], [b"4\n"])

    def test_junk_lines_not_forwarded(self):
        rc, sent = self._run(["hb", "1;reboot", "12345678901234"], 0.1, 0.5)
        self.assertEqual(sent, [])


if __name__ == "__main__":
    unittest.main()
