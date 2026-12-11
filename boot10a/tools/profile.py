#!/usr/bin/env python3
# Diagnostic used to find the "shell stalls" cause (see boot10a/README.md).
# Boot V6, run commands until the shell stalls, then sample PC/WP/ST
# repeatedly (SIGINT, read registers, `g`) and attribute kernel-mode samples
# to symbols from an nm99 map. Usage: profile.py MODEL ROM CFG MAPFILE [N]
# sim990 is taken from $SIM990 (path to the binary), else from PATH.
import os, sys, time, re, bisect, collections
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from simdrv import Sim, Timeout

SIM = os.environ.get("SIM990", "sim990")
model, rom, cfg, mapfile = sys.argv[1:5]
nsamp = int(sys.argv[5]) if len(sys.argv) > 5 else 60

syms = []
for line in open(mapfile):
    p = line.split()
    if len(p) == 3 and p[1] in "TtDdBb":
        syms.append((int(p[0], 16), p[2]))
syms.sort()
addrs = [a for a, _ in syms]
def sym(pc):
    i = bisect.bisect_right(addrs, pc) - 1
    return "%s+%X" % (syms[i][1], pc - syms[i][0]) if i >= 0 else "?"

s = Sim([SIM, "-m", model, "-s", "1m", "-r", rom, "-c", cfg],
        log="/tmp/profile.log")
try:
    for prompt, val in [("Year:", "2026"), ("Month:", "12"), ("Day:", "10"),
                        ("Hour:", "3"), ("Minute:", "0")]:
        s.expect(prompt); s.send(val + "\r")
    s.expect("login:", 120); s.send("root\r")
    s.expect("Password:"); s.send("root\r")
    s.expect("# ", 60)
    stalled = None
    for cmd in ["ls /", "date", "echo three"]:
        s.send(cmd + "\r", 0.05)
        try:
            s.expect("# ", 20); print("ok:", cmd)
        except Timeout:
            stalled = cmd; print("STALL after:", cmd); break
    if not stalled:
        print("no stall"); sys.exit(0)
    hist = collections.Counter(); callers = collections.Counter(); user = 0
    for k in range(nsamp):
        s.interrupt(); time.sleep(0.3)
        out = s.drain(quiet=0.2, limit=2)
        m = re.search(r"PC (\w+)\s+WP (\w+)\s+ST (\w+)", out)
        if m:
            pc, wp, st = (int(x, 16) for x in m.groups())
            if st & 0x0100:          # ST7 = 1: user mode
                user += 1
            else:
                name = re.sub(r"\+\w+$", "", sym(pc))
                hist[name] += 1
                r = dict(re.findall(r"R(\d\d) (\w{4})", out))
                if name in ("_copyimg", "_clearim") and "11" in r:
                    callers[name + " <- " + sym(int(r["11"], 16))] += 1
        s.send("g\r"); time.sleep(0.15); s.drain(quiet=0.05, limit=0.3)
    print("user-mode samples:", user)
    for name, n in hist.most_common(20):
        print("%4d  %s" % (n, name))
    print("callers (R11):")
    for name, n in callers.most_common(10):
        print("%4d  %s" % (n, name))
finally:
    s.close()
