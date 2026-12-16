#!/usr/bin/env python3
"""v6_to_date.py - boot V6 on the RTL testbench until it asks for the date.

Usage (from anywhere): python3 sim/v6_to_date.py [options]
  --stop TEXT       console text that ends the run (default "Year:")
  --maxcycles N     give up after N clocks (default 3000000000)
  --progress N      a status line every N clocks (default 50000000)
  --image FILE      V6 disk image (default $V6DISK, else ~/ti990/v6/v6unix.dsk)
  --icarus          use the Icarus build (sim/build/tb_core_v6.vvp) instead of
                    the Verilator one (sim/build/vl/tb_core_v6), which is about
                    16 times faster and the default when verilator is on PATH
  --vvp FILE        another testbench (.vvp for Icarus, else a binary)
  --pers N          personality code at the hard reset (default 0, the 990/10A;
                    1 runs a 990/12 kernel, with the TTY/EIA console)
Both builds have the clock tick every 100000 clocks (120 Hz at 12 MHz) and
are brought up to date with make before the run.

Runs boot10a with a copy of the image (sim/build/v6run/v6.dsk). Progress
and console output go to the terminal as the run goes (the console also to
sim/build/v6run/console.txt). At the end it writes a short log,
sim/build/v6run/run.log, for later fault-finding:
  RESULT, wall time, git revision, arguments; the final summary (PC, WP, ST,
  lights, error register, disk counts); the last 16 instruction addresses;
  the last 8 progress lines; the console output (last 1000 characters).
Exit status 0 if the stop text was seen.
"""
import argparse, os, shutil, subprocess, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
sys.path.insert(0, HERE)
from core_diff import simcmd  # noqa: E402


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--stop", default="Year:")
    ap.add_argument("--maxcycles", type=int, default=3000000000)
    ap.add_argument("--progress", type=int, default=50000000)
    ap.add_argument("--image", default=os.environ.get("V6DISK", os.path.expanduser("~/ti990/v6/v6unix.dsk")))
    ap.add_argument("--icarus", action="store_true")
    ap.add_argument("--vvp")
    ap.add_argument("--pers", type=int, default=0)
    a = ap.parse_args()
    if len(a.stop.encode()) > 16 or " " in a.stop:
        sys.exit("--stop: at most 16 characters, no spaces")
    if not os.path.exists(a.image):
        sys.exit("no V6 disk image at %s (tools/setup-toolchain.sh --v6 builds it)" % a.image)
    if not a.vvp:
        vl = shutil.which("verilator") and not a.icarus
        a.vvp = os.path.join(HERE, "build", "vl", "tb_core_v6") if vl else \
            os.path.join(HERE, "build", "tb_core_v6.vvp")
        subprocess.run(["make", "-s", "-C", HERE, os.path.relpath(a.vvp, HERE)], check=True,
                       stdout=subprocess.DEVNULL)

    out = os.path.join(HERE, "build", "v6run")
    os.makedirs(out, exist_ok=True)
    disk = os.path.join(out, "v6.dsk")
    con = os.path.join(out, "console.txt")
    log = os.path.join(out, "run.log")
    shutil.copyfile(a.image, disk)
    rev = subprocess.run(["git", "-C", REPO, "describe", "--always", "--dirty"],
                         capture_output=True, text=True).stdout.strip()

    args = simcmd(a.vvp) + ["+rom=" + os.path.join(REPO, "boot10a", "boot10a.hex"),
            "+disk=" + disk, "+conout=" + con, "+pers=%d" % a.pers, "+stopstr=" + a.stop,
            "+maxcycles=%d" % a.maxcycles, "+progress=%d" % a.progress]
    t0 = time.time()
    progress, summary, other = [], [], []
    print("v6_to_date: running; Ctrl-C stops the run and still writes %s" % log, flush=True)
    p = subprocess.Popen(args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                         start_new_session=True)       # Ctrl-C reaches only this script
    try:
        for line in p.stdout:
            line = line.rstrip()
            if line.startswith("tb_core: @"):
                progress.append(line[len("tb_core: "):])
                print("%6.0fs %s" % (time.time() - t0, progress[-1]), flush=True)
            elif line.startswith("tb_core: "):
                summary.append(line[len("tb_core: "):])
            elif line.startswith("blkimg:") and "cannot" not in line and "need" not in line:
                pass                            # the geometry line: not worth the space
            elif "$finish" not in line and line:
                other.append(line)
        p.wait()
        interrupted = False
    except KeyboardInterrupt:
        p.terminate()
        p.wait()
        interrupted = True
    wall = time.time() - t0

    text = open(con, "rb").read().decode("latin-1") if os.path.exists(con) else ""
    seen = bool(summary) and "STOPSTR" in summary[0]
    if interrupted:
        result = "INTERRUPTED"
    elif seen:
        result = "PASS (saw %r)" % a.stop
    elif summary and summary[0].split(",")[1].strip().startswith("0 cycles"):
        result = "FAIL: the testbench ran 0 clocks (check --maxcycles and the build)"
    elif summary:
        result = "FAIL: " + summary[0].split(",")[2].strip()
    else:
        result = "FAIL: no summary from the testbench"
    with open(log, "w") as f:
        f.write("RESULT %s\n" % result)
        f.write("wall %.0fs  rev %s  tb %s  stop %r  maxcycles %d\n" % (
            wall, rev, os.path.relpath(a.vvp, HERE), a.stop, a.maxcycles))
        for s in summary:
            f.write(s + "\n")
        for s in other[-10:]:
            f.write("tb: " + s + "\n")
        if progress:
            f.write("progress (last %d of %d):\n" % (min(8, len(progress)), len(progress)))
            for s in progress[-8:]:
                f.write(" " + s + "\n")
        tail = text[-1000:].replace("\r\n", "\n").replace("\r", "\n")
        f.write("console (%d chars%s):\n%s\n" % (len(text), ", last 1000" if len(text) > 1000 else "",
                                                 tail.encode("unicode_escape").decode("ascii")
                                                 .replace("\\n", "\n").replace("\\t", "\t")))
    print(open(log).read(), end="")
    sys.exit(0 if seen else 1)


if __name__ == "__main__":
    main()
