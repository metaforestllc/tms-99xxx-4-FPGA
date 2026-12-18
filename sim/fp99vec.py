#!/usr/bin/env python3
"""fp99vec.py - vectors for tb_fpu99: AR SR MR DR CRI CRE LR NEGR CR from fp99model.py
(the 99110A ROM as Claude reads it, checked against the ROM by fp99rom.py
--model). One a line: op a b r status (L> A> EQ C OV), hexadecimal.

Usage: fp99vec.py [N per op] [seed]
"""
import random
import sys

import fp99model
from fp99rom import real, KINDS

OPS = [(0, 0x0C40), (1, 0x0CC0), (2, 0x0D00), (3, 0x0D40), (4, 0x0C00), (5, 0x0C04),
       (6, 0x0D80), (7, 0x0C02), (8, 0x0301)]


def main():
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 3000
    r = random.Random(int(sys.argv[2]) if len(sys.argv) > 2 else 1)
    for code, opw in OPS:
        for _ in range(n):
            a = real(r, r.choice(KINDS))
            b = real(r, r.choice(KINDS))
            if code >= 4 and r.random() < 0.5:
                e = r.choice([68, 69, 72, 73, 74, 65, 66, 64])
                f = r.getrandbits(24) | 0x100000
                a = ((r.getrandbits(1) << 15) | (e << 8) | (f >> 16), f & 0xFFFF)
            st = 0
            if code == 8:                   # CR: a the source, b the destination
                out = fp99model.step(opw, 0x05D6, 0, 0, 0, a[0], a[1], b[0], b[1])
                out[0:2] = [0, 0]
            else:
                out = fp99model.step(opw, 0x1000, 0, a[0], a[1], b[0], b[1], 0, 0)
            print("%x %04x%04x %04x%04x %04x%04x %x" % (code, a[0], a[1], b[0], b[1],
                                                        out[0], out[1], out[2] >> 11))


if __name__ == "__main__":
    main()
