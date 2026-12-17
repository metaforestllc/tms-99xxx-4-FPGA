#!/usr/bin/env python3
"""core_diff.py - run a core test ROM on sim990 and on the RTL, compare traces.

Usage: core_diff.py [--waits] [--vvp FILE]
  --waits uses build/tb_core_w3.vvp (SRAM_WAIT = 3) instead of build/tb_core.vvp.
  TEST.asm [TEST.asm ...]

For each test (asm990 source, ROM at >FC00 with its LOAD vector at >FFFC):
  1. assemble with asm990 -m 10A and convert to a ROM image and a hex image;
  2. run sim990 -m 10A with WP/PC set from the LOAD vector, register trace on,
     until the program stops (IDLE with mask 0), then dump memory;
  3. run the RTL testbench (tb_core) with the same ROM;
  4. compare per instruction: PC, WP, ST, opcode word, R0-R15 before each
     instruction; then the memory dump.

A test can name the memory to compare with a comment line
    * DUMP >0200 64        (start address, number of words; default >0100 64)
and can ask for a disk and leave out the trace comparison:
    * DISK DS31            a patterned image (sim/mkdisk.py) on the disk at
                           TPCS >F800, level 13, one copy per side; the two
                           copies must be the same afterwards
    * NOTRACE              compare memory (and disk) only: for tests whose
                           instruction stream depends on device timing
    * MODEL 12             990/12 test (decision 66): asm990 and sim990 -m 12,
                           the ROM padded to the 8 KB sim990 loads, and the
                           RTL started in personality code 1 (+pers=1)
    * MODEL 10             990/10 test: asm990 and sim990 -m 10, the RTL
                           started in personality code 2 (+pers=2)
Known, accepted differences from sim990 (spec §13.4) are not filtered yet:
tests avoid them.

Outputs go to sim/build/core/<test>/. Exit status 0 if every test matches.
sim990 and asm990 come from $SIM990 / $ASM990 or PATH (~/ti990/bin).
"""
import os, re, subprocess, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(REPO, "boot10a", "tools"))
from simdrv import Sim  # noqa: E402

TI = os.path.expanduser("~/ti990/bin")
SIM990 = os.environ.get("SIM990") or (os.path.join(TI, "sim990") if os.path.exists(os.path.join(TI, "sim990")) else "sim990")
ASM990 = os.environ.get("ASM990") or (os.path.join(TI, "asm990") if os.path.exists(os.path.join(TI, "asm990")) else "asm990")


def simcmd(tb):
    """Command line start for a testbench: an Icarus .vvp file, or a Verilator
    binary (sim/build/vl/...), which runs directly."""
    return ["vvp", "-n", tb] if tb.endswith(".vvp") else [tb]


def build_rom(asm, out, model="10A"):
    name = os.path.splitext(os.path.basename(asm))[0]
    obj = os.path.join(out, name + ".obj")
    rom = os.path.join(out, name + ".rom")
    hexf = os.path.join(out, name + ".hex")
    subprocess.run([ASM990, "-m", ASM_MODEL.get(model, model), "-I", os.path.dirname(os.path.abspath(asm)),
                    "-l", os.path.join(out, name + ".lst"), "-o", obj, asm],
                   check=True, stdout=subprocess.DEVNULL)
    subprocess.run([sys.executable, os.path.join(REPO, "boot10a", "obj2rom.py"), obj, rom], check=True)
    data = open(rom, "rb").read()
    with open(hexf, "w") as f:
        for i in range(0, len(data), 2):
            f.write("%02X%02X\n" % (data[i], data[i + 1]))
    wp = (data[0x3FC] << 8) | data[0x3FD]
    pc = (data[0x3FE] << 8) | data[0x3FF]
    if model == "12":
        # sim990 -m 12 loads an 8 KB ROM from >1FFC00; the test ROM is the
        # first 1 KB of it.
        open(rom, "wb").write(data + bytes(8192 - len(data)))
    return rom, hexf, wp, pc


PERS = {"12": 1, "10": 2, "99115A": 4}   # MODEL -> personality code at the hard reset
# MODEL -> asm990 -m: the 99115A's instructions assemble as the 990/12's
ASM_MODEL = {"99115A": "12"}


def model_of(asm):
    for line in open(asm):
        m = re.match(r"\*\s*MODEL\s+(\S+)", line)
        if m:
            return m.group(1)
    return "10A"


def directives(asm):
    disk, notrace = None, False
    for line in open(asm):
        m = re.match(r"\*\s*DISK\s+(\S+)", line)
        if m:
            disk = m.group(1)
        if re.match(r"\*\s*NOTRACE\b", line):
            notrace = True
    return disk, notrace


def dump_spec(asm):
    for line in open(asm):
        m = re.match(r"\*\s*DUMP\s+>([0-9A-Fa-f]+)\s+(\d+)", line)
        if m:
            return int(m.group(1), 16), int(m.group(2))
    return 0x0100, 64


def run_sim990(rom, wp, pc, out, lo, words, disk=None, model="10A"):
    trace = os.path.join(out, "sim990.trace")
    if os.path.exists(trace):
        os.remove(trace)
    s = Sim([SIM990, "-m", model, "-s", "512K", "-r", rom], log=os.path.join(out, "sim990.log"))
    s.expect(r"\n: ")
    cmds = ["w >%04X" % wp, "p >%04X" % pc, "tr 0 %s" % trace]
    if disk:
        cmds.insert(0, "a d0 >F800 13 %s" % os.path.relpath(disk))   # sim990 truncates long names
    for cmd in cmds:
        s.send(cmd + "\r")
        s.expect(r"\n: ")
    s.send("g\r")
    s.expect(r":\(g\) ", timeout=60)
    s.send("d >%04X %d\r" % (lo, 2 * words))
    m = s.expect(r"((?:[0-9A-F]{6}  .*\n)+)\n: ")
    dump = {}
    for line in m.group(1).splitlines():
        f = line.split()
        a = int(f[0], 16)
        for j, w in enumerate(f[1:9]):
            if re.fullmatch(r"[0-9A-F]{4}", w):
                dump[a + 2 * j] = int(w, 16)
    s.send("tr\r")
    s.expect(r"\n: ")
    s.send("q\r")
    time.sleep(0.3)
    s.close()
    return parse_sim990_trace(trace), dump


