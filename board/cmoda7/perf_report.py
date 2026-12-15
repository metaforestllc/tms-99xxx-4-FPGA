#!/usr/bin/env python3
"""perf_report.py - instruction timing from the perf ILA build.

Usage: perf_report.py CSV [CSV...] [--top N] [--mhz MHZ]

Each CSV is a capture by ila_run.tcl in mode perf or perfload: one sample per
instruction, with its address (p_pc), opcode word (p_ir), clocks (p_clk: from
its decode to the next instruction's decode, so its execution plus the next
fetch and any interrupt context switch), the core's memory accesses (p_acc),
workspace reads answered by the cache (p_hit) and whether it idled (p_idle).

Prints the totals, then the instructions that take the most time, grouped by
mnemonic and addressing modes (R register, *R indirect, *R+ autoincrement,
@ symbolic or indexed). Records that idled are counted apart: their clocks
are waiting, not execution.
"""
import csv, sys, collections

MODES = ["R", "*R", "@", "*R+"]


def decode(ir):
    """Mnemonic and operand modes of a 990/10A opcode word."""
    ts, td = (ir >> 4) & 3, (ir >> 10) & 3
    if ir >= 0x4000:
        names = ["SZC", "SZCB", "S", "SB", "C", "CB", "A", "AB", "MOV", "MOVB", "SOC", "SOCB"]
        return "%s %s,%s" % (names[(ir >> 12) - 4], MODES[ts], MODES[td])
    if ir >= 0x2000:
        names = ["COC", "CZC", "XOR", "XOP", "LDCR", "STCR", "MPY", "DIV"]
        return "%s %s" % (names[(ir >> 10) & 7], MODES[ts])
    if ir >= 0x1000:
        names = ["JMP", "JLT", "JLE", "JEQ", "JHE", "JGT", "JNE", "JNC",
                 "JOC", "JNO", "JL", "JH", "JOP", "SBO", "SBZ", "TB"]
        return names[(ir >> 8) & 15]
    if ir >= 0x0800:
        names = ["SRA", "SRL", "SLA", "SRC"]
        return names[(ir >> 8) & 3] + (" R0" if (ir >> 4) & 15 == 0 else "")
    if ir >= 0x0400:
        names = ["BLWP", "B", "X", "CLR", "NEG", "INV", "INC", "INCT",
                 "DEC", "DECT", "BL", "SWPB", "SETO", "ABS", "LDS", "LDD"]
        return "%s %s" % (names[(ir >> 6) & 15], MODES[ts])
    if ir >= 0x0200:
        names = ["LI", "AI", "ANDI", "ORI", "CI", "STWP", "STST", "LWPI",
                 "LIMI", "LMF", "IDLE", "RSET", "RTWP", "CKON", "CKOF", "LREX"]
        return names[(ir >> 5) & 15]
    return ">%04X" % ir


def col(header, name):
    for i, h in enumerate(header):
        if h.split("/")[-1].split("[")[0].endswith(name):
            return i
    sys.exit("perf_report: no column %s in %s" % (name, header))


def main():
    args = sys.argv[1:]
    top, mhz = 30, 100.0
    if "--top" in args:
        i = args.index("--top"); top = int(args[i + 1]); del args[i:i + 2]
    if "--mhz" in args:
        i = args.index("--mhz"); mhz = float(args[i + 1]); del args[i:i + 2]
    if not args:
        sys.exit(__doc__)
    groups = collections.defaultdict(lambda: [0, 0, 0, 0])     # count, clocks, accesses, hits
    n = clk = acc = hit = 0
    idle_n = idle_clk = 0
    for path in args:
        rows = list(csv.reader(open(path)))
        h = rows[0]
        c_ir, c_clk, c_acc, c_hit, c_idle = (col(h, x) for x in ("p_ir", "p_clk", "p_acc", "p_hit", "p_idle"))
        first = True
        for r in rows[2:]:
            if first:                       # the record before the first is partial
                first = False
                continue
            ir, k, a, w, idl = (int(r[i], 16) for i in (c_ir, c_clk, c_acc, c_hit, c_idle))
            if idl:
                idle_n += 1; idle_clk += k
                continue
            g = groups[decode(ir)]
            g[0] += 1; g[1] += k; g[2] += a; g[3] += w
            n += 1; clk += k; acc += a; hit += w
    if n == 0:
        sys.exit("perf_report: no records")
    print("%d instructions (and %d that idled, %d clocks waiting)" % (n, idle_n, idle_clk))
    print("%.1f clocks per instruction, %.2f million instructions a second at %g MHz"
          % (clk / n, mhz / (clk / n), mhz))
    print("%.2f memory accesses per instruction, %.2f of them workspace reads from the cache"
          % (acc / n, hit / n))
    print()
    print("%-18s %7s %6s %7s %6s %6s %6s" % ("instruction", "count", "%count", "clocks", "%time", "acc", "hits"))
    for name, (c, k, a, w) in sorted(groups.items(), key=lambda x: -x[1][1])[:top]:
        print("%-18s %7d %5.1f%% %7.1f %5.1f%% %6.2f %6.2f"
              % (name, c, 100.0 * c / n, k / c, 100.0 * k / clk, a / c, w / c))


if __name__ == "__main__":
    main()
