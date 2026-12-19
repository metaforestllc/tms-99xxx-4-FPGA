#!/usr/bin/env python3
"""biosui.py - run the BIOS setup screens in sim990, to try the console UI
by hand without a board or an RTL simulation.

Usage: tools/biosui.py [bios.asm]

Assembles the BIOS (bios/bios.asm by default) with asm990, makes its overlay
image with bios/mkbios.py, and starts sim990 as a 990/10A with the 9902
console at CRU >1700 on this terminal, the BIOS in memory at >E000 and a ROM
whose LOAD vector enters it. Ctrl-C gives sim990's command prompt; q and
return quit.

Only the console works: sim990 has none of the core's control block, so the
core ID reads >FFFF, no personality is found, the settings are always the
built-in defaults, S reports that the save failed and B finds nothing to
boot. sim990's 9902 also swallows the key that stops the countdown: press a
second key. The tool is Claude's (2026-12-18).
"""
import os, pty, select, shutil, struct, subprocess, sys, tempfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def main():
    src = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.join(REPO, "bios", "bios.asm"))
    d = tempfile.mkdtemp(prefix="biosui-")
    obj, hexf, rom, cfg = (os.path.join(d, n) for n in ("bios.obj", "bios.hex", "bios.rom", "bios.cfg"))
    r = subprocess.run(["asm990", "-m", "10A", "-I", os.path.dirname(src), "-l",
                        os.path.join(d, "bios.lst"), "-o", obj, src], capture_output=True, text=True)
    if r.returncode or not os.path.getsize(obj):
        sys.exit("biosui: asm990 failed:\n" + r.stdout + r.stderr)
    if subprocess.run([sys.executable, os.path.join(REPO, "bios", "mkbios.py"), obj, hexf]).returncode:
        sys.exit("biosui: mkbios failed")
    words = [l.strip() for l in open(hexf) if l.strip() and not l.startswith(("@", "//"))]
    lines = ["a c2 >1700 8 TTY"]
    for i, w in enumerate(words):          # 3,072 words at >E000, then 512 at >FC00
        a = 0xE000 + 2 * i if i < 3072 else 0xFC00 + 2 * (i - 3072)
        if int(w, 16):
            lines.append("m >%04X >%s" % (a, w))
    lines += ["w >0100", "p >E000", "g"]
    open(cfg, "w").write("\n".join(lines) + "\n")
    img = bytearray(1024)                  # the ROM: only the LOAD vector, WP >0100, PC >E000
    img[0x3FC:] = struct.pack(">HH", 0x0100, 0xE000)
    open(rom, "wb").write(img)
    sim = os.environ.get("SIM990", "sim990")
    print("biosui: %s; Ctrl-C, then q and return, to quit" % src)
    # sim990 echoes each of the memory changes: hold its output back until
    # the BIOS banner (the line feed before it)
    state = {"on": False, "buf": b""}

    def read(fd):                          # (pty.spawn takes b"" as the end)
        data = os.read(fd, 4096)
        while not state["on"] and data:
            state["buf"] = (state["buf"] + data)[-4096:]
            i = state["buf"].find(b"TMS99105A BIOS")
            if i >= 0:
                state["on"] = True
                return b"\r\n" + state["buf"][i:]
            select.select([fd], [], [])    # (pty.spawn makes fd non-blocking)
            data = os.read(fd, 4096)
        return data

    try:
        pty.spawn([sim, "-m", "10A", "-r", rom, "-c", cfg], read)
    finally:
        shutil.rmtree(d, ignore_errors=True)


if __name__ == "__main__":
    main()
