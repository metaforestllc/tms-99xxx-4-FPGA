#!/usr/bin/env python3
"""sdimg_test.py - tests for tools/sdimg.py (the SD host tool).

Part 1, the tool on card files:
  - round trip: write a small image (overhead 6) at base 5, info, verify,
    read back: the same bytes; blocks before the base are left alone
  - non-zero overhead bytes come back as zeros, everything else the same
  - verify fails on a changed sector byte and on a non-zero byte in 288-511
  - a block volume (sector length 512, decision 80): round trip, all 512
    bytes of each block used
  - refused: sector length 256, a short image, 0 heads, overhead 1024,
    reading at the wrong base
Part 2, through the RTL (build/tb_sdimg.vvp, sdspi + the SD card model):
  the tool writes an image with FD1000 geometry and random data (so no two
  sectors match) at base 3; tb_sdimg reads
  the geometry and 43 sectors through sdspi and checks them against the
  image, writes 6 sectors, and saves the card; the tool reads the card back,
  and the result must be the image with exactly those 6 sectors changed.

Run from sim/ (make sdimg). Prints PASS or FAIL.
"""
import os, random, re, struct, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL = os.path.join(HERE, "..", "tools", "sdimg.py")
OUT = os.path.join(HERE, "build", "sdimg")
BASE_RTL = 3

fails = 0


def check(ok, what):
    global fails
    print(("ok    " if ok else "FAIL  ") + what)
    if not ok:
        fails += 1


