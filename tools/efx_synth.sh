#!/bin/bash
# Efinity synthesis (efx_map, no place and route) of tms99k_top for the
# Trion T35F256, the alternate platform (decision 86), or another Trion
# device, to measure resources (docs/resource-usage.md).
#   tools/efx_synth.sh <outdir> [10a|x12|x12nf] [device]
#   (x12nf: x12 without the FPU; device default T35F256, e.g. T20F256)
# Needs Efinity; EFINITY_DIR defaults to ~/Public/efinity/2026.1.
set -e
E=${EFINITY_DIR:-$HOME/Public/efinity/2026.1}
. $E/bin/setup.sh >/dev/null 2>&1
R=$(cd "$(dirname "$0")/.." && pwd)
out=$(mkdir -p "$1" && cd "$1" && pwd)
files=""
for f in core.v alu.v jcond.v muldiv.v fpu.v fpu99.v mapper.v memsys.v sram16.v crusys.v \
         intctl.v rtclock.v tms9902.v eia.v console.v irqroute.v spiflash.v con_uart.v \
         disk.v sdspi.v sdbus.v tms99k_top.v; do files="$files --v $R/rtl/$f"; done
# efx_map takes each parameter name and value as separate --top-params options
p() { echo "--top-params $1 --top-params $2"; }
params="$(p BOOTROM_FILE "\"$R/boot10a/boot10a.hex\"") $(p BIOS_FILE "\"$R/bios/bios.hex\"") $(p BIOS_EN 1)"
case "${2:-10a}" in
    x12)   params="$params $(p ISA12 1) $(p PERS_OK 23)" ;;
    x12nf) params="$params $(p ISA12 1) $(p PERS_OK 23) $(p FPU 0)" ;;
esac
cd "$out"
efx_map --family Trion --device ${3:-T35F256} --root tms99k_top $files \
    --output-dir "$out/out" --work-dir "$out/work" --max_threads 4 $params > "$out/map.log" 2>&1
grep -E "EFX_(ADD|LUT4|FF|RAM_5K|MULT) " "$out/map.log"
echo "per module: $out/out/tms99k_top.map.rpt"