def parse_sim990_trace(path):
    rows, regs = [], []
    for line in open(path):
        if line.startswith("R"):
            regs += [int(x, 16) for x in re.findall(r"R\d\d ([0-9A-F]{4})", line)]
            continue
        m = re.match(r"([0-9A-F]{4}) [0-9A-F]{6} ([0-9A-F]{4}) ([0-9A-F]{4}):\s+([0-9A-F]{4})", line)
        if m:
            pc, wp, st, op = (int(m.group(i), 16) for i in range(1, 5))
            rows.append((pc, wp, st, op, tuple(regs)))
            regs = []
    return rows


def run_rtl(vvp, hexf, out, lo, words, disk=None, model="10A"):
    trace = os.path.join(out, "rtl.trace")
    dumpf = os.path.join(out, "rtl.dump")
    args = simcmd(vvp) + ["+rom=" + hexf, "+trace=" + trace, "+dump=" + dumpf,
            "+dumplo=%04X" % lo, "+dumpwords=%d" % words]
    if disk:
        args.append("+disk=" + disk)
    if model in PERS:
        args.append("+pers=%d" % PERS[model])
    r = subprocess.run(args, capture_output=True, text=True)
    open(os.path.join(out, "rtl.log"), "w").write(r.stdout + r.stderr)
    rows = []
    for line in open(trace):
        f = line.split()
        v = [int(x, 16) if "X" not in x else None for x in f]
        rows.append((v[0], v[1], v[2], v[3], tuple(v[4:20])))
    dump = {}
    for line in open(dumpf):
        a, w = line.split()
        dump[int(a, 16)] = int(w, 16)
    summary = [l[len("tb_core: "):] for l in r.stdout.splitlines() if l.startswith("tb_core:")]
    return rows, dump, "; ".join(summary) if summary else "(no summary)"


def fmt(row):
    pc, wp, st, op, regs = row
    return "PC=%04X WP=%04X ST=%04X OP=%04X  %s" % (
        pc, wp, st, op, " ".join("%04X" % r if r is not None else "XXXX" for r in regs))


def compare_disks(name, fa, fb):
    a, b = open(fa, "rb").read(), open(fb, "rb").read()
    if a == b:
        return True
    i = next((i for i in range(min(len(a), len(b))) if a[i] != b[i]), min(len(a), len(b)))
    blk = (i - 16) // 288 if i >= 16 else -1
    print("  %s: disk images differ at byte %d (block %d): sim990 %s, RTL %s" % (
        name, i, blk, a[i:i + 4].hex(), b[i:i + 4].hex()))
    return False


def compare(name, a, b, da, db, notrace=False):
    """a = sim990, b = RTL"""
    if notrace:
        a = b = []
    n = min(len(a), len(b))
    for i in range(n):
        if a[i] != b[i]:
            print("  %s: first difference at instruction %d" % (name, i))
            for j in range(max(0, i - 2), i):
                print("    both   " + fmt(a[j]))
            print("    sim990 " + fmt(a[i]))
            print("    rtl    " + fmt(b[i]))
            return False
    if len(a) != len(b):
        print("  %s: traces agree for %d instructions, then sim990 has %d and RTL %d" % (name, n, len(a), len(b)))
        return False
    for addr in sorted(da):
        if addr not in db:
            continue                    # sim990 rounds the dump up to whole lines
        if db.get(addr) != da[addr]:
            print("  %s: memory differs at >%04X: sim990 %04X, RTL %s" % (
                name, addr, da[addr], "%04X" % db[addr] if addr in db else "missing"))
            return False
    return True


def main():
    args = sys.argv[1:]
    waits = "--waits" in args
    args = [a for a in args if a != "--waits"]
    vvp = os.path.join(HERE, "build", "tb_core_w3.vvp" if waits else "tb_core.vvp")
    if "--vvp" in args:
        i = args.index("--vvp")
        vvp = args[i + 1]
        del args[i:i + 2]
    ok_all = True
    for asm in args:
        name = os.path.splitext(os.path.basename(asm))[0]
        out = os.path.join(HERE, "build", "core", name)
        os.makedirs(out, exist_ok=True)
        lo, words = dump_spec(asm)
        disk, notrace = directives(asm)
        da_img = db_img = None
        if disk:
            sys.path.insert(0, HERE)
            import mkdisk
            da_img = os.path.join(out, "sim990.dsk")
            db_img = os.path.join(out, "rtl.dsk")
            mkdisk.make(disk, da_img)
            mkdisk.make(disk, db_img)
        model = model_of(asm)
        rom, hexf, wp, pc = build_rom(asm, out, model)
        a, da = run_sim990(rom, wp, pc, out, lo, words, da_img, model)
        b, db, summary = run_rtl(vvp, hexf, out, lo, words, db_img, model)
        ok = compare(name, a, b, da, db, notrace) and "violations" not in summary
        if disk:
            ok = compare_disks(name, da_img, db_img) and ok
        print("%s: %s (%d instructions; rtl: %s)" % (name, "MATCH" if ok else "DIFFER", len(a), summary))
        ok_all &= ok
    sys.exit(0 if ok_all else 1)


if __name__ == "__main__":
    main()
