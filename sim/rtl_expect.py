#!/usr/bin/env python3
"""rtl_expect.py - RTL-only tests checked against expected values written in
the test itself, for behaviour sim990 cannot show (devices it lacks, or
where the spec differs from it on purpose).

Usage: rtl_expect.py [--waits] [--vvp FILE] TEST.asm [TEST.asm ...]

Each test ends with IDLE at mask 0 and carries comment lines:
  * DUMP >addr words        memory range to dump at the end
  * EXPECT >addr value      value is >hex or a label of the test
  * PLUSARGS +arg ...       extra testbench plusargs (optional)
  * MODEL 12                assemble for the 990/12 and start in personality
                            code 1 (+pers=1), as in core_diff.py
  * MODEL 10                the 990/10, personality code 2 (+pers=2)
  * MODEL 99115A            the 99115A, code 4 (+pers=4), assembled as the 990/12;
                            implies ROMRAM
  * ROMRAM                  also load the ROM image into RAM at >FC00: under
                            code 4 there is no >F800 window (decision 74), so
                            the LOAD vector and the code after a restart into
                            code 4 come from RAM
  * DISK DS31               a patterned image (sim/mkdisk.py) on the disk, as
                            in core_diff.py
  * CONIN text              console input (C escapes such as \r \n)
  * CONOUT text             expected console output, all of it
Labels resolve from the assembler listing's symbol table.
--waits uses build/tb_core_w3.vvp (SRAM_WAIT = 3).
"""
import os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from core_diff import PERS, build_rom, dump_spec, model_of, simcmd  # noqa: E402


def symbols(lst):
    syms = {}
    text = open(lst).read()
    for line in text.splitlines():
        pairs = re.findall(r"([A-Z$][A-Z0-9$_]*)\s+([0-9A-F]{4})\b", line)
        # symbol-table lines hold only NAME VALUE pairs
        if pairs and re.fullmatch(r"(\s*[A-Z$][A-Z0-9$_]*\s+[0-9A-F]{4})+\s*", line):
            for n, v in pairs:
                syms[n] = int(v, 16)
    return syms


def unescape(s):
    return s.encode("latin-1").decode("unicode_escape").encode("latin-1")


def expects(asm, syms):
    out = []
    for line in open(asm):
        m = re.match(r"\*\s*EXPECT\s+>([0-9A-Fa-f]+)\s+(\S+)", line)
        if m:
            v = m.group(2)
            val = int(v[1:], 16) if v.startswith(">") else syms[v.upper()]
            out.append((int(m.group(1), 16), val, line[1:].strip()))
    return out


def run(asm, vvp):
    name = os.path.splitext(os.path.basename(asm))[0]
    out = os.path.join(HERE, "build", "rtl", name)
    os.makedirs(out, exist_ok=True)
    lo, words = dump_spec(asm)
    model = model_of(asm)
    rom, hexf, wp, pc = build_rom(asm, out, model)
    syms = symbols(os.path.join(out, name + ".lst"))
    dumpf = os.path.join(out, "rtl.dump")
    extra = ["+pers=%d" % PERS[model]] if model in PERS else []
    text = open(asm).read()
    if model == "99115A" or re.search(r"^\*\s*ROMRAM\b", text, re.M):
        ramf = os.path.join(out, name + ".ram")
        with open(ramf, "w") as f:
            f.write("@7E00\n" + open(hexf).read())
        extra.append("+ram=" + ramf)
    m = re.search(r"^\*\s*DISK\s+(\S+)", text, re.M)
    if m:
        import mkdisk
        img = os.path.join(out, "rtl.dsk")
        mkdisk.make(m.group(1), img)
        extra.append("+disk=" + img)
    conout_want = None
    conout = os.path.join(out, "conout.txt")
    for line in open(asm):
        m = re.match(r"\*\s*PLUSARGS\s+(.*)", line)
        if m:
            extra += m.group(1).split()
        m = re.match(r"\*\s*CONIN\s+(.*?)\s*$", line)
        if m:
            conin = os.path.join(out, "conin.txt")
            open(conin, "wb").write(unescape(m.group(1)))
            extra.append("+conin=" + conin)
        m = re.match(r"\*\s*CONOUT\s+(.*?)\s*$", line)
        if m:
            conout_want = unescape(m.group(1))
    if os.path.exists(conout):
        os.remove(conout)
    extra.append("+conout=" + conout)
    r = subprocess.run(simcmd(vvp) + ["+rom=" + hexf, "+dump=" + dumpf,
                        "+dumplo=%04X" % lo, "+dumpwords=%d" % words,
                        "+trace=" + os.path.join(out, "rtl.trace")] + extra,
                       capture_output=True, text=True)
    open(os.path.join(out, "rtl.log"), "w").write(r.stdout + r.stderr)
    mem = {}
    for line in open(dumpf):
        a, w = line.split()
        mem[int(a, 16)] = int(w, 16)
    summary = "; ".join(l[len("tb_core: "):] for l in r.stdout.splitlines()
                        if l.startswith("tb_core:"))
    ok = " IDLE," in summary and "violations" not in summary
    if not ok:
        print("  %s: did not end in IDLE cleanly: %s" % (name, summary))
    if conout_want is not None:
        got = open(conout, "rb").read() if os.path.exists(conout) else b""
        if got != conout_want:
            ok = False
            print("  %s: console output %r, expected %r" % (name, got, conout_want))
    for addr, val, text in expects(asm, syms):
        got = mem.get(addr)
        if got != val:
            ok = False
            print("  %s: >%04X = %s, expected >%04X  (%s)" % (
                name, addr, "%04X" % got if got is not None else "missing", val, text))
    print("%s: %s (%s)" % (name, "PASS" if ok else "FAIL", summary))
    return ok


def main():
    args = sys.argv[1:]
    waits = "--waits" in args
    args = [a for a in args if a != "--waits"]
    vvp = os.path.join(HERE, "build", "tb_core_w3.vvp" if waits else "tb_core.vvp")
    if "--vvp" in args:
        i = args.index("--vvp")
        vvp = args[i + 1]
        del args[i:i + 2]
    ok = True
    for asm in args:
        ok &= run(asm, vvp)
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
