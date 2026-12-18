#!/usr/bin/env python3
"""fp99rom.py - the 99115A's floating point (and CR, MM) against the 99110A's
own Macrostore ROM, docs/macrorom.bin, run on the RTL (docs/99110a-macrorom.md
"Still to check"; the design is Claude's).

sw/rtl/fp99rom.asm loads the ROM into Macrostore and runs each case twice
from the same state: natively, in the core's FPU under code 4, and through
the ROM's handler. This script makes the cases, runs batches on the
Verilator tb_core in parallel and compares all nine result words (FPA,
status, the operand buffers).

Usage: fp99rom.py [--seed N] [--batches N] [--per N] [--vvp FILE] [--model]

--model compares sim/fp99model.py (the ROM as Claude reads it) with the ROM
instead of the FPU.
"""
import os, random, subprocess, sys
from collections import Counter, defaultdict
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
sys.path.insert(0, HERE)
from core_diff import build_rom, simcmd  # noqa: E402
import fp99model  # noqa: E402

ASM = os.path.join(REPO, "sw", "rtl", "fp99rom.asm")
ROM = os.path.join(REPO, "docs", "macrorom.bin")
OUT = os.path.join(HERE, "build", "fp99rom")

F6 = {"AR": 0x0C40, "CIR": 0x0C80, "SR": 0x0CC0, "MR": 0x0D00, "DR": 0x0D40,
      "LR": 0x0D80, "STR": 0x0DC0}
F7 = {"CRI": 0x0C00, "NEGR": 0x0C02, "CRE": 0x0C04, "CER": 0x0C06}
F11 = {"CR": 0x0301, "MM": 0x0302}
NAMES = {v: k for d in (F6, F7, F11) for k, v in d.items()}


def real(r, kind):
    """A single-precision value as two words: kind normal, unnorm, zero, big,
    small (exponents near the ends), one (around 1)."""
    s = r.getrandbits(1) << 15
    if kind == "zero":
        return 0, 0
    if kind == "dirty":                             # fraction 0, sign or exponent not
        return s | (r.randrange(128) << 8), 0
    if kind == "hionly":                            # high word 0, low word not
        return 0, r.getrandbits(16)
    if kind == "unnorm":
        f = r.getrandbits(20) | (r.getrandbits(1) << r.randrange(20))
        e = r.randrange(128)
    else:
        f = r.getrandbits(24) | 0x100000
        if f >> 20 == 0:
            f |= 0x100000
        e = {"normal": r.randrange(128), "big": r.randrange(120, 128),
             "small": r.randrange(0, 8), "one": r.randrange(62, 67)}[kind]
        if r.random() < 0.15:                       # fractions with long runs
            f = (f & 0xF00000) | (0x0FFFFF if r.random() < 0.5 else 0)
    w = s | (e << 8) | (f >> 16)
    return w, f & 0xFFFF


def int32(r):
    k = r.random()
    if k < 0.2:
        v = r.randrange(-300, 300)
    elif k < 0.3:
        v = r.choice([0x7FFFFFFF, -0x80000000, 0x7FFFFF80, -0x7FFFFF80, 1 << 24, -(1 << 24),
                      (1 << 24) + 1, 0x00FFFFFF, -0x00FFFFFF])
    else:
        v = r.getrandbits(r.randrange(1, 33))
        if r.random() < 0.5:
            v = -v
        v = max(-0x80000000, min(0x7FFFFFFF, v))
    v &= 0xFFFFFFFF
    return v >> 16, v & 0xFFFF


KINDS = ["normal"] * 6 + ["zero", "unnorm", "big", "small", "one", "one", "dirty", "hionly"]


def case(r, op):
    st = r.getrandbits(5) << 11
    a = real(r, r.choice(KINDS))
    b = real(r, r.choice(KINDS))
    c = real(r, r.choice(KINDS))
    name = NAMES[op]
    if name == "CER":
        a = int32(r)
    if name == "CIR":
        b = (int32(r)[1] if r.random() < 0.5 else r.randrange(-40, 40) & 0xFFFF, r.getrandbits(16))
    if name in ("CRI", "CRE") and r.random() < 0.5:
        # values near the integer ranges: exponents 64+4, 64+5 and 64+8, 64+9
        e = r.choice([68, 69, 72, 73, 65, 66, 64])
        f = r.getrandbits(24) | 0x100000
        a = ((r.getrandbits(1) << 15) | (e << 8) | (f >> 16), f & 0xFFFF)
    if name == "MM":
        b, c = int32(r), int32(r)
    op1 = op | 0x16 if name in F6 else op
    op2 = 0x05D6 if name in F11 else 0x1000
    return [op1, op2, st, a[0], a[1], b[0], b[1], c[0], c[1], 0]


