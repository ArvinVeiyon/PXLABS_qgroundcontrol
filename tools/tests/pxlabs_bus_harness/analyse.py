"""Analyse bus-harness events.log: per-scenario ordering / single-Stop / latency / recovery checks."""
import json, re, sys

ev = []
for line in open(sys.argv[1], encoding="utf-8"):
    p = line.rstrip("\n").split(" ", 2)
    if len(p) == 3:
        ev.append((int(p[0]), p[1], p[2]))
t0 = ev[0][0] if ev else 0
msgs = [m for _, src, m in ev if src == "HARNESS"]

procs = {}
for t, src, msg in ev:
    if src != "CLI":
        continue
    m = re.match(r"START pid=(\d+) (.*)", msg)
    if m:
        a = m.group(2).split()
        procs[m.group(1)] = {"start": t, "end": None, "exit": None, "action": a[1] if len(a) > 1 else "?", "args": m.group(2)}
    m = re.match(r"END pid=(\d+) exit=(-?\d+)", msg)
    if m and m.group(1) in procs:
        procs[m.group(1)]["end"] = t; procs[m.group(1)]["exit"] = int(m.group(2))

def mark(name):
    for t, src, msg in ev:
        if src == "HARNESS" and msg == "MARK " + name:
            return t
    raise SystemExit("missing mark: " + name)

def state(tag):
    for t, src, msg in ev:
        if src == "HARNESS" and msg.startswith("STATE " + tag + " {"):
            return json.loads(msg[len("STATE " + tag + " "):])
    raise SystemExit("missing state: " + tag)

def window(s):
    a, b = mark(s + " begin"), mark(s + " end")
    return [p for p in procs.values() if a <= p["start"] <= b]

def first(ps, action):
    xs = sorted((p for p in ps if p["action"] == action), key=lambda p: p["start"])
    return xs[0] if xs else None

def rel(t): return "%.3f" % ((t - t0) / 1000.0) if t else "—"

results = []
def check(sc, name, ok, detail=""):
    results.append((sc, name, bool(ok), detail))

CAM = "front-switch"
# S1
w = window("S1"); st, sp, cam = first(w, "map-record-start"), first(w, "map-record-stop"), first(w, CAM)
stops = [p for p in w if p["action"] == "map-record-stop"]
check("S1", "launch order start → stop → camera", st and sp and cam and st["start"] < sp["start"] < cam["start"],
      "start %s, stop %s, camera %s" % (rel(st and st["start"]), rel(sp and sp["start"]), rel(cam and cam["start"])))
check("S1", "exactly one Stop", len(stops) == 1, "%d" % len(stops))
check("S1", "Stop launched after Start finished", sp and st and st["end"] and sp["start"] >= st["end"],
      "Start end→Stop launch %d ms" % ((sp["start"] - st["end"]) if sp and st and st["end"] else -1))
check("S1", "Stop submitted during Start (not after)", st and mark("S1 submit stop") < (st["end"] or 0),
      "submit %s, Start end %s" % (rel(mark("S1 submit stop")), rel(st and st["end"])))
# S2
w = window("S2"); ls, st, sp = first(w, "map-list"), first(w, "map-record-start"), first(w, "map-record-stop")
stops = [p for p in w if p["action"] == "map-record-stop"]
check("S2", "order list → start → stop", ls and st and sp and ls["start"] < st["start"] < sp["start"],
      "list %s, start %s, stop %s" % (rel(ls and ls["start"]), rel(st and st["start"]), rel(sp and sp["start"])))
check("S2", "List not killed (Start queued ahead of Stop)", ls and ls["exit"] == 0, "list exit %s" % (ls and ls["exit"]))
check("S2", "Start and Stop were submitted while List was running", ls and ls["end"] and mark("S2 submit start") < ls["end"] and mark("S2 submit stop") < ls["end"],
      "submits %s / %s, list end %s" % (rel(mark("S2 submit start")), rel(mark("S2 submit stop")), rel(ls and ls["end"])))
check("S2", "exactly one Stop, after Start finished", len(stops) == 1 and st["end"] and sp["start"] >= st["end"],
      "%d stop(s); Start end→Stop launch %d ms" % (len(stops), (sp["start"] - st["end"]) if sp and st and st["end"] else -1))
# S3
w = window("S3"); sub = mark("S3 submit stop"); sp = first(w, "map-record-stop")
killed = [p for p in w if p["action"] == "map-record-status" and p["start"] < sub and p["end"] is None]
stops = [p for p in w if p["action"] == "map-record-stop"]
check("S3", "running status read killed by Stop", len(killed) >= 1, "%d killed read(s)" % len(killed))
check("S3", "Stop launched promptly (submit→CLI start incl. Python startup)", sp and 0 <= sp["start"] - sub < 1500,
      "%d ms" % ((sp["start"] - sub) if sp else -1))
