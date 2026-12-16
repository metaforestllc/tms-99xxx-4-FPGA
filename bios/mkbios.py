#!/usr/bin/env python3
"""Make the BIOS overlay image (spec 10.8) from asm990's object file.

Usage: mkbios.py bios.obj bios.hex

The overlay ROM holds logical >E000->F7FF (words >000->BFF) and >FC00->FFFF
(words >C00->DFF); >F800->FBFF is the TPCS device window and must stay
empty. Output: $readmemh, one word per line, 3584 lines. Prints the space
used in each part.
"""
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))


def main():
    obj, out = sys.argv[1], sys.argv[2]
    raw = out + ".raw"
    subprocess.run([sys.executable, os.path.join(HERE, "..", "boot10a", "obj2rom.py"),
                    obj, raw, "0xE000", "0x2000"], check=True)
    img = open(raw, "rb").read()
    os.remove(raw)
    if any(img[0x1800:0x1C00]):
        sys.exit("mkbios: code or data in >F800->FBFF (the device window)")
    low, top = img[0:0x1800], img[0x1C00:0x2000]
    used_lo = len(low.rstrip(b"\0"))
    used_hi = len(top[:0x3FC].rstrip(b"\0"))
    with open(out, "w") as f:
        for part in (low, top):
            for i in range(0, len(part), 2):
                f.write("%02X%02X\n" % (part[i], part[i + 1]))
    print("mkbios: >E000 part %d of 6144 bytes, >FC00 part %d of 1020 bytes" % (used_lo, used_hi))


if __name__ == "__main__":
    main()
