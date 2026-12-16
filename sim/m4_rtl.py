#!/usr/bin/env python3
"""m4_rtl.py - milestone M4 (spec §14): V6 boots on the RTL and passes the
smoke test that boot10a/tools/v6smoke.py runs on sim990.

Usage (from anywhere): python3 sim/m4_rtl.py [options]
  --maxcycles N     give up after N clocks (default 15000000000)
  --progress N      a status line every N clocks (default 100000000)
  --stall N         stop if output stops matching for N clocks while the
                    script waits (default 6000000000; make, which
                    compiles romans.c, took over 1500000000)
  --image FILE      V6 disk image (default $V6DISK, else ~/ti990/v6/v6unix.dsk);
                    it needs the console-only /etc/ttys (boot10a/README.md)
  --icarus          use the Icarus build instead of Verilator (much slower)
  --vvp FILE        another testbench (.vvp for Icarus, else a binary)
  --pers N          personality code at the hard reset (default 0, the 990/10A;
                    1 runs a 990/12 kernel, with the TTY/EIA console)
  --out DIR         output directory (default sim/build/m4)

The console dialogue runs inside the simulation (tb_core +script=): answer the
date prompts, log in as root, then for each command send it and wait for the
next "# " prompt; stop after the last. Lines go at 115,200 baud (at 100 MHz),
paced by the 9902 as on the board (decision 54). Afterwards each command's output is
checked against the same patterns as v6smoke.py.

Writes sim/build/m4/console.txt as the run goes and, at the end, a short log
sim/build/m4/run.log: RESULT, wall time, revision, testbench; one line per
command (ok/BAD/not reached); the final summary and script step; the last 16
instruction addresses; the last 8 progress lines; the last 1500 console
characters. Exit status 0 if every command gave the expected output.
"""
import argparse, os, re, shutil, subprocess, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
sys.path.insert(0, HERE)
from core_diff import simcmd  # noqa: E402

# The same dialogue and checks as boot10a/tools/v6smoke.py.
DATE = [("Year:", "2026"), ("Month:", "12"), ("Day:", "10"), ("Hour:", "3"), ("Minute:", "0")]
STEPS = [
    ("ls /",                         r"unix"),
    ("date",                         r"2026"),
    ("cd /home/guest",               None),
    ("cc -o /tmp/hello hello.c",     None),
    ("/tmp/hello",                   r"Hello World!"),
    ("make",                         r"romans"),
    ("echo MMXIV >/tmp/r; echo III >>/tmp/r; ./romans </tmp/r",  r"2014 \+ 3 = 2017"),
    ("ps",                           r"PID|TTY|sh"),
    ("sync",                         None),
]


RXGAP = 8680                    # clocks per character: 115,200 baud at 100 MHz (con_uart's default)


def script():
    """Script records for tb_core +script= (see tb/tb_core.v). Each answer and
    command goes as a whole line: the testbench offers a character only when
    the 9902 has taken the last one, as the console bridge's FIFO does
    (decision 54), so nothing is lost however fast it is sent."""
    rec = []

    def wait(s):
        b = s.encode()
        assert len(b) <= 16
        rec.extend([0x01, len(b)] + list(b))

    def send(s):
        b = s.encode()
        assert len(b) <= 255
        rec.extend([0x02, len(b)] + list(b))

    for prompt, val in DATE:
        wait(prompt)
        send(val + "\r")
    wait("login:")
    send("root\r")
    wait("Password:")
    send("root\r")
    wait("# ")
    for cmd, _ in STEPS:
        send(cmd + "\r")
        wait("\n# ")
    rec.append(0x03)
    return rec


