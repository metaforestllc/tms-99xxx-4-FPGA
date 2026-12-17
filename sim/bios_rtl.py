#!/usr/bin/env python3
"""BIOS tests on tb_core (spec 10.8, 17.22): the BIOS overlay image, the
resident boot ROM (boot10a), the flash model, scripted console input.

Usage: bios_rtl.py [--vl]     (--vl: the Verilator build, build/vl/tb_core)

Scenarios, each a run that ends where boot10a starts (PC >FC02, its LOAD
WP >0080) and is checked there:
  defaults  erased flash, no key: defaults, entry 1 boots the 990/10A
  setup     a key enters setup: delay 1; entry 1 code 5 (reserved: not in any build),
            entry 2 990/12, entry 3 990/10 with a map override; saved twice
            (copies A then B), loaded back after each; boot: entry 1 is
            refused, entry 2 boots the /12 (CPU ID >0001 in the error
            register)
  saved     the flash left by "setup", no key: copy B is read and the /12
            boots after the 1 s delay
  x99       entry 1 made a 99115A entry with MID mode 0 and no mapper
            (decision 73): the list shows it, the boot applies code 4 and
            setup value 4 (CPU ID none: error register 0)
Console text is checked as a list of strings that must appear in order.
The model's protocol violations must be 0. Prints PASS or FAIL per run.
"""
import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
OUT = os.path.join(HERE, "build", "bios")
ASM990 = os.environ.get("ASM990", "asm990")


def build():
    os.makedirs(OUT, exist_ok=True)
    src = os.path.join(REPO, "bios", "bios.asm")
    obj = os.path.join(OUT, "bios.obj")
    subprocess.run([ASM990, "-m", "10A", "-I", os.path.join(REPO, "bios"),
                    "-l", os.path.join(OUT, "bios.lst"), "-o", obj, src],
                   check=True, stdout=subprocess.DEVNULL)
    subprocess.run([sys.executable, os.path.join(REPO, "bios", "mkbios.py"), obj,
                    os.path.join(OUT, "bios.hex")], check=True, stdout=subprocess.DEVNULL)


SCEN = {
    "defaults": dict(
        conin=b"", flash=None,
        want=["TMS99105A BIOS 0.1", "Copyright 2026 Metaforest", "Core ID >3C1C",
              "Personalities: 990/10A  990/12   990/10   99115A", "Settings: none saved, defaults",
              " delay 3 s", " 1: 990/10A  from SD card", " 2: -", "Any key for setup ...",
              "Boot 1: 990/10A  from the SD card"],
        err="0002"),
    "setup": dict(
        conin=b" D1" + b"15\r\r" + b"211\r" + b"3210D85\r" + b"SLSLB", flash=None,
        want=["Any key for setup", "SETUP", "Boot delay, seconds (0-9): 1",
              " 1: code 5   from SD card", " 2: 990/12   from SD card",
              " 3: 990/10   from SD card, map >0D85",
              "Saved to copy A", "Settings: A, sequence >0001", " delay 1 s",
              "Saved to copy B", "Settings: B, sequence >0002",
              "Boot 1: code 5   - not in this build", "Boot 2: 990/12   from the SD card"],
        err="0001"),
    # a bare return stops the countdown and shows the whole page again; so
    # does one at the setup prompt (for a terminal opened late)
    "page": dict(
        conin=b"\r\rB", flash=None,
        want=["Any key for setup", "TMS99105A BIOS 0.1", "Copyright 2026 Metaforest",
              "Core ID >3C1C", "Personalities: 990/10A  990/12   990/10   99115A", "SETUP",
              " 1: 990/10A  from SD card", "B boot, CR page: ",
              "TMS99105A BIOS 0.1", "Copyright 2026 Metaforest", "SETUP",
              " 1: 990/10A  from SD card", "B boot, CR page: B",
              "Boot 1: 990/10A  from the SD card"],
        err="0002"),
    "x99": dict(
        conin=b" 14\r\r02B", flash=None,
        want=["Any key for setup", "SETUP", "MID (0 trap, 1 Macrostore first; CR keeps): 0",
              "Mapper (0 10A, 1 99000-style, 2 none; CR keeps): 2",
              " 1: 99115A   from SD card, MID 0, mapper 2",
              "Boot 1: 99115A   from the SD card"],
        err="0000", s99=(4, 4)),
    "saved": dict(
        conin=b"", flash="setup",
        want=["Settings: B, sequence >0002", " delay 1 s", " 1: code 5   from SD card",
              " 3: 990/10   from SD card, map >0D85", "Any key for setup .",
              "Boot 1: code 5   - not in this build", "Boot 2: 990/12   from the SD card"],
        err="0001"),
}


def run(name, sim):
    sc = SCEN[name]
    d = os.path.join(OUT, name)
    os.makedirs(d, exist_ok=True)
    conin = os.path.join(d, "conin.bin")
    conout = os.path.join(d, "conout.txt")
    open(conin, "wb").write(sc["conin"])
    args = [sim, "+bios=" + os.path.join(OUT, "bios.hex"),
            "+rom=" + os.path.join(REPO, "boot10a", "boot10a.hex"),
            "+conout=" + conout, "+conin=" + conin, "+conin_at=150000",
            "+flashout=" + os.path.join(d, "flash.hex"),
            "+maxcycles=12000000", "+stoppc=FC00"]
    if sc["flash"]:
        args.append("+flash=" + os.path.join(OUT, sc["flash"], "flash.hex"))
    if sim.endswith(".vvp"):
        args = ["vvp", "-n"] + args
    r = subprocess.run(args, capture_output=True, text=True)
    log = r.stdout + r.stderr
    open(os.path.join(d, "run.log"), "w").write(log)
    text = open(conout, "rb").read().decode("latin-1").replace("\r", "")
    bad = []
    pos = 0
    for w in sc["want"]:
        i = text.find(w, pos)
        if i < 0:
            bad.append("missing %r" % w)
            break
        pos = i + len(w)
    m = re.search(r"tb_core: \d+ instructions, \d+ cycles, +(\S+), PC=(\w+) WP=(\w+) .* err=(\w+)", log)
    if not m:
        bad.append("no end line")
    else:
        stop, pc, wp, err = [g.upper() for g in m.groups()]
        if (stop, pc, wp) != ("STOPPC", "FC02", "0080"):
            bad.append("ended %s PC=%s WP=%s, not in boot10a" % (stop, pc, wp))
        if err != sc["err"]:
            bad.append("error register %s, want %s (CPU ID)" % (err, sc["err"]))
    if "s99" in sc:
        m = re.search(r"tb_core: personality (\d+), 99115A setup (\d+)", log)
        got = (int(m.group(1)), int(m.group(2))) if m else None
        if got != sc["s99"]:
            bad.append("personality and setup %s, want %s" % (got, sc["s99"]))
    if "flash protocol violations" in log:
        bad.append("flash protocol violations")
    return name, bad


def main():
    vl = "--vl" in sys.argv[1:]
    sim = os.path.join(HERE, "build", "vl", "tb_core") if vl else os.path.join(HERE, "build", "tb_core.vvp")
    build()
    with ThreadPoolExecutor(4) as ex:
        res = list(ex.map(lambda n: run(n, sim), ["defaults", "setup", "page", "x99"]))
    res.append(run("saved", sim))                  # needs setup's flash
    fails = 0
    for name, bad in res:
        print("bios %s: %s" % (name, "PASS" if not bad else "FAIL: " + "; ".join(bad)))
        fails += bool(bad)
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
