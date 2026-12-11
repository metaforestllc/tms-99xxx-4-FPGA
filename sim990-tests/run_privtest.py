#!/usr/bin/env python3
"""Run privtest.rom under sim990 and dump the result table.

Usage: run_privtest.py MODEL CFG ROM
  10A: cfg  "a c2 >1700 8 TTY" / "a d0 >F800 13 <any.dsk>" / "br d0"
  10, 12: same but "a ce >0 6 TTY" as the console; 12 needs the 8 KB padded ROM.
sim990 is taken from $SIM990 (path to the binary), else from PATH.
"""
import os, sys, time
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                "..", "boot10a", "tools"))
from simdrv import Sim
SIM = os.environ.get("SIM990", "sim990")
model, cfg, rom = sys.argv[1:4]
s = Sim([SIM, "-m", model, "-s", "1m", "-r", rom, "-c", cfg], log="priv.log")
time.sleep(3)
s.interrupt(); time.sleep(0.5); s.drain()
s.send("d >1F0\r"); time.sleep(0.5); print(s.drain())
s.send("d >200 48\r"); time.sleep(0.5); print(s.drain())
s.close()
