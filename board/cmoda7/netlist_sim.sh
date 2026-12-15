#!/bin/bash
# netlist_sim.sh - run tb/tb_board.v on Vivado's functional netlist of the
# routed design, in xsim: the board boots from a V6 card until "Mem." on
# the console.
#   board/cmoda7/netlist_sim.sh [CORE_MHZ]      (default 100; needs build/<MHZ>mhz/route.dcp)
# Card: sim/build/top/v6.card (make top in sim/ writes it). Output in
# build/<MHZ>mhz/netlist_sim/.
set -e
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
mhz=${1:-100}
out=$here/build/${mhz}mhz/netlist_sim
card=$root/sim/build/top/v6.card
command -v vivado >/dev/null || source "${VIVADO_SETTINGS:-$HOME/settings64.sh}" >/dev/null
[ -f "$card" ] || python3 "$root/tools/sdimg.py" write --no-verify "${V6DISK:-$HOME/ti990/v6/v6unix.dsk}" "$card"
mkdir -p "$out"
cd "$out"
printf 'open_checkpoint %s\nwrite_verilog -mode funcsim -force cmoda7_funcsim.v\n' \
    "$here/build/${mhz}mhz/route.dcp" > netlist.tcl
vivado -mode batch -nojournal -log netlist.log -source netlist.tcl >/dev/null
xvlog -log xvlog.log cmoda7_funcsim.v "$root/tb/tb_board.v" "$root/tb/models/sram8.v" \
      "$root/tb/models/sdcard4.v" "$XILINX_VIVADO/data/verilog/src/glbl.v" >/dev/null
xelab -log xelab.log -L unisims_ver -L secureip --relax -s tb_board_snap tb_board glbl >/dev/null
xsim -log xsim.log tb_board_snap -R -testplusarg "card=$card"
