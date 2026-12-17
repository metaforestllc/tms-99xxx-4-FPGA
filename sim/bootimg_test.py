#!/usr/bin/env python3
"""bootimg_test.py - tests for tools/bootimg.py (99115A boot images).

  - make: hello99.asm and hello99ms.asm give the image the header describes
    (Macrostore section included); check accepts them
  - check refuses what the BIOS refuses: a wrong magic, a short length, an
    odd load address, an odd Macrostore address, >0100->0FFF, >E000->F7FF,
    past >FFFF, a file shorter than its header says
  - make refuses an object whose lowest word is not a header, or with
    words past the image's length
  - disk: a new block volume (the image in blocks 0 on), a new DS31 legacy
    volume (sectors 0 on, overhead skipped), --into an existing image
  - flash: the image's bytes
The BIOS scenarios in bios_rtl.py boot images and disks made by the tool.
Run from sim/ (make bootimg). Prints PASS or FAIL.
"""
import os, struct, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
TOOL = os.path.join(REPO, "tools", "bootimg.py")
OUT = os.path.join(HERE, "build", "bootimg")
fails = 0


def check(ok, what):
    global fails
    print(("ok    " if ok else "FAIL  ") + what)
    if not ok:
        fails += 1


def tool(*args):
    r = subprocess.run([sys.executable, TOOL, *args], capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr


def p(name):
    return os.path.join(OUT, name)


def hdr_image(words, extra=0):
    b = struct.pack(">%dH" % len(words), *words)
    return b + bytes(2 * extra)


def main():
    os.makedirs(OUT, exist_ok=True)
    for name in ("hello99", "hello99ms"):
        img = p(name + ".img")
        rc, out = tool("make", os.path.join(REPO, "sw", "board", name + ".asm"), img)
        d = open(img, "rb").read() if rc == 0 else b""
        n = struct.unpack(">H", d[4:6])[0] if len(d) > 6 else 0
        if d[:2] == b"\x99\x16":
            n += struct.unpack(">H", d[12:14])[0]
        check(rc == 0 and len(d) == 2 * n and struct.unpack(">H", d[2:4])[0] == 0x2000,
              f"make {name}: {len(d)} bytes, the header's length, load >2000")
        rc, out = tool("check", img)
        check(rc == 0 and "load >2000" in out, f"check {name}")
    ms = open(p("hello99ms.img"), "rb").read()
    check(ms[:2] == b"\x99\x16" and "Macrostore" in tool("check", p("hello99ms.img"))[1],
          "hello99ms: the Macrostore section shown")

    cases = (("wrong magic", [0x9914, 0x2000, 5, 0x3000, 0x2008], 0, "magic"),
             ("length 4", [0x9915, 0x2000, 4, 0x3000, 0x2008], 0, "at least 5"),
             ("length 6 with a section", [0x9916, 0x2000, 6, 0x3000, 0x2008, 0x0800, 0], 0, "at least 7"),
             ("odd load address", [0x9915, 0x2001, 5, 0x3000, 0x2008], 0, "odd"),
             ("odd Macrostore address", [0x9916, 0x2000, 7, 0x3000, 0x2008, 0x0801, 0], 0, "odd"),
             ("BIOS RAM", [0x9915, 0x00F0, 16, 0x3000, 0x2008], 11, "BIOS's RAM"),
             ("BIOS overlay", [0x9915, 0xDFF8, 5, 0x3000, 0x2008], 0, "overlay"),
             ("past >FFFF", [0x9915, 0xFFF8, 5, 0x3000, 0x2008], 0, "past >FFFF"),
             ("file short", [0x9915, 0x2000, 9, 0x3000, 0x2008], 0, "header says"),
             ("section short", [0x9916, 0x2000, 7, 0x3000, 0x2008, 0x0800, 3], 2, "header says"))
    for what, words, extra, msg in cases:
        open(p("bad.img"), "wb").write(hdr_image(words, extra))
        rc, out = tool("check", p("bad.img"))
        check(rc == 2 and msg in out, f"check refuses: {what}")
    open(p("ok.img"), "wb").write(hdr_image([0x9915, 0x1000, 5, 0x3000, 0x2008]))
    check(tool("check", p("ok.img"))[0] == 0, "check accepts >1000 (just past the BIOS's RAM)")
    open(p("ok.img"), "wb").write(hdr_image([0x9915, 0xF800, 5, 0x3000, 0x2008]))
    check(tool("check", p("ok.img"))[0] == 0, "check accepts >F800 (just past the overlay)")

    def obj(words):         # an absolute object: 9 = load address, B = data
        recs = []
        for a, w in words:
            recs.append("9%04XB%04X" % (a, w))
        return "".join(recs) + "F\n:\n"
    open(p("bad.obj"), "w").write(obj([(0x2000, 0x1234), (0x2002, 0x2000)]))
    rc, out = tool("make", p("bad.obj"), p("bad.img"))
    check(rc == 2 and "not a magic" in out, "make refuses: no header at the lowest word")
    open(p("bad.obj"), "w").write(obj([(0x2000, 0x9915), (0x2002, 0x2000), (0x2004, 5),
                                       (0x2006, 0x3000), (0x2008, 0x2008), (0x200A, 0)]))
    rc, out = tool("make", p("bad.obj"), p("bad.img"))
    check(rc == 2 and "outside the image's length" in out, "make refuses: words past the length")

    # disk images
    rc, out = tool("disk", p("hello99ms.img"), p("blk.dsk"), "--blocks", "100")
    d = open(p("blk.dsk"), "rb").read() if rc == 0 else b""
    c, h, s_, sl = struct.unpack(">IIII", d[:16]) if d else (0, 0, 0, 0)
    check(rc == 0 and sl == 512 and c * h * (s_ & 0xFF) >= 100 and len(d) == 16 + c * h * (s_ & 0xFF) * 512,
          "disk: a block volume of at least 100 blocks")
    check(d[16:16 + len(ms)] == ms and not any(d[16 + len(ms):16 + 1024]),
          "disk: the image from block 0 on, zeros after")
    rc, out = tool("disk", p("hello99ms.img"), p("ds31.dsk"), "--model", "DS31")
    d = open(p("ds31.dsk"), "rb").read() if rc == 0 else b""
    ovh = struct.unpack(">I", d[8:12])[0] >> 8 if d else 0
    got = b"".join(d[16 + k * (288 + ovh):16 + k * (288 + ovh) + 288] for k in range(4))
    check(rc == 0 and struct.unpack(">I", d[12:16])[0] == 288 and got[:len(ms)] == ms,
          f"disk: a DS31 legacy volume, the image in sectors 0 on (overhead {ovh} skipped)")
    pre = open(p("ds31.dsk"), "rb").read()
    rc, out = tool("disk", p("hello99.img"), p("ds31.dsk"), "--into")
    d = open(p("ds31.dsk"), "rb").read()
    h99 = open(p("hello99.img"), "rb").read()
    check(rc == 0 and len(d) == len(pre) and d[16:16 + len(h99)] == h99
          and d[16 + 2 * (288 + ovh):] == pre[16 + 2 * (288 + ovh):],
          "disk --into: sectors 0-1 rewritten, the rest kept")
    open(p("tiny.dsk"), "wb").write(struct.pack(">IIII", 1, 1, 1, 288) + bytes(288))
    rc, out = tool("disk", p("hello99.img"), p("tiny.dsk"), "--into")
    check(rc == 2 and "needs" in out, "disk --into refuses a volume too small")

    rc, out = tool("flash", p("hello99ms.img"), p("ms.bin"))
    check(rc == 0 and open(p("ms.bin"), "rb").read() == ms and ">3C0000" in out, "flash: the image's bytes")

    print("PASS" if fails == 0 else f"FAIL ({fails})")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