def batch(i, cases, vvp, prog_hex):
    d = os.path.join(OUT, "b%02d" % i)
    os.makedirs(d, exist_ok=True)
    rom = open(ROM, "rb").read()
    ram = os.path.join(d, "ram.hex")
    with open(ram, "w") as f:
        f.write("@7E00\n" + open(prog_hex).read())
        f.write("@0800\n" + "".join("%02X%02X\n" % (rom[j], rom[j + 1]) for j in range(0, 1024, 2)))
        f.write("@0A00\n%04X\n" % len(cases))
        f.write("@0A08\n" + "".join("%04X\n" % w for c in cases for w in c))
    dump = os.path.join(d, "dump.txt")
    r = subprocess.run(simcmd(vvp) + ["+rom=" + prog_hex, "+pers=4", "+ram=" + ram,
                       "+nmi_at=150000", "+maxcycles=400000000", "+dump=" + dump,
                       "+dumplo=8000", "+dumpwords=%d" % (20 * len(cases))],
                       capture_output=True, text=True)
    log = r.stdout + r.stderr
    open(os.path.join(d, "log.txt"), "w").write(log)
    if " IDLE," not in log:
        return None, log
    mem = {}
    for line in open(dump):
        a, w = line.split()
        mem[int(a, 16)] = int(w, 16)
    res = []
    for k in range(len(cases)):
        base = 0x8000 + 40 * k
        res.append(([mem[base + 2 * j] for j in range(9)], [mem[base + 20 + 2 * j] for j in range(9)]))
    return res, log


def main():
    args = sys.argv[1:]
    seed = int(args[args.index("--seed") + 1]) if "--seed" in args else 1
    nb = int(args[args.index("--batches") + 1]) if "--batches" in args else 10
    per = int(args[args.index("--per") + 1]) if "--per" in args else 600
    model = "--model" in args
    vvp = args[args.index("--vvp") + 1] if "--vvp" in args else os.path.join(HERE, "build", "vl", "tb_core")
    os.makedirs(OUT, exist_ok=True)
    _, prog_hex, _, _ = build_rom(ASM, OUT, "99115A")
    r = random.Random(seed)
    ops = list(NAMES)
    allc = [[case(r, r.choice(ops)) for _ in range(per)] for _ in range(nb)]
    with ThreadPoolExecutor(10) as ex:
        outs = list(ex.map(lambda i: batch(i, allc[i], vvp, prog_hex), range(nb)))
    total = Counter()
    bad = defaultdict(list)
    for i, (res, log) in enumerate(outs):
        if res is None:
            print("batch %d did not end in IDLE:\n%s" % (i, log[-600:]))
            sys.exit(1)
        for c, (nat, rom) in zip(allc[i], res):
            name = NAMES.get(c[0]) or NAMES[c[0] & 0xFFC0]
            total[name] += 1
            if model:
                nat = fp99model.step(*c[:9])
            if nat != rom:
                bad[name].append((c, nat, rom))
    nbad = sum(len(v) for v in bad.values())
    for name in sorted(total):
        print("%-5s %5d cases, %4d differ" % (name, total[name], len(bad[name])))
    f = open(os.path.join(OUT, "diffs.txt"), "w")
    for name in sorted(bad):
        for c, nat, rom in bad[name]:
            f.write("%-5s ST %04X  A %04X %04X  B %04X %04X  C %04X %04X\n" % (name, c[2], *c[3:9]))
            f.write("   native R0R1 %04X %04X ST %04X  src %04X %04X  dst %s\n" % (nat[0], nat[1], nat[2], nat[3], nat[4], " ".join("%04X" % w for w in nat[5:])))
            f.write("   ROM    R0R1 %04X %04X ST %04X  src %04X %04X  dst %s\n" % (rom[0], rom[1], rom[2], rom[3], rom[4], " ".join("%04X" % w for w in rom[5:])))
    f.close()
    print("%d cases, %d differ%s" % (sum(total.values()), nbad, " (build/fp99rom/diffs.txt)" if nbad else ""))
    sys.exit(1 if nbad else 0)


if __name__ == "__main__":
    main()
