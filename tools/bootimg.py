#!/usr/bin/env python3
"""bootimg.py - make and check 99115A boot images, and put them where the BIOS loads them.

A boot image (docs/disk-programming.md section 8; decisions 74 and 78) is
loaded whole, header included, at its load address. Header words: magic
>9915 (or >9916 with a Macrostore section), load address, length in words
(header included), WP, PC; with >9916 also the section's Macrostore
address and its length in words, the section's words following the image's.

Commands:
  bootimg.py make  SRC IMG         assemble SRC (.asm, with asm990 -m 12) or
                                   read SRC (.obj), and write the image's bytes
  bootimg.py check IMG             check an image as the BIOS does, and show it
  bootimg.py disk  IMG DISK [--blocks N | --model M] [--into]
                                   a sim990 disk image file with IMG from
                                   sector or block 0 on: a new block volume of
                                   N blocks (decision 80; default 2048), a new
                                   legacy volume of sim/mkdisk.py model M, or,
                                   with --into, the existing DISK
  bootimg.py flash IMG OUT.bin     the bytes for the configuration flash at
                                   >3C0000 (device 2); board/cmoda7/build.sh
                                   flashimg OUT.bin writes them there

The disk image goes on a card with tools/sdimg.py write. The checks are the
BIOS's (bios/bios.asm, LOAD4 and HCHK): the magic, the minimum length, an
even load address and Macrostore address, the whole inside >0000->FFFF and
clear of >0100->0FFF (the BIOS's RAM) and >D000->F7FF (the BIOS overlay, decision 97).
Exit status 0 on success.
"""
import argparse, os, struct, subprocess, sys, tempfile

MAGIC, MAGIC_MS = 0x9915, 0x9916
FLASH_AT = 0x3C0000             # bios.asm FIMG
FLASH_END = 0x3FE000            # the settings records start here
HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)


class Bad(Exception):
    pass


# ---------------------------------------------------------------- the image

def obj_words(path):
    """{address: word} from a TI 990 absolute object file (asm990 output)."""
    words, addr = {}, None
    for line in open(path, encoding="ascii", errors="replace"):
        line = line.rstrip("\r\n")
        if line.startswith(":"):
            break
        i = 0
        while i < len(line):
            tag = line[i]
            if tag in "F ":
                break
            if tag == "0":
                i += 13
            elif tag == "9":
                addr = int(line[i + 1:i + 5], 16); i += 5
            elif tag == "B":
                if addr is None:
                    raise Bad(f"{path}: data before a load address")
                words[addr] = int(line[i + 1:i + 5], 16)
                addr = (addr + 2) & 0xFFFF; i += 5
            elif tag in "78":
                i += 5
            else:
                raise Bad(f"{path}: object tag {tag!r} is not absolute (use AORG)")
    if not words:
        raise Bad(f"{path}: no data")
    return words


