#!/usr/bin/env bash
# setup-toolchain.sh - rebuild the 990 tool environment for this project.
#
#   tools/setup-toolchain.sh          asm990, lnk990, sim990 + the boot10a ROM and the BIOS
#   tools/setup-toolchain.sh --v6     also V6 Unix 1.3.1 for the 990/10A + TMS9902, and its
#                                     990/12 + TTY/EIA build (v6unix12.dsk, personality 1)
#                                     and 990/10 + TTY/EIA build (v6unix10.dsk, personality 2)
#                                     (cross C compiler, patched kernel, disk image)
#
# Installs into $TI990_HOME (default ~/ti990):
#   $TI990_HOME/src/        downloaded tarballs, unpacked
#   $TI990_HOME/bin/        asm990, lnk990, sim990, ti990-*.rom
#   $TI990_HOME/cc99/bin/   V6 cross tools (--v6 only)
#   $TI990_HOME/v6/         v6unix.dsk and sim990 configs (--v6 only)
# Builds boot10a/boot10a.rom in the repo and checks it against the
# SHA-256 recorded in boot10a/README.md.
#
# Needs: bash, curl, gcc, make, python3, tar, patch. Tested on a recent Debian.
set -euo pipefail

REPO=$(cd "$(dirname "$0")/.." && pwd)
H=${TI990_HOME:-$HOME/ti990}
URL=https://cozx.com/dpitts/tarballs/ti990
ROM_SHA=e8371b0f9a375c39ab88b78bab6a55cae14d793bbb999170d46ea62fbeb21ec9
WANT_V6=0; [ "${1:-}" = "--v6" ] && WANT_V6=1

mkdir -p "$H/src" "$H/bin"
cd "$H/src"

# cozx.com sometimes answers with a "One moment, please..." HTML page instead
# of the file; retry until the download is really gzip.
fetch() {
    local f=$1 i
    for i in 1 2 3 4 5 6; do
        if [ -f "$f" ] && gzip -t "$f" 2>/dev/null; then return 0; fi
        rm -f "$f"
        curl -fsSL -o "$f" "$URL/$f" || true
        gzip -t "$f" 2>/dev/null && return 0
        echo "  $f: not a gzip file yet, retrying in 15 s ($i/6)" >&2
        sleep 15
    done
    echo "could not download $URL/$f" >&2; exit 1
}

echo "== asm990, lnk990, sim990"
for t in asm990-2.4.8 lnk990-2.3.3 sim990-3.6.0; do
    fetch $t.tar.gz
    d=${t%-*}
    rm -rf "$d"; tar xzf $t.tar.gz
