#!/bin/bash
# build.sh - build the Cmod A7 bitstream with Vivado (board/cmoda7/build.tcl).
#   board/cmoda7/build.sh [CORE_MHZ] [synth|all|ila|perf]  (default 100 all; ila: build/<MHZ>mhz_ila/,
#                                       perf: instruction timing ILA, build/<MHZ>mhz_perf/,
#                                       perfbram: perf on 128 KB block RAM, build/<MHZ>mhz_perfbram/)
#   board/cmoda7/build.sh program [CORE_MHZ]          load build/<MHZ>mhz/cmoda7.bit over JTAG
# Vivado's environment comes from $VIVADO_SETTINGS, else ~/settings64.sh.
set -e
here=$(cd "$(dirname "$0")" && pwd)
settings=${VIVADO_SETTINGS:-$HOME/settings64.sh}
command -v vivado >/dev/null || source "$settings" >/dev/null
cd "$here"
if [ "$1" = program ]; then
    mhz=${2:-100}
    exec vivado -mode batch -nojournal -log build/${mhz}mhz/program.log \
        -source program.tcl -tclargs build/${mhz}mhz/cmoda7.bit
fi
mhz=${1:-100}
dir=build/${mhz}mhz; [ "$2" = ila ] && dir=${dir}_ila; [ "$2" = perf ] && dir=${dir}_perf; [ "$2" = perfbram ] && dir=${dir}_perfbram
mkdir -p $dir
exec vivado -mode batch -nojournal -log $dir/vivado.log \
    -source build.tcl -tclargs "$mhz" "${2:-all}"
