#!/usr/bin/env python3
"""top_rtl.py - the board's system (rtl/tms99k_top.v) on pin-level models.

Usage: top_rtl.py [--date] [--vvp FILE | --bin FILE] [--keys TEXT] [IMAGE]

The V6 disk image (default $V6DISK, else ~/ti990/v6/v6unix.dsk) is put on a
card file with tools/sdimg.py, and tb/tb_top.v runs the system from reset:
sdspi starts the card over SPI and reads the volume header, then the core
leaves reset and runs boot10a.
  default  (Icarus, build/top/tb_top_m3.vvp): M3 over the pins: boot10a
           loads uboot and uboot enters the Unix loader at >8000
  --date   (Verilator, build/vl/tb_top): V6 boots to "Year:" on the UART pin
  --keys   console input for the BIOS (escapes such as \r), one key every
           5,000,000 clocks from clock 5,000,000 (make top-bios12)
Checks: the stop was reached, the card started with a valid volume, and the
SD card model (and, under Icarus, the SRAM model) saw no protocol or timing
violation, and no console framing error. Exit status 0 on PASS.
"""
import os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
OUT = os.path.join(HERE, "build", "top")


def main():
    args = sys.argv[1:]
    date = "--date" in args
    if date:
        args.remove("--date")
    sim = None
    keys = None
    if "--keys" in args:
        i = args.index("--keys")
        keys = args[i + 1].encode().decode("unicode_escape").encode("latin-1")
        del args[i:i + 2]
    for opt in ("--vvp", "--bin"):
        if opt in args:
            i = args.index(opt)
            sim = args[i + 1]
            del args[i:i + 2]
    if sim is None:
        sim = os.path.join(HERE, "build", "vl", "tb_top") if date else \
              os.path.join(OUT, "tb_top_m3.vvp")
    image = args[0] if args else os.environ.get("V6DISK", os.path.expanduser("~/ti990/v6/v6unix.dsk"))
    if not os.path.exists(image):
        sys.exit("top: no V6 disk image at %s (tools/setup-toolchain.sh --v6 builds it)" % image)
    os.makedirs(OUT, exist_ok=True)
    card = os.path.join(OUT, "v6.card")
    r = subprocess.run([sys.executable, os.path.join(REPO, "tools", "sdimg.py"), "write",
                        "--no-verify", image, card], capture_output=True, text=True)
    if r.returncode:
        sys.exit("top: sdimg.py failed:\n" + r.stdout + r.stderr)

    if date:
        what = 'V6 boots to "Year:" over the pins'
        plus = ["+stopstr=Year: ", "+maxcycles=400000000"]
        want = "STOPSTR"
    else:
        what = "M3 over the pins: uboot enters the Unix loader at >8000"
        plus = ["+stoppc=8000", "+maxcycles=3000000"]
        want = "STOPPC"
    if keys:
        kf = os.path.join(OUT, "keys.txt")
        open(kf, "wb").write(keys)
        plus += ["+conin=" + kf, "+conin_at=5000000", "+rxgap=5000000"]
    cmd = ([sim] if not sim.endswith(".vvp") else ["vvp", "-n", sim]) + ["+card=" + card] + plus
    r = subprocess.run(cmd, cwd=HERE, capture_output=True, text=True)
    log = r.stdout + r.stderr
    with open(os.path.join(OUT, "date.log" if date else "m3.log"), "w") as f:
        f.write(log)
    summ = [l for l in log.splitlines() if l.startswith("tb_top:") and not l.startswith("tb_top: @")]
    console = "".join(l + "\n" for l in log.splitlines()
                      if not l.startswith("tb_top:") and not l.startswith("- ") and l)
    get = lambda pat: (re.search(pat, log) or [None, None])[1]
    ok = (want in log and get(r"volume (\d)") == "1" and get(r"violations (\d+)") == "0"
          and get(r"framing (\d)") == "0" and get(r"sram violations (\d+)") in (None, "0"))
    if date:
        ok = ok and "Year:" in console
        print("console:\n  " + "\n  ".join(console.strip().splitlines()[-4:]))
    for l in summ:
        print("  " + l)
    print("top: %s: %s" % (what, "PASS" if ok else "FAIL"))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
