#!/usr/bin/env python3
"""m3_rtl.py - milestone M3 (spec §14): boot10a loads uboot from the V6 disk.

Usage: m3_rtl.py [--vvp FILE] [IMAGE]

Runs boot10a on the RTL testbench with a copy of the V6 disk image (default
$V6DISK, else ~/ti990/v6/v6unix.dsk) and checks:
  1. the ROM hands over to uboot at >00A8 as v6-boot-contract.md requires:
     WP >0080, R0 >ABC0, R1 >F800 (controller), R2 >0800 (unit 0),
     R15 >00A8 (load point);
  2. uboot reads the Unix loader (root block 0) and enters it at >8000.
Exit status 0 if both hold.
"""
import os, re, shutil, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
sys.path.insert(0, HERE)
from core_diff import simcmd  # noqa: E402


def run(vvp, rom, disk, stoppc, dump):
    args = simcmd(vvp) + ["+rom=" + rom, "+disk=" + disk, "+stoppc=%04X" % stoppc,
            "+maxcycles=2000000", "+dump=" + dump, "+dumplo=0080", "+dumpwords=16"]
    r = subprocess.run(args, capture_output=True, text=True)
    summary = [l[len("tb_core: "):] for l in r.stdout.splitlines() if l.startswith("tb_core:")]
    regs = {}
    if os.path.exists(dump):
        for line in open(dump):
            a, w = line.split()
            regs[(int(a, 16) - 0x80) // 2] = int(w, 16)
    return "; ".join(summary), regs


def main():
    args = sys.argv[1:]
    vvp = os.path.join(HERE, "build", "tb_core.vvp")
    if "--vvp" in args:
        i = args.index("--vvp")
        vvp = args[i + 1]
        del args[i:i + 2]
    image = args[0] if args else os.environ.get("V6DISK", os.path.expanduser("~/ti990/v6/v6unix.dsk"))
    if not os.path.exists(image):
        print("m3: no V6 disk image at %s (tools/setup-toolchain.sh --v6 builds it)" % image)
        sys.exit(1)
    out = os.path.join(HERE, "build", "m3")
    os.makedirs(out, exist_ok=True)
    disk = os.path.join(out, "m3.dsk")
    rom = os.path.join(REPO, "boot10a", "boot10a.hex")
    ok = True

    shutil.copyfile(image, disk)
    summary, r = run(vvp, rom, disk, 0x00A8, os.path.join(out, "a8.dump"))
    want = {0: 0xABC0, 1: 0xF800, 2: 0x0800, 15: 0x00A8}
    good = "STOPPC" in summary and "WP=0080" in summary and all(r.get(k) == v for k, v in want.items())
    print("m3 hand-off to uboot: %s (R0=%s R1=%s R2=%s R15=%s; %s)" % (
        "PASS" if good else "FAIL",
        *("%04X" % r[k] if k in r else "----" for k in (0, 1, 2, 15)), summary))
    ok &= good

    shutil.copyfile(image, disk)
    summary, r = run(vvp, rom, disk, 0x8000, os.path.join(out, "8000.dump"))
    good = "STOPPC" in summary and re.search(r"PC=800[02]", summary) is not None
    print("m3 uboot enters the Unix loader at >8000: %s (%s)" % ("PASS" if good else "FAIL", summary))
    ok &= good
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