done
make -s -C asm990 CC="gcc -fcommon -w"
make -s -C lnk990 CC="gcc -fcommon -w"
make -s -C sim990 CC="gcc -fcommon -w"
cp asm990/asm990 lnk990/lnk990 sim990/sim990 "$H/bin/"
cp sim990/*.rom "$H/bin/" 2>/dev/null || true
export PATH="$H/bin:$PATH"

echo "== boot10a ROM"
cd "$REPO/boot10a"
asm990 -m 10A -l boot10a.lst -o boot10a.obj boot10a.asm
python3 obj2rom.py boot10a.obj boot10a.rom
got=$(sha256sum boot10a.rom | cut -d' ' -f1)
if [ "$got" = "$ROM_SHA" ]; then
    echo "boot10a.rom SHA-256 matches ($got)"
else
    echo "WARNING: boot10a.rom SHA-256 $got, expected $ROM_SHA" >&2
fi
# $readmemh image for the RTL testbench (512 words, one per line)
python3 - <<'EOF'
d = open("boot10a.rom", "rb").read()
with open("boot10a.hex", "w") as f:
    for i in range(0, len(d), 2):
        f.write("%02X%02X\n" % (d[i], d[i + 1]))
EOF

echo "== BIOS overlay image"
cd "$REPO/bios"
asm990 -m 10A -I . -l bios.lst -o bios.obj bios.asm
python3 mkbios.py bios.obj bios.hex

if [ $WANT_V6 = 1 ]; then
    echo "== V6 Unix 1.3.1 (TI990_10A, TTY9902)"
    cd "$H/src"
    fetch v6unix-1.3.1-source.tar.gz
    # The tarball's top-level directory is v6unix-1.3.1; take it from the archive.
    V6DIR=$(tar tzf v6unix-1.3.1-source.tar.gz | sed -n "1s,/.*,,p")
    rm -rf "$V6DIR"; tar xzf v6unix-1.3.1-source.tar.gz
    cd "$V6DIR"
    patch -p0 < "$REPO/boot10a/v6unix-1.3.1-10a-low.s.patch"
    # Console-only /etc/ttys (see boot10a/README.md)
    for t in user/etc/ttys user/dsk/etc/ttys; do
        [ -e "$(dirname $t)" ] && printf '100\n010\n020\n030\n040\n050\n060\n' > $t
    done
    mkdir -p "$H/cc99/bin"
    export PATH="$H/cc99/bin:$PATH"
    # The V6 makefiles install the cross tools into ~/cc99/bin.
    [ "$H/cc99" = "$HOME/cc99" ] || ln -sfn "$H/cc99" "$HOME/cc99"
    cp "$H/bin/asm990" "$H/bin/lnk990" "$H/cc99/bin/"
    M="MODEL=TI990_10A CONSOLE=TTY9902"
    make -C host makedirs
    make -C host tools tools-inst "TOOLS=cc user/yacc cpp ccom c2 as binutils libc/include fsutil" "CC_CFLAGS=-DUNIX -DLINUX" "CC=gcc -fcommon -w"
    make rtl rtl-inst "CC_CFLAGS=-DUNIX -DLINUX" $M
    make -C host/user/lex all install "CC_CFLAGS=-DUNIX -DLINUX" "CC=gcc -fcommon -w"
    make os usr dsk "CC_CFLAGS=-DUNIX -DLINUX" $M
    grep -q '_edata' v6/unix.map || echo "WARNING: _edata missing from v6/unix.map" >&2
    mkdir -p "$H/v6"
    cp user/dsk/v6unix.dsk "$H/v6/"
    cp v6/unix.map "$H/v6/" 2>/dev/null || true
    printf 'a c2 >1700 8 TTY\na d0 >F800 13 %s/v6/v6unix.dsk\nbr d0\n' "$H" > "$H/v6/v6-10a-min.cfg"
    echo "V6 disk: $H/v6/v6unix.dsk"
    echo "Smoke test: SIM990=$H/bin/sim990 python3 $REPO/boot10a/tools/v6smoke.py 10A $REPO/boot10a/boot10a.rom $H/v6/v6-10a-min.cfg"

    echo "== V6 Unix 1.3.1 (TI990_12, TTY/EIA console), for personality 1"
    # A copy of the built tree: the runtime library and user programs don't
    # depend on the model (only uname prints it), so rebuild the kernel,
    # uname and the disk image. ~/cc99 is left as the 10A build installed it.
    cd "$H/src"
    rm -rf "$V6DIR-12"; cp -a "$V6DIR" "$V6DIR-12"
    cd "$V6DIR-12"
    M="MODEL=TI990_12 CONSOLE=TTYEIA"
    make -C v6 clean
    rm -f user/dsk/bin/uname
    make os usr dsk "CC_CFLAGS=-DUNIX -DLINUX" $M
    cp user/dsk/v6unix.dsk "$H/v6/v6unix12.dsk"
    cp v6/unix.map "$H/v6/unix12.map"
    # sim990 -m 12 loads an 8 KB ROM: boot10a, padded.
    python3 -c "import sys; d=open(sys.argv[1],'rb').read(); open(sys.argv[2],'wb').write(d+bytes(8192-len(d)))" \
        "$REPO/boot10a/boot10a.rom" "$H/v6/boot10a-8k.rom"
    printf 'a ce >0000 6 TTY\na d0 >F800 13 %s/v6/v6unix12.dsk\nbr d0\n' "$H" > "$H/v6/v6-12-min.cfg"
    echo "V6 /12 disk: $H/v6/v6unix12.dsk"
    echo "Smoke test: SIM990=$H/bin/sim990 python3 $REPO/boot10a/tools/v6smoke.py 12 $H/v6/boot10a-8k.rom $H/v6/v6-12-min.cfg"

    echo "== V6 Unix 1.3.1 (TI990, TTY/EIA console), for personality 2"
    # The 990/10 lacks set B (BIND DIVS MPYS LST LWP). The runtime library
    # uses DIVS and MPYS when EIS = 1 (the 10A and /12 build), so the /10
    # needs its own: a clean copy of the tree, built with MODEL=TI990 into
    # $H/cc99-10 (the cc driver finds its passes and libraries relative to
    # its own bin directory), all user programs relinked.
    cd "$H/src"
    I="$H/cc99-10"
    rm -rf "$V6DIR-10" "$I"; cp -a "$V6DIR" "$V6DIR-10"
    cd "$V6DIR-10"
    make clean >/dev/null 2>&1 || true
    mkdir -p "$I/bin"
    cp "$H/bin/asm990" "$H/bin/lnk990" "$I/bin/"
    M="MODEL=TI990 CONSOLE=TTYEIA INSTDIR=$I"
    PATH="$I/bin:$PATH" make -C host makedirs INSTDIR="$I"
    PATH="$I/bin:$PATH" make -C host tools tools-inst "TOOLS=cc user/yacc cpp ccom c2 as binutils libc/include fsutil" "CC_CFLAGS=-DUNIX -DLINUX" "CC=gcc -fcommon -w" INSTDIR="$I"
    PATH="$I/bin:$PATH" make rtl rtl-inst "CC_CFLAGS=-DUNIX -DLINUX" $M
    PATH="$I/bin:$PATH" make -C host/user/lex all install "CC_CFLAGS=-DUNIX -DLINUX" "CC=gcc -fcommon -w" INSTDIR="$I"
    PATH="$I/bin:$PATH" make os usr dsk "CC_CFLAGS=-DUNIX -DLINUX" $M
    cp user/dsk/v6unix.dsk "$H/v6/v6unix10.dsk"
    cp v6/unix.map "$H/v6/unix10.map"
    printf 'a ce >0000 6 TTY\na d0 >F800 13 %s/v6/v6unix10.dsk\nbr d0\n' "$H" > "$H/v6/v6-10-min.cfg"
    echo "V6 /10 disk: $H/v6/v6unix10.dsk"
    echo "Smoke test: SIM990=$H/bin/sim990 python3 $REPO/boot10a/tools/v6smoke.py 10 $REPO/boot10a/boot10a.rom $H/v6/v6-10-min.cfg"
fi

echo "== done. Add to PATH:  export PATH=\"$H/bin:\$PATH\""
