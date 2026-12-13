#!/usr/bin/env python3
"""mkdisk.py - make a patterned sim990 disk image for the disk tests.

Usage: mkdisk.py MODEL OUT

MODEL is a 288-byte-sector model from sim990's simdsk.h (DS31, DS25, DS50,
DS200, FD1000). The file is the sim990 layout: a 16-byte header (cylinders,
heads, overhead << 8 | sectors per track, sector length; 4 bytes each, MSB
first), then the sectors in (cylinder, head, sector) order. Word i of block
n holds (n & >FF) << 8 | i, so a test can tell every sector apart.
"""
import struct, sys

MODELS = {              # cylinders, heads, sectors/track, overhead
    "DS31":   (203, 2, 24, 0),
    "DS25":   (408, 5, 38, 0),
    "DS50":   (815, 5, 38, 0),
    "DS200":  (815, 19, 38, 0),
    "FD1000": (77, 2, 26, 0),
}


def make(model, out):
    cyls, heads, spt, ovh = MODELS[model]
    with open(out, "wb") as f:
        f.write(struct.pack(">IIII", cyls, heads, (ovh << 8) | spt, 288))
        for n in range(cyls * heads * spt):
            f.write(b"".join(struct.pack(">H", ((n & 0xFF) << 8) | i) for i in range(144)))
            f.write(bytes(ovh))


if __name__ == "__main__":
    make(sys.argv[1], sys.argv[2])
