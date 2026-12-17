#!/usr/bin/env python3
"""sdimg.py - put a sim990 disk image on a raw SD card, and get it back.

Card layout (rtl1-core-spec.md section 11.2; decisions 52 and 53):

  card block BASE        volume header: "TI990DSK", then sim990's 16-byte
                         image header (cylinders, heads, overhead << 8 |
                         sectors per track, sector length; 4 bytes each,
                         MSB first), then zeros to byte 511
  card block BASE+1+n    990 sector n in bytes 0-287, zeros in 288-511;
                         on a block volume (sector length 512, decision
                         80), block n in all 512 bytes

Sector n is the n-th sector of the sim990 image file, which stores them in
(cylinder, head, sector) order: n = (cylinder x heads + head) x sectors per
track + sector, the order sdspi and disk.v use. The overhead bytes that
follow each sector in a sim990 image are not stored on the card; `read`
writes them back as zeros.

Commands:
  sdimg.py write  IMAGE TARGET [--base N] [--yes] [--no-verify]
  sdimg.py read   TARGET IMAGE [--base N]
  sdimg.py verify IMAGE TARGET [--base N]
  sdimg.py info   TARGET [--base N]

TARGET is a block device (/dev/sdX, /dev/mmcblkN) or a regular file (a
card image, for simulation or for writing to a card with another tool).
BASE is a card block number (512 bytes); it must match the board's
`base` input to sdspi (0 by default). Writing to a device asks for
confirmation unless --yes is given, and refuses a device that has a
mounted file system. Exit status 0 on success.
"""
import argparse, os, stat, struct, sys

BLK = 512
SECLENS = (288, 512)          # a legacy volume, a block volume (decision 80)
MARKER = b"TI990DSK"
CHUNK = 2048                  # blocks per write (1 MiB)


class Bad(Exception):
    pass


# ---------------------------------------------------------------- geometry

def check_geom(cyls, heads, ospt, seclen, what):
    """Return (cyls, heads, spt, ovh, seclen); raise Bad unless sdspi would accept it."""
    spt, ovh = ospt & 0xFF, ospt >> 8
    if seclen not in SECLENS:
        raise Bad(f"{what}: sector length {seclen}, not 288 or 512")
    if not (0 < cyls < 2048 and 0 < heads < 32 and 0 < spt < 256):
        raise Bad(f"{what}: geometry {cyls} cylinders, {heads} heads, {spt} sectors "
                  "per track is out of range (cylinders < 2048, heads < 32, "
                  "sectors < 256, none 0)")
    if ovh >= 1024:
        raise Bad(f"{what}: overhead {ovh} does not fit sdspi's 10-bit g_ovh")
    return cyls, heads, spt, ovh, seclen


def describe(g):
    cyls, heads, spt, ovh, slen = g
    n = cyls * heads * spt
    if slen == BLK:
        return f"block volume, {n} blocks, {n + 1} card blocks ({(n + 1) * BLK / 1e6:.1f} MB)"
    return (f"{cyls} cylinders, {heads} heads, {spt} sectors per track, "
            f"overhead {ovh}: {n} sectors, {n + 1} card blocks "
            f"({(n + 1) * BLK / 1e6:.1f} MB)")


# ---------------------------------------------------------------- image file

def open_image(path):
    """Return (file, raw16, geometry) for a sim990 image, checking its length."""
    f = open(path, "rb")
    raw = f.read(16)
    if len(raw) != 16:
        raise Bad(f"{path}: shorter than a sim990 header")
    g = check_geom(*struct.unpack(">IIII", raw), what=path)
    cyls, heads, spt, ovh, slen = g
    need = 16 + cyls * heads * spt * (slen + ovh)
    have = os.fstat(f.fileno()).st_size
    if have < need:
        raise Bad(f"{path}: {have} bytes, the header's geometry needs {need}")
    if have > need:
        print(f"note: {path} has {have - need} bytes past the last sector; ignored")
    return f, raw, g


