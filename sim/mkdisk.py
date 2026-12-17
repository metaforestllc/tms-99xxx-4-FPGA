#!/usr/bin/env python3
"""mkdisk.py - make a patterned sim990 disk image for the disk tests.

Usage: mkdisk.py MODEL OUT

MODEL is a 288-byte-sector model from sim990's simdsk.h (DS31, DS25, DS50,
DS200, FD1000), or BLK: a block volume (decision 80) of 2048 512-byte
blocks, sector length 512 in the header (geometry 64 x 1 x 32, which only
gives the size). The file is the sim990 layout: a 16-byte header (cylinders,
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
    "BLK":    (64, 1, 32, 0),
}
SLEN = {"BLK": 512}


def make(model, out):
    cyls, heads, spt, ovh = MODELS[model]
    with open(out, "wb") as f:
        slen = SLEN.get(model, 288)
        f.write(struct.pack(">IIII", cyls, heads, (ovh << 8) | spt, slen))
        for n in range(cyls * heads * spt):
            f.write(b"".join(struct.pack(">H", ((n & 0xFF) << 8) | i) for i in range(slen // 2)))
            f.write(bytes(ovh))


if __name__ == "__main__":
    make(sys.argv[1], sys.argv[2])
