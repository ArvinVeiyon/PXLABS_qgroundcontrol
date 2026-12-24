"""Fake pxlabs_cli for the bus harness. Logs START/END with ms timestamps to
$PXF_DIR/events.log and behaves per $PXF_DIR/scenario.json:
  {"<action>[ --fast]": {"delay": s, "exit": n, "out": "text"}, "*": {...}}
A process killed by the bus never writes END (that is how a kill is detected)."""
import json, os, sys, time

d = os.environ["PXF_DIR"]
args = sys.argv[1:]

def log(msg):
    with open(os.path.join(d, "events.log"), "a", encoding="utf-8") as f:
        f.write("%d CLI %s\n" % (int(time.time() * 1000), msg))

action = args[1] if len(args) > 1 else "?"
key = action + (" --fast" if "--fast" in args else "")
log("START pid=%d %s" % (os.getpid(), " ".join(args)))
try:
    with open(os.path.join(d, "scenario.json"), encoding="utf-8") as f:
        sc = json.load(f)
except Exception:
    sc = {}
b = sc.get(key) or sc.get(action) or sc.get("*") or {}
if action == "nav-watch":
    # Heartbeat-gated status stream: one status line per heartbeat line on stdin; EOF ends it.
    n = 0
    for line in sys.stdin:
        n += 1
        log("BEAT pid=%d n=%d id=%s" % (os.getpid(), n, line.strip()))
        print('{"hb":"%s"}' % line.strip(), flush=True)
        print('{"ok":true,"state":"idle","n":%d}' % n, flush=True)
    log("END pid=%d exit=0 %s" % (os.getpid(), action))
    sys.exit(0)
end = time.time() + float(b.get("delay", 0.2))
while time.time() < end:
    time.sleep(0.05)
out = b.get("out", "")
if out:
    print(out, flush=True)
code = int(b.get("exit", 0))
log("END pid=%d exit=%d %s" % (os.getpid(), code, action))
sys.exit(code)