def image_sectors(f, g):
    """Yield the image's sectors (288 or 512 bytes each) in order; note non-zero overhead."""
    cyls, heads, spt, ovh, slen = g
    f.seek(16)
    nonzero = 0
    for _ in range(cyls * heads * spt):
        s = f.read(slen)
        if ovh:
            if any(f.read(ovh)):
                nonzero += 1
        yield s
    if nonzero:
        print(f"note: {nonzero} sectors have non-zero overhead bytes; "
              "the card does not keep them")


def header_block(raw16):
    return (MARKER + raw16).ljust(BLK, b"\0")


# ---------------------------------------------------------------- targets

def is_dev(path):
    try:
        return stat.S_ISBLK(os.stat(path).st_mode)
    except FileNotFoundError:
        return False


def dev_size(fd):
    return os.lseek(fd, 0, os.SEEK_END)


def dev_name(path):
    return os.path.basename(os.path.realpath(path))


def mounted_parts(path):
    """Mounted file systems on the device or its partitions (from /proc/mounts)."""
    name = dev_name(path)
    hits = []
    try:
        with open("/proc/mounts") as m:
            for line in m:
                src, where = line.split()[:2]
                if src.startswith("/dev/") and dev_name(src).startswith(name):
                    hits.append(f"{src} on {where}")
    except OSError:
        pass
    return hits


def dev_info(path):
    name = dev_name(path)
    base = f"/sys/block/{name}"
    def rd(p):
        try:
            with open(p) as f:
                return f.read().strip()
        except OSError:
            return ""
    model = " ".join(x for x in (rd(f"{base}/device/vendor"), rd(f"{base}/device/model"),
                                 rd(f"{base}/device/name")) if x)
    return model or "unknown model", rd(f"{base}/removable")


# ---------------------------------------------------------------- read side

def read_header(t, base, what):
    os.lseek(t, base * BLK, os.SEEK_SET)
    blk = os.read(t, BLK)
    if len(blk) != BLK:
        raise Bad(f"{what}: block {base} is past the end")
    if blk[:8] != MARKER:
        raise Bad(f"{what}: no TI990DSK volume header in block {base}")
    raw = blk[8:24]
    g = check_geom(*struct.unpack(">IIII", raw), what=f"{what} header")
    return raw, g, blk


def card_blocks(t, first, count):
    """Yield `count` 512-byte blocks starting at card block `first`."""
    os.lseek(t, first * BLK, os.SEEK_SET)
    left = count
    while left:
        n = min(left, CHUNK)
        buf = b""
        while len(buf) < n * BLK:
            more = os.read(t, n * BLK - len(buf))
            if not more:
                raise Bad(f"card ends at block {first + count - left + len(buf) // BLK}")
            buf += more
        for i in range(n):
            yield buf[i * BLK:(i + 1) * BLK]
        left -= n


# ---------------------------------------------------------------- commands

def cmd_write(a):
    f, raw, g = open_image(a.image)
    cyls, heads, spt, ovh, slen = g
    nsec = cyls * heads * spt
    need = (a.base + 1 + nsec) * BLK
    print(f"image {a.image}: {describe(g)}")
    dev = is_dev(a.target)
    if dev:
        busy = mounted_parts(a.target)
        if busy:
            raise Bad(f"{a.target} has mounted file systems: " + "; ".join(busy)
                      + ". Unmount them first.")
        t = os.open(a.target, os.O_RDWR)
        size = dev_size(t)
        model, removable = dev_info(a.target)
        print(f"target {a.target}: block device, {model}, {size / 1e9:.2f} GB"
              + ("" if removable == "1" else ", NOT marked removable"))
        if size < need:
            raise Bad(f"{a.target}: {size} bytes, the volume needs {need}")
        if not a.yes:
            print(f"This overwrites card blocks {a.base} to {a.base + nsec} "
                  f"({need - a.base * BLK} bytes) of {a.target}. Any partition table or "
                  "file system there is destroyed.")
            if input(f"Type the device name ({dev_name(a.target)}) to go on: ").strip() \
                    != dev_name(a.target):
                print("not written")
                return 1
    else:
        t = os.open(a.target, os.O_RDWR | os.O_CREAT, 0o644)
        print(f"target {a.target}: file")
    pad = bytes(BLK - slen)
    os.lseek(t, a.base * BLK, os.SEEK_SET)
    os.write(t, header_block(raw))
    buf, done = [], 0
    for s in image_sectors(f, g):
        buf.append(s + pad)
        if len(buf) == CHUNK:
            os.write(t, b"".join(buf)); done += len(buf); buf = []
            if dev:
                print(f"\r{done}/{nsec} sectors", end="", flush=True)
    if buf:
        os.write(t, b"".join(buf)); done += len(buf)
    os.fsync(t)
    if dev:
        print(f"\r{done}/{nsec} sectors")
    os.close(t)
    print(f"wrote header at block {a.base} and {nsec} sectors at blocks "
          f"{a.base + 1}-{a.base + nsec}")
    if a.no_verify:
        return 0
    return cmd_verify(a)


