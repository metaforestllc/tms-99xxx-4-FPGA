#!/usr/bin/env python3
"""privtest_rtl.py - M2: run sim990-tests/privtest.asm on the RTL and check
its results against the spec (decisions 11 and 15; docs/rtl1-core-spec.md
§7, §13.4), not against sim990, which differs here on purpose.

Usage: privtest_rtl.py [--vvp FILE]

privtest runs six user-mode tests; the level-2 trap (or, for T6, the XOP
that follows) enters a handler that records per test, at >0200 + 8n:
saved PC, saved ST, error register, probe word. It writes >D0DE to >01FC
and loops at HANG, where the testbench is stopped.
"""
import os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
sys.path.insert(0, HERE)
from core_diff import build_rom, simcmd  # noqa: E402

# Expected records with CRUIN990 = 0 (the 10A state of the metaregister).
#        name  saved PC  saved ST  error   probe    what the probe is
EXPECT = [
    ("T1", 0xFC9C, 0x010F, 0x4002, 0x0000, "R0; LIMI: mask not loaded, PC = next instruction"),
    ("T2", 0xFCA2, 0x010F, 0x4002, 0x0000, "R0; LDS @>0300: map 2 not loaded, PC = next instruction"),
    ("T3", 0xFCA6, 0x010F, 0x4002, 0x0302, "R5; LDS *R5+: autoincrement done (decision 11)"),
    ("T4", 0xFCAC, 0x010F, 0x4002, 0x5555, "DEST; STCR to >1FC0: nothing stored, ST unchanged (§7.2)"),
    ("T5", 0xFCB0, 0x210F, 0x4002, 0x0302, "R5; LDCR *R5+ to >1FA0: operand read, EQ from it, no write"),
    ("T6", 0xFCB8, 0x0100, 0x4002, 0x0000, "R0; LIMI at mask 0: no trap, the XOP after it enters"),
]


def main():
    args = sys.argv[1:]
    vvp = os.path.join(HERE, "build", "tb_core.vvp")
    if "--vvp" in args:
        vvp = args[args.index("--vvp") + 1]
    asm = os.path.join(REPO, "sim990-tests", "privtest.asm")
    out = os.path.join(HERE, "build", "privtest")
    os.makedirs(out, exist_ok=True)
    rom, hexf, wp, pc = build_rom(asm, out)
    lst = open(os.path.join(out, "privtest.lst")).read()
    m = re.search(r"^([0-9A-F]{4}) 10FF\s+\d+\s+HANG\s", lst, re.M)
    if not m:
        sys.exit("privtest_rtl: HANG not found in the listing")
    hang = int(m.group(1), 16)
    dumpf = os.path.join(out, "rtl.dump")
    r = subprocess.run(simcmd(vvp) + ["+rom=" + hexf, "+dump=" + dumpf,
                        "+dumplo=01FC", "+dumpwords=32", "+stoppc=%04X" % hang],
                       capture_output=True, text=True)
    open(os.path.join(out, "rtl.log"), "w").write(r.stdout + r.stderr)
    mem = {}
    for line in open(dumpf):
        a, w = line.split()
        mem[int(a, 16)] = int(w, 16)
    summary = [l for l in r.stdout.splitlines() if l.startswith("tb_core:")]
    ok = "STOPPC" in (summary[0] if summary else "")
    if not ok:
        print("privtest: did not reach HANG >%04X: %s" % (hang, summary))
    if mem.get(0x01FC) != 0xD0DE or mem.get(0x01FE) != 6:
        print("privtest: end marker >%04X, TESTNO %s" % (mem.get(0x01FC, 0), mem.get(0x01FE)))
        ok = False
    for n, (name, epc, est, eerr, eprb, what) in enumerate(EXPECT):
        a = 0x0200 + 8 * n
        got = (mem[a], mem[a + 2], mem[a + 4], mem[a + 6])
        want = (epc, est, eerr, eprb)
        good = got == want
        ok &= good
        print("  %s %-4s PC=%04X ST=%04X ERR=%04X probe=%04X  %s%s" % (
            name, "ok" if good else "FAIL", *got, what,
            "" if good else "  (expected PC=%04X ST=%04X ERR=%04X probe=%04X)" % want))
    print("privtest: %s" % ("PASS" if ok else "FAIL"))
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
