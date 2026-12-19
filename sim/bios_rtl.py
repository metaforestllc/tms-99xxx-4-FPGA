#!/usr/bin/env python3
"""BIOS tests on tb_core (spec 10.8, 17.22): the BIOS overlay image, the
resident boot ROM (boot10a), the flash model, scripted console input.

Usage: bios_rtl.py [--vl]     (--vl: the Verilator build, build/vl/tb_core)

Scenarios, each a run that ends where boot10a starts (PC >FC02, its LOAD
WP >0080) and is checked there:
  defaults  erased flash, no key: defaults, entry 1 boots the 990/10A
  setup     a key enters setup: delay 1; entry 1 code 5 (reserved: not in any build),
            entry 2 990/12, entry 3 990/10 with a map override; saved to slot
            A, loaded, delay 2, saved to slot B, loaded; slot A viewed
            (decision 97); boot: entry 1 is
            refused, entry 2 boots the /12 (CPU ID >0001 in the error
            register)
  saved     the flash left by "setup", no key: slot B (the newest) is read
            and the /12 boots after the 2 s delay
  x99       entry 1 made a 99115A entry from the boot ROM with MID mode 0
            and no mapper (decisions 73, 74): the list shows it; the BIOS
            copies boot10a to RAM >FC00, and the restart applies code 4 and
            setup value 4 (CPU ID >0003 in the error register, decision 82)
            and enters it there
  x99d      a 99115A entry from the SD card: the boot image of
            sw/board/hello99.asm in sectors 0-1 of the disk; the BIOS loads
            it by DMA and the image prints its line (decision 74); options
            hex 11 (protection, decision 83, and restartable faults,
            decision 85) are listed and applied at the boot
  x99f      the same image from the configuration flash at >3C0000 (offset 0
            of the 64 KB flash model), with mapper field 1 (setup value 2)
  x99m      a 99115A entry from the SD card with MID mode 1: the boot image of
            sw/board/hello99ms.asm, with a Macrostore section the BIOS sends
            through the load port (decision 78); its MID opcode runs there
  x99mf     the same image from the configuration flash
  x99b      x99m from a block volume (decision 80): the image from block 0 on
  x99p      a 99115A entry from a block volume with mapper 1 (decision 81): the
            boot image of sw/board/p610board.asm loads and reads the TIM99610's
            registers and maps through them, as on the board (error register
            >4003: PRIVOP from its own user-mode LIMI)
  x99q      the same with sw/board/protboard.asm: the TIM99610's options
            (decision 83), protection faults, I/D separation and LDI
  x99v      sw/board/middev.asm, the MID development exercise (decision
            87; docs/mid-development.md): CRC16 as a level-2 routine under
            MID mode 0, loaded into Macrostore, LREX, the same words from
            Macrostore under MID mode 1 after LOAD (+nmi_at); then the
            decision 85 options
  x99fp     sw/board/fp99brd.asm, the board check of decision 88: the
            floating point against the 99110A ROM, natively and through the
            ROM in Macrostore (MID mode 1), 1200 cases (sim/fp99brd.py)
  x99n      a 99115A entry from an SD card with no boot image: refused,
            nothing else to boot
Scenarios that don't reach boot10a give their own end (stop kind, PC, WP;
None: any).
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
sys.path.insert(0, os.path.join(REPO, "tools"))
import bootimg                  # noqa: E402


def build():
    os.makedirs(OUT, exist_ok=True)
    src = os.path.join(REPO, "bios", "bios.asm")
    obj = os.path.join(OUT, "bios.obj")
    subprocess.run([ASM990, "-m", "10A", "-I", os.path.join(REPO, "bios"),
                    "-l", os.path.join(OUT, "bios.lst"), "-o", obj, src],
                   check=True, stdout=subprocess.DEVNULL)
    subprocess.run([sys.executable, os.path.join(REPO, "bios", "mkbios.py"), obj,
                    os.path.join(OUT, "bios.hex")], check=True, stdout=subprocess.DEVNULL)
    # the 99115A boot images: assembled, then made by tools/bootimg.py (the
    # header's length in words, plus the Macrostore section's, checked as the
    # BIOS checks them)
    for name in ("hello99", "hello99ms", "p610board", "protboard", "middev", "fp99brd"):
        src = os.path.join(REPO, "sw", "board", name + ".asm")
        obj = os.path.join(OUT, name + ".obj")
        subprocess.run([ASM990, "-m", "12", "-I", os.path.dirname(src),
                        "-l", os.path.join(OUT, name + ".lst"), "-o", obj, src],
                       check=True, stdout=subprocess.DEVNULL)
        if bootimg.main(["make", obj, os.path.join(OUT, name + ".img")]):
            sys.exit(f"bootimg make {name} failed")


def disk_with(path, image, model="DS31"):
    """A disk image of MODEL (sim/mkdisk.py; BLK: a block volume, decision 80)
    with IMAGE from sector or block 0 on, put there by tools/bootimg.py."""
    import mkdisk
    mkdisk.make(model, path)
    if image:
        open(path + ".img", "wb").write(image)
        if bootimg.main(["disk", path + ".img", path, "--into"]):
            sys.exit("bootimg disk failed")


SCEN = {
    "defaults": dict(
        conin=b"", flash=None,
        want=["TMS99105A BIOS 0.4", "Copyright 2026 Metaforest", "Core ID >3C1C",
              "Personalities: 990/10A  990/12   990/10   99115A",
              "Slots in the flash:   A empty   B empty",
              "Boot delay: 5 s", " 1   990/10A     SD card       standard", " 2   (empty: boots nothing)", "Any key for setup ...",
              "Boot 1: 990/10A  from the SD card"],
        err="0002"),
    # decision 97: S and L name the slot; V shows one without loading it
    "setup": dict(
        conin=b" D\r1\r" + b"1\r5\r\r\r" + b"2\r1\r1\r\r" + b"3\r2\r1\r1\r0\r2\r8\r\r"
              + b"S\rA\rL\rA\rD\r2\rS\rB\rL\rB\rV\rA\rB\r2\r", flash=None,
        want=["Any key for setup", "SETUP", "Boot delay, 0-9 seconds [5]: 1",
              " 1   code 5      SD card       standard", " 2   990/12      SD card       standard", " 3   990/10      SD card       custom >0D85",
              "Save the settings shown to slot A or B (Return: cancel): A",
              "Saved to slot A (save 1). Power-up uses it from now on.",
              "Load slot A or B into the settings shown (Return: cancel): A",
              "Slots in the flash:   A (save 1) used at power-up   B empty",
              "Shown below: slot A (save 1)", "Boot delay: 1 s",
              "Boot delay, 0-9 seconds [1]: 2",
              "Shown below: slot A (save 1), changed and not saved",
              "Saved to slot B (save 2). Power-up uses it from now on.",
              "Slots in the flash:   A (save 1)   B (save 2) used at power-up",
              "Shown below: slot B (save 2)", "Boot delay: 2 s",
              "View slot A or B (Return: cancel): A",
              "Slot A (save 1) (L loads it, to change or boot it):", "Boot delay: 1 s",
              "Boot which entry, 1-4 (Return: the first that can boot): 2",
              "Boot 2: 990/12   from the SD card"],
        absent=["Boot 1:", "Save failed"], err="0001"),
    # a bare return stops the countdown and shows the whole page again; so
    # does one at the setup prompt (for a terminal opened late)
    "page": dict(
        conin=b"\r\rB\r\r", flash=None,
        want=["Any key for setup", "TMS99105A BIOS 0.4", "Copyright 2026 Metaforest",
              "Core ID >3C1C", "Personalities: 990/10A  990/12   990/10   99115A", "SETUP",
              " 1   990/10A     SD card       standard", "Command, then Return: ",
              "TMS99105A BIOS 0.4", "Copyright 2026 Metaforest", "SETUP",
              " 1   990/10A     SD card       standard", "Command, then Return: B",
              "Boot 1: 990/10A  from the SD card"],
        err="0002"),
    "x99": dict(
        conin=b" 1\r4\r3\r\r0\r2\r\rB\r\r", flash=None,
        want=["Any key for setup", "SETUP", "Boot from [1]: 3", "MID opcodes [0]: 0",
              "Mapper [0]: 2", "Now on: none",
              " 1   99115A      boot ROM      standard", "      MID opcodes: trap; mapper: none; options: none",
              "Boot 1: 99115A   from the boot ROM"],
        err="0003", s99=(4, 4)),
    "x99d": dict(
        conin=b" 1\r4\r1\r\r0\r0\r15\rB\r\r", flash=None, disk="hello99",
        want=[" 1   99115A      SD card       standard", "      MID opcodes: trap; mapper: 990/10A; options: 1 5",
              "Boot 1: 99115A   from the SD card", "Hello from the 99115A boot image"],
        err="0003", s99=(4, 0), opts=17, end=("IDLE", None, "3000")),
    "x99f": dict(
        conin=b" 1\r4\r2\r\r0\r1\r\rB\r\r", flash=None, flashimg=True,
        want=[" 1   99115A      flash image   standard", "mapper: TIM99610; options: none", "Boot 1: 99115A   from the flash image",
              "Hello from the 99115A boot image"],
        err="0003", s99=(4, 2), end=("IDLE", None, "3000")),
    "x99m": dict(
        conin=b" 1\r4\r1\r\r1\r0\r\rB\r\r", flash=None, disk="hello99ms", image="hello99ms",
        want=[" 1   99115A      SD card       standard", "MID opcodes: Macrostore; mapper: 990/10A", "Boot 1: 99115A   from the SD card",
              "Macrostore OK"],
        err="0003", s99=(4, 1), end=("IDLE", None, "3000")),
    "x99mf": dict(
        conin=b" 1\r4\r2\r\r1\r0\r\rB\r\r", flash=None, flashimg=True, image="hello99ms",
        want=[" 1   99115A      flash image   standard", "MID opcodes: Macrostore; mapper: 990/10A", "Boot 1: 99115A   from the flash image",
              "Macrostore OK"],
        err="0003", s99=(4, 1), end=("IDLE", None, "3000")),
    "x99b": dict(
        conin=b" 1\r4\r1\r\r1\r0\r\rB\r\r", flash=None, disk="hello99ms", image="hello99ms", model="BLK",
        want=[" 1   99115A      SD card       standard", "MID opcodes: Macrostore; mapper: 990/10A", "Boot 1: 99115A   from the SD card",
              "Macrostore OK"],
        err="0003", s99=(4, 1), end=("IDLE", None, "3000")),
    "x99p": dict(
        conin=b" 1\r4\r1\r\r0\r1\r\rB\r\r", flash=None, disk="p610board", image="p610board", model="BLK",
        want=[" 1   99115A      SD card       standard", "MID opcodes: trap; mapper: TIM99610", "Boot 1: 99115A   from the SD card",
              "TIM99610: 0000 0013 0013 1111 CAFE 2222 CAFE 8182 5555 OK"],
        err="4003", s99=(4, 2), end=("IDLE", None, "2E20")),
    "x99q": dict(
        conin=b" 1\r4\r1\r\r0\r1\r\rB\r\r", flash=None, disk="protboard", image="protboard", model="BLK",
        want=[" 1   99115A      SD card       standard", "MID opcodes: trap; mapper: TIM99610", "Boot 1: 99115A   from the SD card",
              "TIM99610 options:", "0005 0014 1200 8005 4006 0803", "5555 5555 OK"],
        err="0003", s99=(4, 2), end=("IDLE", None, "2E00")),
    "x99v": dict(
        conin=b" 1\r4\r1\r\r0\r1\r\rB\r\r", flash=None, disk="middev", image="middev", model="BLK",
        want=[" 1   99115A      SD card       standard", "MID opcodes: trap; mapper: TIM99610", "Boot 1: 99115A   from the SD card",
              "MID development exercise, pass 1: MID mode 0", "pass 2: MID mode 1",
              "29B1 ok   CRC16, MID mode 1 (Macrostore)", "5555 ok   mapped supervisor", "OK"],
        err="0003", s99=(4, 3), opts=17, end=("IDLE", None, "0300"), plus=["+nmi_at=9000000"]),
    "x99fp": dict(
        conin=b" 1\r4\r1\r\r1\r2\r\rB\r\r", flash=None, disk="fp99brd", image="fp99brd", model="BLK",
        want=[" 1   99115A      SD card       standard", "MID opcodes: Macrostore; mapper: none", "Boot 1: 99115A   from the SD card",
              "Floating point against the 99110A ROM", "cases 04B0  differ 0000", "OK"],
        err="0003", s99=(4, 5), end=("IDLE", None, "0300")),
    # decision 93: a backspace erases, a wrong answer prints '?' and asks again
    "keys": dict(
        conin=b" 1\r9\rx\x084\r1\rG\r3\r16\r12\r\r\r\r6\r05\r\rQ\rB\r\r", flash=None, disk="plain",
        stopstr="Nothing to boot",
        want=["Personality [0]: 9", "?", "Personality [0]: x\x08 \x084",
              "standard for 99115A", " 1 console            9902 at CRU >1700   9902 at CRU >1700",
              " 2 console level      8                   8",
              " 3 disk level         13                  13",
              " 4 line clock level   5                   5",
              "Change which, 1-5 (Return: done): G", "?", "Change which, 1-5 (Return: done): 3",
              "Interrupt level, 0-15 [13]: 16", "?", "Interrupt level, 0-15 [13]: 12",
              " 3 disk level         12                  13",
              "Options on, as numerals (15 for 1 and 5; 0 none; Return keeps): 6", "?",
              "Options on, as numerals (15 for 1 and 5; 0 none; Return keeps): 05", "?",
              " 1   99115A      SD card       custom >0C85", "Command, then Return: Q", "?",
              "Boot 1: 99115A   from the SD card", "Nothing to boot"],
        err=None, end=("STOPSTR", None, None)),
    "x99n": dict(
        conin=b" 1\r4\r1\r\r0\r0\r\rB\r\r", flash=None, disk="plain", stopstr="Nothing to boot",
        want=["Boot 1: 99115A   from the SD card", "   no boot image", "Nothing to boot"],
        err=None, end=("STOPSTR", None, None)),
    "saved": dict(
        conin=b"", flash="setup",
        want=["Slots in the flash:   A (save 1)   B (save 2) used at power-up", "Boot delay: 2 s",
              " 1   code 5      SD card       standard", " 3   990/10      SD card       custom >0D85", "Any key for setup ..",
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
    img = open(os.path.join(OUT, sc.get("image", "hello99") + ".img"), "rb").read()
    if sc.get("flashimg"):
        f = os.path.join(d, "flashin.hex")
        open(f, "w").write("@0000\n" + "".join("%02X\n" % b for b in img))
        args.append("+flash=" + f)
    if sc.get("disk"):
        f = os.path.join(d, "disk.dsk")
        disk_with(f, img if sc["disk"] != "plain" else None, sc.get("model", "DS31"))
        args.append("+disk=" + f)
    args += sc.get("plus", [])
    if sc.get("stopstr"):
        args.append("+stopstr=" + sc["stopstr"])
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
    for w in sc.get("absent", []):
        if w in text:
            bad.append("unexpected %r" % w)
    m = re.search(r"tb_core: \d+ instructions, \d+ cycles, +(\S+), PC=(\w+) WP=(\w+) .* err=(\w+)", log)
    if not m:
        bad.append("no end line")
    else:
        stop, pc, wp, err = [g.upper() for g in m.groups()]
        end = sc.get("end", ("STOPPC", "FC02", "0080"))
        if any(e is not None and e != g for e, g in zip(end, (stop, pc, wp))):
            bad.append("ended %s PC=%s WP=%s, want %s" % (stop, pc, wp, end))
        if sc["err"] is not None and err != sc["err"]:
            bad.append("error register %s, want %s (CPU ID)" % (err, sc["err"]))
    if "s99" in sc:
        m = re.search(r"tb_core: personality (\d+), 99115A setup (\d+)", log)
        got = (int(m.group(1)), int(m.group(2))) if m else None
        if got != sc["s99"]:
            bad.append("personality and setup %s, want %s" % (got, sc["s99"]))
    m = re.search(r"99115A setup \d+, options (\d+)", log)
    got = int(m.group(1)) if m else None
    if got != sc.get("opts", 0) and "s99" in sc:
        bad.append("mapper options %s, want %s" % (got, sc.get("opts", 0)))
    if "flash protocol violations" in log:
        bad.append("flash protocol violations")
    return name, bad


def main():
    vl = "--vl" in sys.argv[1:]
    sim = os.path.join(HERE, "build", "vl", "tb_core") if vl else os.path.join(HERE, "build", "tb_core.vvp")
    only = [a for a in sys.argv[1:] if not a.startswith("--")]   # scenarios named: only those
    build()
    names = only or ["defaults", "setup", "page", "x99", "x99d", "x99f", "x99m", "x99mf", "x99b",
                     "x99p", "x99q", "x99v", "x99fp", "x99n", "keys"]
    with ThreadPoolExecutor(7) as ex:
        res = list(ex.map(lambda n: run(n, sim), names))
    if not only:
        res.append(run("saved", sim))              # needs setup's flash
    fails = 0
    for name, bad in res:
        print("bios %s: %s" % (name, "PASS" if not bad else "FAIL: " + "; ".join(bad)))
        fails += bool(bad)
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
