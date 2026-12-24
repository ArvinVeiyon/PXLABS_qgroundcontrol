"""Analyse nav_driver events.log (AutoNav Stop ordering + heartbeat stream)."""
import re, sys

ev = []
for line in open(sys.argv[1], encoding="utf-8"):
    p = line.rstrip("\n").split(" ", 2)
    if len(p) == 3:
        ev.append((int(p[0]), p[1], p[2]))
procs = {}
for t, src, msg in ev:
    if src != "CLI":
        continue
    m = re.match(r"START pid=(\d+) (.*)", msg)
    if m:
        a = m.group(2).split()
        procs[m.group(1)] = {"start": t, "end": None, "action": a[1] if len(a) > 1 else "?", "beats": 0}
    m = re.match(r"END pid=(\d+) exit=(-?\d+)", msg)
    if m and m.group(1) in procs:
        procs[m.group(1)]["end"] = t
    m = re.match(r"BEAT pid=(\d+)", msg)
    if m and m.group(1) in procs:
        procs[m.group(1)]["beats"] += 1

def mark(name):
    for t, src, msg in ev:
        if src == "HARNESS" and msg == "MARK " + name:
            return t
    raise SystemExit("missing mark: " + name)

def win(s):
    a, b = mark(s + " begin"), mark(s + " end")
    return sorted([p for p in procs.values() if a <= p["start"] <= b], key=lambda p: p["start"])

def harness(prefix):
    return [msg for _, src, msg in ev if src == "HARNESS" and msg.startswith(prefix)]

fails = []
def check(cond, text):
    print(("PASS " if cond else "FAIL ") + text)
    if not cond:
        fails.append(text)

# N1
ps = win("N1"); st = [p for p in ps if p["action"] == "nav-start"]; sp = [p for p in ps if p["action"] == "nav-stop"]
press = mark("N1 submit stop")
check(len(st) == 1 and len(sp) == 2, "N1 one start, two stops (immediate + queued): %s" % [p["action"] for p in ps])
if len(st) == 1 and len(sp) == 2:
    check(sp[0]["start"] - press < 400 and sp[0]["start"] < st[0]["end"], "N1 immediate stop launched %d ms after press, before the start ended" % (sp[0]["start"] - press))
    check(sp[1]["start"] >= st[0]["end"], "N1 queued stop runs after the start ended")
check(any("N1 start ok" in m for m in harness("REQ")) and any("N1 stop ok" in m for m in harness("REQ")), "N1 start and stop requests complete ok")
# N2
ps = win("N2")
check([p["action"] for p in ps].count("nav-start") == 0, "N2 queued start never launched: %s" % [p["action"] for p in ps])
check(any(m.startswith("REQ N2 start failed Cancelled") for m in harness("REQ")), "N2 queued start reported Cancelled")
ld = [p for p in ps if p["action"] == "nav-goto-load"]; sp = [p for p in ps if p["action"] == "nav-stop"]
check(len(ld) == 1 and ld[0]["end"] is not None, "N2 in-flight load not killed")
check(len(sp) >= 1 and sp[0]["start"] - mark("N2 submit stop") < 400, "N2 stop launched at once (out of band)")
# N3
ps = win("N3"); pv = [p for p in ps if p["action"] == "nav-plan-preview"]; sp = [p for p in ps if p["action"] == "nav-stop"]
check(len(pv) == 1 and pv[0]["end"] is None, "N3 preview killed")
check(len(sp) == 1 and sp[0]["start"] - mark("N3 submit stop") < 1000, "N3 single stop launched promptly (%s ms)" % (sp[0]["start"] - mark("N3 submit stop") if sp else "-"))
# N4
ps = win("N4")
check(len(ps) == 1 and ps[0]["action"] == "nav-stop" and ps[0]["start"] - mark("N4 submit stop") < 400, "N4 stop launched at once")
# N5
ps = [p for p in win("N5") if p["action"] == "nav-watch"]
check(len(ps) == 1 and ps[0]["beats"] >= 4, "N5 heartbeats reached the CLI over stdin (%s)" % (ps[0]["beats"] if ps else 0))
lines = harness("WATCH lines")
check(lines and int(lines[0].split()[-1]) >= 4, "N5 status lines came back: %s" % lines)
check(len(ps) == 1 and ps[0]["end"] is None, "N5 stop() killed the stream process")
first_beat = [m for _, src, m in ev if src == "CLI" and m.startswith("BEAT") and " n=1 " in m + " "]
check(bool(first_beat) and first_beat[0].endswith("id=100"), "N5 beat sent before the process started was delivered first: %s" % first_beat[:1])
print("RESULT", "FAIL %d" % len(fails) if fails else "ALL PASS")
sys.exit(1 if fails else 0)