def header(img):
    """The header's fields, checked as the BIOS's HCHK and LOAD4 do; returns a
    dict. Raises Bad with the reason the BIOS would refuse the image."""
    if len(img) < 10:
        raise Bad("shorter than a header")
    w = struct.unpack(">%dH" % min(7, len(img) // 2), img[:min(14, len(img) & ~1)])
    magic, load, n = w[0], w[1], w[2]
    h = dict(magic=magic, load=load, n=n, wp=w[3], pc=w[4], msa=0, msn=0)
    if magic == MAGIC:
        if n < 5:
            raise Bad(f"length {n} words; at least 5")
    elif magic == MAGIC_MS:
        if len(w) < 7:
            raise Bad("magic >9916 but no Macrostore header words")
        if n < 7:
            raise Bad(f"length {n} words; at least 7 with a Macrostore section")
        h["msa"], h["msn"] = w[5], w[6]
        if h["msa"] & 1:
            raise Bad(f"Macrostore address >{h['msa']:04X} is odd")
        if h["msa"] + 2 * h["msn"] > 0x2000:
            print(f"note: Macrostore words past >1FFE are dropped (the build's 8 KB)")
    else:
        raise Bad(f"magic >{magic:04X}; >9915 or >9916")
    total = n + h["msn"]
    h["total"] = total
    if load & 1:
        raise Bad(f"load address >{load:04X} is odd")
    last = load + 2 * total - 1
    if total >= 0x8000 or last > 0xFFFF:
        raise Bad(f">{load:04X} + {total} words runs past >FFFF")
    if load < 0x1000 and last >= 0x0100:
        raise Bad(f">{load:04X}->{last:04X} overlaps the BIOS's RAM >0100->0FFF")
    if load < 0xF800 and last >= 0xD000:
        raise Bad(f">{load:04X}->{last:04X} overlaps the BIOS overlay >D000->F7FF")
    if len(img) < 2 * total:
        raise Bad(f"{len(img)} bytes; the header says {2 * total}")
    h["last"] = last
    return h


def show(h, what):
    s = (f"{what}: magic >{h['magic']:04X}, load >{h['load']:04X}->{h['last']:04X}, "
         f"{h['n']} words, WP >{h['wp']:04X}, PC >{h['pc']:04X}")
    if h["magic"] == MAGIC_MS:
        s += f", Macrostore {h['msn']} words to >{h['msa']:04X}"
    print(s)


def from_object(path):
    words = obj_words(path)
    load = min(words)
    if words[load] not in (MAGIC, MAGIC_MS):
        raise Bad(f"{path}: lowest word, at >{load:04X}, is >{words[load]:04X}, not a magic")
    if words.get(load + 2) != load:
        raise Bad(f"{path}: header load address >{words.get(load + 2, 0):04X}, "
                  f"but the image starts at >{load:04X}")
    n = words.get(load + 4, 0)
    if words[load] == MAGIC_MS:
        n += words.get(load + 12, 0)
    extra = [a for a in words if not load <= a < load + 2 * n]
    if extra:
        raise Bad(f"{path}: words outside the image's length, first at >{min(extra):04X}")
    return b"".join(struct.pack(">H", words.get(load + 2 * i, 0)) for i in range(n))


# ---------------------------------------------------------------- commands

def cmd_make(a):
    src = a.src
    with tempfile.TemporaryDirectory() as d:
        if src.lower().endswith(".asm"):
            obj = os.path.join(d, "img.obj")
            asm = os.environ.get("ASM990", "asm990")
            r = subprocess.run([asm, "-m", "12", "-I", os.path.dirname(os.path.abspath(src)),
                                "-o", obj, src],          # COPY files beside SRC
                               capture_output=True, text=True)
            if r.returncode:
                raise Bad(f"asm990 failed on {src}:\n{r.stdout}{r.stderr}")
            src = obj
        img = from_object(src)
    h = header(img)
    open(a.img, "wb").write(img)
    show(h, a.img)
    return 0


def cmd_check(a):
    show(header(open(a.img, "rb").read()), a.img)
    return 0


def cmd_disk(a):
    img = open(a.img, "rb").read()
    h = header(img)
    img = img[:2 * h["total"]]
    if a.into:
        d = bytearray(open(a.disk, "rb").read())
    else:
        sys.path.insert(0, os.path.join(REPO, "sim"))
        import mkdisk
        if a.model:
            if a.model not in mkdisk.MODELS:
                raise Bad(f"model {a.model}; one of {', '.join(mkdisk.MODELS)}")
            cyls, heads, spt, ovh = mkdisk.MODELS[a.model]
            slen = mkdisk.SLEN.get(a.model, 288)
        else:
            # a block volume: the header's geometry only gives its size
            spt, heads, ovh, slen = 128, 16, 0, 512
            cyls = -(-a.blocks // (spt * heads))
            if not 0 < cyls < 2048:
                raise Bad(f"{a.blocks} blocks; 1 to {2047 * 16 * 128}")
        d = bytearray(struct.pack(">IIII", cyls, heads, (ovh << 8) | spt, slen))
        d += bytes(cyls * heads * spt * (slen + ovh))
    cyls, heads, ospt, slen = struct.unpack(">IIII", d[:16])
    ovh, nsec = ospt >> 8, cyls * heads * (ospt & 0xFF)
    if slen not in (288, 512):
        raise Bad(f"{a.disk}: sector length {slen}")
    need = -(-len(img) // slen)
    if need > nsec or 16 + nsec * (slen + ovh) > len(d):
        raise Bad(f"{a.disk}: {nsec} sectors; the image needs {need}")
    for k in range(need):
        part = img[k * slen:(k + 1) * slen]
        o = 16 + k * (slen + ovh)
        d[o:o + slen] = part.ljust(slen, b"\0")
    open(a.disk, "wb").write(d)
    kind = "block volume" if slen == 512 else "legacy volume"
    print(f"{a.disk}: {kind}, {nsec} sectors of {slen} bytes; the image in "
          f"{'blocks' if slen == 512 else 'sectors'} 0-{need - 1}")
    return 0


def cmd_flash(a):
    img = open(a.img, "rb").read()
    h = header(img)
    img = img[:2 * h["total"]]
    if FLASH_AT + len(img) > FLASH_END:
        raise Bad(f"{len(img)} bytes do not fit before the settings at >{FLASH_END:06X}")
    open(a.out, "wb").write(img)
    print(f"{a.out}: {len(img)} bytes for flash >{FLASH_AT:06X}->{FLASH_AT + len(img) - 1:06X}")
    return 0


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0],
                                formatter_class=argparse.RawDescriptionHelpFormatter,
                                epilog="\n".join(__doc__.split("\n")[2:]))
    sub = p.add_subparsers(dest="cmd", required=True)
    m = sub.add_parser("make", help="assemble or convert SRC into IMG")
    m.add_argument("src"); m.add_argument("img")
    c = sub.add_parser("check", help="check IMG as the BIOS does")
    c.add_argument("img")
    k = sub.add_parser("disk", help="put IMG into a sim990 disk image")
    k.add_argument("img"); k.add_argument("disk")
    g = k.add_mutually_exclusive_group()
    g.add_argument("--blocks", type=int, default=2048, help="a new block volume of N blocks")
    g.add_argument("--model", help="a new legacy volume of this sim/mkdisk.py model")
    g.add_argument("--into", action="store_true", help="into the existing DISK")
    f = sub.add_parser("flash", help="the bytes for the flash at >3C0000")
    f.add_argument("img"); f.add_argument("out")
    a = p.parse_args(argv)
    try:
        return {"make": cmd_make, "check": cmd_check, "disk": cmd_disk,
                "flash": cmd_flash}[a.cmd](a)
    except (Bad, OSError) as e:
        print(f"bootimg: {e}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
