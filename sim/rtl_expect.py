#!/usr/bin/env python3
"""rtl_expect.py - RTL-only tests checked against expected values written in
the test itself, for behaviour sim990 cannot show (devices it lacks, or
where the spec differs from it on purpose).

Usage: rtl_expect.py [--waits] [--vvp FILE] TEST.asm [TEST.asm ...]

Each test ends with IDLE at mask 0 and carries comment lines:
  * DUMP >addr words        memory range to dump at the end
  * EXPECT >addr value      value is >hex or a label of the test
  * PLUSARGS +arg ...       extra testbench plusargs (optional)
Labels resolve from the assembler listing's symbol table.
--waits uses build/tb_core_w3.vvp (SRAM_WAIT = 3).
"""
import os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from core_diff import build_rom, dump_spec  # noqa: E402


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
    rom, hexf, wp, pc = build_rom(asm, out)
    syms = symbols(os.path.join(out, name + ".lst"))
    dumpf = os.path.join(out, "rtl.dump")
    extra = []
    for line in open(asm):
        m = re.match(r"\*\s*PLUSARGS\s+(.*)", line)
        if m:
            extra += m.group(1).split()
    r = subprocess.run(["vvp", "-n", vvp, "+rom=" + hexf, "+dump=" + dumpf,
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
