#!/usr/bin/env python3
"""v6smoke - boot V6 Unix under sim990 and run a fixed command set.

Usage: v6smoke.py MODEL ROM CFG [LOG]
Exits 0 if every step's expected output is seen, 1 otherwise.

sim990 is taken from $SIM990 (path to the binary), else from PATH.
The disk image must have a /etc/ttys that enables only the console
(see boot10a/README.md, "Console-only /etc/ttys").
Notes: V6 sh has no printf, so input for ./romans is written with echo.
"""
import os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from simdrv import Sim, Timeout

SIM = os.environ.get("SIM990", "sim990")
model, rom, cfg = sys.argv[1:4]
log = sys.argv[4] if len(sys.argv) > 4 else "/tmp/v6smoke.log"

STEPS = [
    ("ls /",                         r"unix"),
    ("date",                         r"2026"),
    ("cd /home/guest",               None),
    ("cc -o /tmp/hello hello.c",     None),
    ("/tmp/hello",                   r"Hello World!"),
    ("make",                         r"romans"),
    ("echo MMXIV >/tmp/r; echo III >>/tmp/r; ./romans </tmp/r",  r"2014 \+ 3 = 2017"),
    ("ps",                           r"PID|TTY|sh"),
    ("sync",                         None),
]

s = Sim([SIM, "-m", model, "-s", "1m", "-r", rom, "-c", cfg],
        log=log)
ok = True
try:
    for prompt, val in [("Year:", "2026"), ("Month:", "12"), ("Day:", "10"),
                        ("Hour:", "3"), ("Minute:", "0")]:
        s.expect(prompt); s.send(val + "\r")
    s.expect("login:", 120); s.send("root\r")
    s.expect("Password:"); s.send("root\r")
    s.expect("# ", 60)
    for cmd, want in STEPS:
        s.send(cmd + "\r", 0.03)
        try:
            m = s.expect(r"(?s)(.*?)\n# ", 120)
            out = m.group(1)
            good = want is None or re.search(want, out)
            print("%-4s %-28s %s" % ("ok" if good else "BAD", cmd,
                  out.strip().splitlines()[-1][:60] if out.strip() else ""))
            ok &= bool(good)
        except Timeout:
            print("STALL %s" % cmd); ok = False; break
except (Timeout, EOFError) as e:
    print("FAILED during boot/login:", e); ok = False
finally:
    s.close()
sys.exit(0 if ok else 1)