check("S3", "exactly one Stop", len(stops) == 1, "%d" % len(stops))
# S4
a, b = state("S4a after lost start"), state("S4a after status")
check("S4a", "lost Start reply → unknown, may be recording, Stop offered",
      a["recState"] == "unknown" and a["maybeRecording"] and a["canStop"], json.dumps(a))
check("S4a", "status then confirms recording", b["recState"] == "recording", b["recState"])
a, b = state("S4b after lost stop"), state("S4b after status")
check("S4b", "lost Stop reply → unknown, Stop offered again", a["recState"] == "unknown" and a["canStop"], json.dumps(a))
check("S4b", "status then confirms idle", b["recState"] == "idle", b["recState"])
c = state("S4c after lost start")
w = window("S4c"); st = first(w, "map-record-start")
okst = [p for p in w if p["action"] == "map-record-status" and p["exit"] == 0 and st and st["end"] and p["start"] > st["end"]]
check("S4c", "Start reply was lost (exit 4) and a later status succeeded", st and st["exit"] == 4 and len(okst) >= 1,
      "start exit %s, %d ok status after" % (st and st["exit"], len(okst)))
check("S4c", "lost Start reply, link back → re-check shows recording", c["recState"] == "recording" and c["canStop"], json.dumps(c))
check("S4c", "stale 'not reachable' error cleared once settled", "not reachable" not in c["feedback"], c["feedback"] or "(none)")
# S5
w = window("S5"); sub = mark("S5 submit stop"); mg, sp = first(w, "map-get"), first(w, "map-record-stop")
check("S5", "Stop launched while export still running", mg and sp and mg["start"] < sp["start"] and (mg["end"] is None or sp["start"] < mg["end"]),
      "export %s→%s, stop %s" % (rel(mg and mg["start"]), rel(mg and mg["end"]), rel(sp and sp["start"])))
check("S5", "Stop finished before export ended", sp and sp["end"] and mg and mg["end"] and sp["end"] < mg["end"],
      "stop end %s, export end %s" % (rel(sp and sp["end"]), rel(mg and mg["end"])))
check("S5", "recording was seen during the export", state("S5 recording seen")["recState"] == "recording", state("S5 recording seen")["recState"])
check("S5", "Stop succeeded (exit 0)", sp and sp["exit"] == 0, "stop exit %s" % (sp and sp["exit"]))
check("S5", "Stop latency submit→CLI start", sp and 0 <= sp["start"] - sub < 1500, "%d ms" % ((sp["start"] - sub) if sp else -1))
check("S5", "recording saved (idle after Stop)", state("S5 after stop")["recState"] == "idle", state("S5 after stop")["recState"])
# S6
w = window("S6"); mg = first(w, "map-get"); a, b = state("S6 after watchdog"), state("S6 recovered")
check("S6", "hung export stopped by watchdog", not a["mapLoading"] and "too long" in a["feedback"], json.dumps(a))
check("S6", "export process killed (no END although trace ran past its 20 s delay)", mg and mg["end"] is None and mark("S6 end") - mg["start"] > 21000,
      "map-get end %s, trace ran %d ms" % (rel(mg and mg["end"]), (mark("S6 end") - mg["start"]) if mg else -1))
check("S6", "controls recover (Start enabled after fresh status)", b["canStart"], json.dumps(b))
# S7
w = window("S7"); bs, cam = first(w, "map-build-status"), first(w, CAM)
gap = (cam["start"] - bs["start"]) if bs and cam else -1
check("S7", "hung build-status killed by bus watchdog (no END past its 35 s delay)", bs and bs["end"] is None and mark("S7 end") - bs["start"] > 36000,
      "end %s, trace ran %d ms" % (rel(bs and bs["end"]), (mark("S7 end") - bs["start"]) if bs else -1))
check("S7", "queued camera ran after watchdog (~25 s)", cam and 24000 <= gap <= 28000 and cam["exit"] == 0, "%d ms after build-status start" % gap)

check("ALL", "driver reached DONE without exceptions", "MARK DONE" in msgs and not any(m.startswith("MARK EXCEPTION") for m in msgs), "")
w = max(len(r[1]) for r in results)
fails = 0
for sc, name, ok, detail in results:
    fails += not ok
    print("%-4s %-5s %-*s  %s" % (sc, "PASS" if ok else "FAIL", w, name, detail))
print("\n%d checks, %d failed" % (len(results), fails))
sys.exit(1 if fails else 0)
