#!/bin/bash
# build.sh - build the Cmod A7 bitstream with Vivado (board/cmoda7/build.tcl).
#   board/cmoda7/build.sh [CORE_MHZ] [synth|all|ila|perf|perfbram|bram|probe|x12|x12nf|t99|h99|m99]
#                                       (default 100 all; ila: build/<MHZ>mhz_ila/,
#                                       perf: instruction timing ILA, build/<MHZ>mhz_perf/,
#                                       perfbram: perf on 128 KB block RAM, build/<MHZ>mhz_perfbram/,
#                                       bram: 192 KB block RAM, no ILA, build/<MHZ>mhz_bram/,
#                                       probe: sw/board/flashprobe.asm as the boot ROM,
#                                       build/<MHZ>mhz_probe/,
#                                       x12: 990/12 and 99115A instructions, codes 0, 1, 2 and 4, build/<MHZ>mhz_x12/,
#                                       x12nf: x12 without the FPU (FPU = 0, the T20 image;
#                                       spec §17.35), build/<MHZ>mhz_x12nf/,
#                                       t99: x12 with sw/board/t99board.asm (99115A test) as the boot ROM,
#                                       build/<MHZ>mhz_t99/,
#                                       h99: x12 with sw/board/hello99r.asm (99115A hello, disk on
#                                       the CRU) as the boot ROM, build/<MHZ>mhz_h99/,
#                                       m99: x12nf with sw/board/ms99board.asm (Macrostore
#                                       test) as the boot ROM, build/<MHZ>mhz_m99/)
#   Builds assemble bios/bios.asm first, so asm990 must be on PATH.
#   board/cmoda7/build.sh program [CORE_MHZ] [STEP]   load build/<MHZ>mhz[_STEP]/cmoda7.bit over JTAG
#                                                     (volatile)
#   board/cmoda7/build.sh flash [CORE_MHZ] [STEP] [CFGMEM_PART]
#                                       write that bitstream to the configuration flash: the board
#                                       then starts it at power-on (flash.tcl; STEP "" = all)
#   board/cmoda7/build.sh flashimg FILE.bin [CFGMEM_PART]
#                                       write a 99115A boot image (tools/bootimg.py flash) to the
#                                       flash at >3C0000, leaving the bitstream and settings alone
# Vivado's environment comes from $VIVADO_SETTINGS, else ~/settings64.sh.
set -e
here=$(cd "$(dirname "$0")" && pwd)
settings=${VIVADO_SETTINGS:-$HOME/settings64.sh}
command -v vivado >/dev/null || source "$settings" >/dev/null
cd "$here"
stepdir() {                         # build directory of CORE_MHZ $1, step $2
    case "$2" in
        ila|perf|perfbram|bram|probe|x12|x12nf|t99|h99|m99) echo build/${1}mhz_$2 ;;
        *)                      echo build/${1}mhz ;;
    esac
}
if [ "$1" = program ]; then
    dir=$(stepdir "${2:-100}" "$3")
    exec vivado -mode batch -nojournal -log $dir/program.log \
        -source program.tcl -tclargs $dir/cmoda7.bit
fi
if [ "$1" = flash ]; then
    dir=$(stepdir "${2:-100}" "$3")
    exec vivado -mode batch -nojournal -log $dir/flash.log \
        -source flash.tcl -tclargs $dir/cmoda7.bit $4
fi
if [ "$1" = flashimg ]; then
    [ -f "$2" ] || { echo "build.sh flashimg: no file $2" >&2; exit 1; }
    f=$(cd "$(dirname "$2")" && pwd)/$(basename "$2")
    exec vivado -mode batch -nojournal -log "${f%.*}.flash.log" \
        -source flash.tcl -tclargs -data "$f" 0x3C0000 $3
fi
mhz=${1:-100}
dir=$(stepdir "$mhz" "$2")
mkdir -p $dir
# the BIOS overlay image (every step; unused by probe)
( cd ../../bios && asm990 -m 10A -I . -l bios.lst -o bios.obj bios.asm >/dev/null && python3 mkbios.py bios.obj bios.hex )
if [ "$2" = probe ]; then          # the probe ROM: asm990, then one word per line
    asm990 -m 10A -I ../../sw/board -l $dir/flashprobe.lst -o $dir/flashprobe.obj ../../sw/board/flashprobe.asm >/dev/null
    python3 ../../boot10a/obj2rom.py $dir/flashprobe.obj $dir/flashprobe.rom
    python3 -c "import sys; d=open(sys.argv[1],'rb').read(); open(sys.argv[2],'w').write(''.join('%02X%02X\\n' % (d[i], d[i+1]) for i in range(0, len(d), 2)))" $dir/flashprobe.rom $dir/flashprobe.hex
fi
if [ "$2" = t99 ] || [ "$2" = h99 ] || [ "$2" = m99 ]; then   # a 99115A program as the boot ROM
    rp=t99board; [ "$2" = h99 ] && rp=hello99r; [ "$2" = m99 ] && rp=ms99board
    asm990 -m 12 -I ../../sw/board -l $dir/$rp.lst -o $dir/$rp.obj ../../sw/board/$rp.asm >/dev/null
    python3 ../../boot10a/obj2rom.py $dir/$rp.obj $dir/$rp.rom
    python3 -c "import sys; d=open(sys.argv[1],'rb').read(); open(sys.argv[2],'w').write(''.join('%02X%02X\\n' % (d[i], d[i+1]) for i in range(0, len(d), 2)))" $dir/$rp.rom $dir/$rp.hex
fi
exec vivado -mode batch -nojournal -log $dir/vivado.log \
    -source build.tcl -tclargs "$mhz" "${2:-all}"