def cmd_read(a):
    t = os.open(a.target, os.O_RDONLY)
    raw, g, _ = read_header(t, a.base, a.target)
    cyls, heads, spt, ovh, slen = g
    nsec = cyls * heads * spt
    print(f"card {a.target} block {a.base}: {describe(g)}")
    zo = bytes(ovh)
    with open(a.image, "wb") as out:
        out.write(raw)
        for b in card_blocks(t, a.base + 1, nsec):
            out.write(b[:slen] + zo)
    os.close(t)
    print(f"wrote {a.image}: {16 + nsec * (slen + ovh)} bytes")
    return 0


def cmd_verify(a):
    f, raw, g = open_image(a.image)
    cyls, heads, spt, ovh, slen = g
    nsec = cyls * heads * spt
    t = os.open(a.target, os.O_RDONLY)
    craw, cg, hblk = read_header(t, a.base, a.target)
    bad = 0
    if hblk != header_block(raw):
        print(f"header block {a.base} differs from the image's header "
              f"(card: {describe(cg)})")
        bad += 1
    else:
        diff, junk, first = 0, 0, None
        for n, (s, b) in enumerate(zip(image_sectors(f, g), card_blocks(t, a.base + 1, nsec))):
            if b[:slen] != s:
                diff += 1
                first = n if first is None else first
            if any(b[slen:]):
                junk += 1
        if diff:
            print(f"{diff} sectors differ (first: sector {first}, card block {a.base + 1 + first})")
            bad += 1
        if junk:
            print(f"{junk} blocks have non-zero bytes in 288-511")
            bad += 1
    os.close(t)
    print("verify: " + ("FAIL" if bad else f"OK, header and {nsec} sectors match"))
    return 1 if bad else 0


def cmd_info(a):
    t = os.open(a.target, os.O_RDONLY)
    raw, g, _ = read_header(t, a.base, a.target)
    os.close(t)
    print(f"{a.target} block {a.base}: TI990DSK volume, {describe(g)}")
    return 0


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0],
                                formatter_class=argparse.RawDescriptionHelpFormatter,
                                epilog="\n".join(__doc__.split("\n")[2:]))
    sub = p.add_subparsers(dest="cmd", required=True)
    w = sub.add_parser("write", help="write IMAGE onto TARGET")
    w.add_argument("image"); w.add_argument("target")
    w.add_argument("--yes", action="store_true", help="don't ask before writing a device")
    w.add_argument("--no-verify", action="store_true", help="don't read the card back")
    r = sub.add_parser("read", help="read TARGET back into a sim990 IMAGE")
    r.add_argument("target"); r.add_argument("image")
    v = sub.add_parser("verify", help="compare IMAGE with TARGET")
    v.add_argument("image"); v.add_argument("target")
    i = sub.add_parser("info", help="show TARGET's volume header")
    i.add_argument("target")
    for s in (w, r, v, i):
        s.add_argument("--base", type=int, default=0,
                       help="card block of the volume header (default 0)")
    a = p.parse_args(argv)
    if a.base < 0:
        p.error("--base must be 0 or more")
    try:
        return {"write": cmd_write, "read": cmd_read,
                "verify": cmd_verify, "info": cmd_info}[a.cmd](a)
    except (Bad, OSError) as e:
        print(f"sdimg: {e}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
