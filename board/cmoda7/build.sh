#!/bin/bash
# build.sh - build the Cmod A7 bitstream with Vivado (board/cmoda7/build.tcl).
#   board/cmoda7/build.sh [CORE_MHZ] [synth|all|ila|perf|perfbram|bram]
#                                       (default 100 all; ila: build/<MHZ>mhz_ila/,
#                                       perf: instruction timing ILA, build/<MHZ>mhz_perf/,
#                                       perfbram: perf on 128 KB block RAM, build/<MHZ>mhz_perfbram/,
#                                       bram: 192 KB block RAM, no ILA, build/<MHZ>mhz_bram/)
#   board/cmoda7/build.sh program [CORE_MHZ] [STEP]   load build/<MHZ>mhz[_STEP]/cmoda7.bit over JTAG
#                                                     (volatile)
#   board/cmoda7/build.sh flash [CORE_MHZ] [STEP] [CFGMEM_PART]
#                                       write that bitstream to the configuration flash: the board
#                                       then starts it at power-on (flash.tcl; STEP "" = all)
# Vivado's environment comes from $VIVADO_SETTINGS, else ~/settings64.sh.
set -e
here=$(cd "$(dirname "$0")" && pwd)
settings=${VIVADO_SETTINGS:-$HOME/settings64.sh}
command -v vivado >/dev/null || source "$settings" >/dev/null
cd "$here"
stepdir() {                         # build directory of CORE_MHZ $1, step $2
    case "$2" in
        ila|perf|perfbram|bram) echo build/${1}mhz_$2 ;;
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
mhz=${1:-100}
dir=$(stepdir "$mhz" "$2")
mkdir -p $dir
exec vivado -mode batch -nojournal -log $dir/vivado.log \
    -source build.tcl -tclargs "$mhz" "${2:-all}"
