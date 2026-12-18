#!/usr/bin/env python3
"""fp99brd.py - the case table for sw/board/fp99brd.asm, a report of where the
99115A's floating point differs from the 99110A ROM (decision 89): writes sw/board/fp99brd.inc with the 99110A's Macrostore ROM
(docs/macrorom.bin, 512 words) and N cases from fp99rom.py's generator.

Usage: fp99brd.py [N] [seed]      (default 1200 cases, seed 1)
"""
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
sys.path.insert(0, HERE)
from fp99rom import case, NAMES, ROM  # noqa: E402

OUT = os.path.join(REPO, "sw", "board", "fp99brd.inc")


def words(ws, label):
    out = []
    for i in range(0, len(ws), 8):
        out.append("%s\tDATA\t%s" % (label if i == 0 else "",
                                     ",".join(">%04X" % w for w in ws[i:i + 8])))
    return out


def main():
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 1200
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else 1
    rom = open(ROM, "rb").read()
    romw = [(rom[i] << 8) | rom[i + 1] for i in range(0, len(rom), 2)]
    r = random.Random(seed)
    ops = list(NAMES)
    cases = [case(r, r.choice(ops)) for _ in range(n)]
    lines = ["* fp99brd.inc - written by sim/fp99brd.py %d %d; do not edit." % (n, seed),
             "* The 99110A's Macrostore ROM (docs/macrorom.bin), then the cases:",
             "* OP OP2 ST A0 A1 B0 B1 C0 C1 pad (sw/rtl/fp99rom.asm)."]
    lines += words(romw, "ROMIMG")
    lines.append("NCASE\tDATA\t%d" % n)
    flat = [w for c in cases for w in c]
    lines += words(flat, "CASES")
    open(OUT, "w").write("\n".join(lines) + "\n")
    print("%s: %d cases, seed %d" % (OUT, n, seed))


if __name__ == "__main__":
    main()