def check(text):
    """Per-command results from the console text: (cmd, status, last line)."""
    out = []
    t = text.replace("\r", "")
    pos = t.find("# ", t.find("Password:") + 1) if "Password:" in t else -1
    for cmd, want in STEPS:
        if pos < 0:
            out.append((cmd, "not reached", ""))
            continue
        e = t.find(cmd, pos)
        if e < 0:
            out.append((cmd, "not reached", ""))
            pos = -1
            continue
        start = t.find("\n", e)
        end = t.find("\n# ", start) if start >= 0 else -1
        if end < 0:
            out.append((cmd, "no prompt after it", t[start + 1:].strip()[-60:] if start >= 0 else ""))
            pos = -1
            continue
        body = t[start + 1:end]
        good = want is None or re.search(want, body) is not None
        last = body.strip().splitlines()[-1][:60] if body.strip() else ""
        out.append((cmd, "ok" if good else "BAD", last))
        pos = end + 1
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--maxcycles", type=int, default=15000000000)
    ap.add_argument("--progress", type=int, default=100000000)
    ap.add_argument("--stall", type=int, default=6000000000)
    ap.add_argument("--image", default=os.environ.get("V6DISK", os.path.expanduser("~/ti990/v6/v6unix.dsk")))
    ap.add_argument("--icarus", action="store_true")
    ap.add_argument("--vvp")
    ap.add_argument("--pers", type=int, default=0)
    ap.add_argument("--out", help="output directory (default sim/build/m4)")
    a = ap.parse_args()
    if not os.path.exists(a.image):
        sys.exit("no V6 disk image at %s (tools/setup-toolchain.sh --v6 builds it)" % a.image)
    if not a.vvp:
        vl = shutil.which("verilator") and not a.icarus
        a.vvp = os.path.join(HERE, "build", "vl", "tb_core_v6") if vl else \
            os.path.join(HERE, "build", "tb_core_v6.vvp")
        subprocess.run(["make", "-s", "-C", HERE, os.path.relpath(a.vvp, HERE)], check=True,
                       stdout=subprocess.DEVNULL)

    out = a.out or os.path.join(HERE, "build", "m4")
    os.makedirs(out, exist_ok=True)
    disk = os.path.join(out, "v6.dsk")
    con = os.path.join(out, "console.txt")
    scr = os.path.join(out, "script.hex")
    log = os.path.join(out, "run.log")
    shutil.copyfile(a.image, disk)
    with open(scr, "w") as f:
        rec = script()
        f.write("".join("%02X\n" % b for b in rec + [0] * (65536 - len(rec))))   # full length: no $readmemh warning
    rev = subprocess.run(["git", "-C", REPO, "describe", "--always", "--dirty"],
                         capture_output=True, text=True).stdout.strip()

    args = simcmd(a.vvp) + ["+rom=" + os.path.join(REPO, "boot10a", "boot10a.hex"),
                            "+disk=" + disk, "+conout=" + con, "+pers=%d" % a.pers, "+script=" + scr,
                            "+rxgap=%d" % RXGAP, "+scrstall=%d" % a.stall,
                            "+maxcycles=%d" % a.maxcycles,
                            "+progress=%d" % a.progress]
    t0 = time.time()
    progress, summary, other = [], [], []
    print("m4: running on %s; Ctrl-C stops the run and still writes %s" % (
        os.path.relpath(a.vvp, HERE), log), flush=True)
    p = subprocess.Popen(args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                         start_new_session=True)
    interrupted = False
    try:
        for line in p.stdout:
            line = line.rstrip()
            if line.startswith("tb_core: @"):
                progress.append(line[len("tb_core: "):])
                print("%6.0fs %s" % (time.time() - t0, progress[-1]), flush=True)
            elif line.startswith("tb_core: "):
                summary.append(line[len("tb_core: "):])
            elif line.startswith("blkimg:") and "cannot" not in line and "need" not in line:
                pass
            elif "$finish" not in line and line:
                other.append(line)
        p.wait()
    except KeyboardInterrupt:
        p.terminate()
        p.wait()
        interrupted = True
    wall = time.time() - t0

    text = open(con, "rb").read().decode("latin-1") if os.path.exists(con) else ""
    results = check(text)
    all_ok = all(s == "ok" for _, s, _ in results)
    if interrupted:
        result = "INTERRUPTED"
    elif all_ok:
        result = "PASS"
    else:
        nok = sum(s == "ok" for _, s, _ in results)
        stop = summary[0].split(",")[2].strip() if summary else "no summary"
        result = "FAIL: %d of %d commands ok; run ended %s" % (nok, len(results), stop)
    with open(log, "w") as f:
        f.write("RESULT %s\n" % result)
        f.write("wall %.0fs  rev %s  tb %s  stall %d  maxcycles %d\n" % (
            wall, rev, os.path.relpath(a.vvp, HERE), a.stall, a.maxcycles))
        for cmd, s, last in results:
            f.write("%-11s %-28s %s\n" % (s, cmd[:28], last))
        for s in summary:
            f.write(s + "\n")
        for s in other[-10:]:
            f.write("tb: " + s + "\n")
        if progress:
            f.write("progress (last %d of %d):\n" % (min(8, len(progress)), len(progress)))
            for s in progress[-8:]:
                f.write(" " + s + "\n")
        tail = text[-1500:].replace("\r\n", "\n").replace("\r", "\n")
        f.write("console (%d chars%s):\n%s\n" % (len(text), ", last 1500" if len(text) > 1500 else "",
                                                 tail.encode("unicode_escape").decode("ascii")
                                                 .replace("\\n", "\n").replace("\\t", "\t")))
    print(open(log).read(), end="")
    sys.exit(0 if all_ok and not interrupted else 1)


if __name__ == "__main__":
    main()
