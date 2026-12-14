# build.tcl - Vivado non-project build for the Cmod A7-35T (xc7a35tcpg236-1).
#
#   vivado -mode batch -source build.tcl -tclargs [CORE_MHZ] [step]
#
# CORE_MHZ defaults to 100. step: synth (stop after synthesis and its
# timing estimate) or all (default: through the bitstream).
# Output in build/<CORE_MHZ>mhz/: cmoda7.bit, reports (utilization, timing
# summary, datasheet for the pad delays, DRC), checkpoints, vivado.log.
# Run through build.sh, which sets up Vivado and the log.

set here   [file normalize [file dirname [info script]]]
set root   [file normalize $here/../..]
set mhz    [expr {[llength $argv] > 0 ? [lindex $argv 0] : 100}]
set step   [expr {[llength $argv] > 1 ? [lindex $argv 1] : "all"}]
set out    $here/build/${mhz}mhz
set part   xc7a35tcpg236-1
file mkdir $out

set rtl {
    core.v alu.v jcond.v muldiv.v mapper.v memsys.v sram16.v crusys.v
    intctl.v rtclock.v tms9902.v con_uart.v disk.v sdspi.v tms99k_top.v
}
foreach f $rtl { read_verilog $root/rtl/$f }
read_verilog $here/cmoda7_top.v
read_xdc $here/cmoda7.xdc

# The boot ROM image (one word per line), by absolute path for $readmemh.
set rom $root/boot10a/boot10a.hex

synth_design -top cmoda7_top -part $part -include_dirs $root/rtl \
    -generic CORE_MHZ=$mhz -generic "BOOTROM_FILE=\"$rom\""
write_checkpoint -force $out/synth.dcp
report_utilization -file $out/synth_util.rpt
report_timing_summary -file $out/synth_timing.rpt
if {$step eq "synth"} { exit }

opt_design
place_design
phys_opt_design
route_design
write_checkpoint -force $out/route.dcp
report_utilization -file $out/util.rpt
report_utilization -hierarchical -file $out/util_hier.rpt
report_timing_summary -max_paths 20 -file $out/timing.rpt
report_datasheet -file $out/datasheet.rpt
report_drc -file $out/drc.rpt
report_io -file $out/io.rpt

set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
puts "BUILD: CORE_MHZ $mhz, worst setup slack $wns ns"
if {$wns < 0} {
    puts "BUILD: timing NOT met; no bitstream"
    exit 1
}
write_bitstream -force $out/cmoda7.bit
puts "BUILD: wrote $out/cmoda7.bit"