def tool(*args):
    r = subprocess.run([sys.executable, TOOL, *args], capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr


def mkimage(path, cyls, heads, spt, ovh, seclen=288, rnd=None, ovh_fill=0, cut=0):
    rnd = rnd or random.Random(1)
    n = cyls * heads * spt
    body = bytearray()
    for _ in range(n):
        body += rnd.randbytes(seclen if seclen in (288, 512) else 288)
        body += bytes([ovh_fill]) * ovh
    data = struct.pack(">IIII", cyls, heads, (ovh << 8) | spt, seclen) + bytes(body)
    with open(path, "wb") as f:
        f.write(data[:len(data) - cut])
    return data


def p(name):
    return os.path.join(OUT, name)


def part1():
    img = p("small.dsk"); card = p("small.card"); back = p("small.back")
    data = mkimage(img, 3, 2, 5, 6)
    # a card file with something in the blocks before the base
    pre = bytes(range(256)) * 10
    with open(card, "wb") as f:
        f.write(pre)
    rc, out = tool("write", img, card, "--base", "5")
    check(rc == 0 and "verify: OK" in out, "write at base 5, verified")
    with open(card, "rb") as f:
        c = f.read()
    check(c[:len(pre)] == pre, "blocks before the base unchanged")
    check(len(c) == (5 + 1 + 30) * 512, "card file is base + 1 + 30 blocks")
    check(c[5 * 512:5 * 512 + 24] == b"TI990DSK" + data[:16] and not any(c[5 * 512 + 24:6 * 512]),
          "header block: marker, sim990 header, zeros")
    check(c[6 * 512:6 * 512 + 288] == data[16:16 + 288] and not any(c[6 * 512 + 288:7 * 512]),
          "sector 0 in block base + 1, zeros after byte 287")
    rc, out = tool("info", card, "--base", "5")
    check(rc == 0 and "3 cylinders, 2 heads, 5 sectors per track, overhead 6" in out, "info")
    rc, out = tool("read", card, back, "--base", "5")
    with open(back, "rb") as f:
        check(rc == 0 and f.read() == data, "read back: the same image")

    # non-zero overhead
    img2 = p("ovh.dsk"); card2 = p("ovh.card"); back2 = p("ovh.back")
    data2 = mkimage(img2, 2, 1, 4, 3, ovh_fill=0x77)
    rc, out = tool("write", img2, card2)
    check(rc == 0 and "non-zero overhead" in out, "non-zero overhead noted")
    tool("read", card2, back2)
    with open(back2, "rb") as f:
        b2 = bytearray(f.read())
    exp = bytearray(data2)
    for n in range(8):
        o = 16 + n * 291 + 288
        exp[o:o + 3] = bytes(3)
    check(b2 == exp, "overhead bytes come back as zeros, the rest the same")

    # verify catches changes
    def poke(off, val):
        with open(card, "r+b") as f:
            f.seek(off); old = f.read(1); f.seek(off); f.write(bytes([val]))
        return old[0]
    o = (5 + 1 + 17) * 512 + 100
    old = poke(o, 0 if data[16 + 17 * 288 + 100] else 1)
    rc, out = tool("verify", img, card, "--base", "5")
    check(rc != 0 and "first: sector 17" in out, "verify: a changed sector byte")
    poke(o, old)
    o = (5 + 1 + 9) * 512 + 400
    poke(o, 0x55)
    rc, out = tool("verify", img, card, "--base", "5")
    check(rc != 0 and "288-511" in out, "verify: a non-zero byte past 287")
    poke(o, 0)
    rc, out = tool("verify", img, card, "--base", "5")
    check(rc == 0, "verify OK again after undoing both")

    # a block volume
    img3 = p("blk.dsk"); card3 = p("blk.card"); back3 = p("blk.back")
    data3 = mkimage(img3, 2, 1, 8, 0, seclen=512, rnd=random.Random(3))
    rc, out = tool("write", img3, card3, "--base", "2")
    check(rc == 0 and "verify: OK" in out, "block volume: written at base 2, verified")
    with open(card3, "rb") as f:
        c3 = f.read()
    check(c3[3 * 512:19 * 512] == data3[16:], "block volume: block n in all of card block base + 1 + n")
    rc, out = tool("info", card3, "--base", "2")
    check(rc == 0 and "block volume, 16 blocks" in out, "block volume: info")
    rc, out = tool("read", card3, back3, "--base", "2")
    with open(back3, "rb") as f:
        check(rc == 0 and f.read() == data3, "block volume: read back, the same image")

    # refusals
    bad = p("bad.dsk"); bcard = p("bad.card")
    for what, kw in (("sector length 256", dict(seclen=256)),
                     ("short image", dict(cut=1)),
                     ("0 heads", dict(heads=0)),
                     ("overhead 1024", dict(ovh=1024))):
        g = dict(cyls=2, heads=1, spt=2, ovh=0)
        g.update({k: v for k, v in kw.items() if k in g})
        mkimage(bad, g["cyls"], g["heads"], g["spt"], g["ovh"],
                seclen=kw.get("seclen", 288), cut=kw.get("cut", 0))
        if os.path.exists(bcard):
            os.remove(bcard)
        rc, out = tool("write", bad, bcard)
        check(rc == 2 and not os.path.exists(bcard), f"refused: {what}")
    rc, out = tool("read", card, back, "--base", "4")
    check(rc == 2 and "no TI990DSK" in out, "refused: read at the wrong base")


def part2():
    img = p("fd1000.dsk"); card = p("fd1000.card"); after = p("fd1000.after")
    back = p("fd1000.back")
    mkimage(img, 77, 2, 26, 0, rnd=random.Random(7))      # FD1000 geometry, random data
    rc, out = tool("write", img, card, "--base", str(BASE_RTL))
    check(rc == 0, "tool: FD1000-geometry image written at base 3")
    r = subprocess.run(["vvp", "-n", os.path.join(HERE, "build", "tb_sdimg.vvp"),
                        f"+card={card}", f"+img={img}", f"+out={after}"],
                       capture_output=True, text=True)
    log = r.stdout + r.stderr
    with open(p("tb_sdimg.log"), "w") as f:
        f.write(log)
    for line in log.splitlines():
        if line.startswith("tb_sdimg:") or line.startswith("sector"):
            print("      " + line)
    check(re.search(r"^PASS$", log, re.M) is not None, "tb_sdimg: sdspi reads the card the tool wrote")
    wrote = [int(x) for x in re.findall(r"^wrote (\d+)$", log, re.M)]
    rc, out = tool("read", after, back, "--base", str(BASE_RTL))
    check(rc == 0, "tool: card read back after the RTL's writes")
    with open(img, "rb") as f:
        exp = bytearray(f.read())
    for n in wrote:
        exp[16 + n * 288:16 + (n + 1) * 288] = b"".join(
            struct.pack(">H", ((n * 31 + i * 257) ^ 0xC3A5) & 0xFFFF) for i in range(144))
    with open(back, "rb") as f:
        got = f.read()
    check(len(wrote) == 6 and got == bytes(exp),
          f"read-back image = original with sectors {wrote} as written by the RTL")
    rc, out = tool("verify", img, after, "--base", str(BASE_RTL))
    check(rc != 0 and f"{len(set(wrote))} sectors differ" in out,
          "tool verify sees exactly those sectors differ")


def main():
    os.makedirs(OUT, exist_ok=True)
    print("-- sdimg.py on card files")
    part1()
    print("-- sdimg.py and sdspi")
    part2()
    print("PASS" if fails == 0 else f"FAIL ({fails})")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
