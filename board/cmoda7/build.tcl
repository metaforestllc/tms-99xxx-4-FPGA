# build.tcl - Vivado non-project build for the Cmod A7-35T (xc7a35tcpg236-1).
#
#   vivado -mode batch -source build.tcl -tclargs [CORE_MHZ] [step]
#
# CORE_MHZ defaults to 100. step: synth (stop after synthesis and its
# timing estimate), all (default: through the bitstream) or ila (a debug
# bitstream with the ILA of ila.tcl, in build/<CORE_MHZ>mhz_ila/, with its
# (perf: the same with the instruction timing probes, PERF = 1, in
# build/<CORE_MHZ>mhz_perf/; perfbram: perf with 128 KB of block RAM as main
# memory instead of the SRAM, MEM_KB = 128, in build/<CORE_MHZ>mhz_perfbram/;
# bram: a normal build, no ILA, with 192 KB of block RAM as main memory,
# MEM_KB = 192, in build/<CORE_MHZ>mhz_bram/; probe: a normal build with
# sw/board/flashprobe.asm as the boot ROM, a read-only test of the
# configuration flash, in build/<CORE_MHZ>mhz_probe/, ROM image made there
# by build.sh; x12: a normal build with the 990/12 instructions, ISA12 = 1,
# and personality codes 0, 1, 2 and 4 accepted (990/10A, 990/12, 990/10, 99115A), in build/<CORE_MHZ>mhz_x12/;
# t99: x12 with sw/board/t99board.asm, the 99115A test program, as the boot
# ROM in place of boot10a, in build/<CORE_MHZ>mhz_t99/, ROM image made there.
# h99: the same with sw/board/hello99r.asm, in build/<CORE_MHZ>mhz_h99/;
# m99: x12nf with sw/board/ms99board.asm, the Macrostore test, in
# build/<CORE_MHZ>mhz_m99/
# by build.sh)
# probes file cmoda7.ltx; state machines are kept as written so the probes
# show the RTL's state numbers).
# Output in build/<CORE_MHZ>mhz/: cmoda7.bit, reports (utilization, timing
# summary, datasheet for the pad delays, DRC), checkpoints, vivado.log.
# Run through build.sh, which sets up Vivado and the log.

set here   [file normalize [file dirname [info script]]]
set root   [file normalize $here/../..]
set mhz    [expr {[llength $argv] > 0 ? [lindex $argv 0] : 100}]
set step   [expr {[llength $argv] > 1 ? [lindex $argv 1] : "all"}]
set out    $here/build/${mhz}mhz[expr {$step eq "ila" ? "_ila" : $step eq "perf" ? "_perf" : $step eq "perfbram" ? "_perfbram" : $step eq "bram" ? "_bram" : $step eq "probe" ? "_probe" : $step eq "x12" ? "_x12" : $step eq "x12nf" ? "_x12nf" : $step eq "t99" ? "_t99" : $step eq "h99" ? "_h99" : $step eq "m99" ? "_m99" : ""}]
set part   xc7a35tcpg236-1
file mkdir $out

set rtl {
    core.v alu.v jcond.v muldiv.v fpu.v fpu99.v mapper.v memsys.v sram16.v crusys.v
    intctl.v rtclock.v tms9902.v eia.v console.v irqroute.v spiflash.v con_uart.v disk.v sdspi.v sdbus.v tms99k_top.v
}
foreach f $rtl { read_verilog $root/rtl/$f }
read_verilog $here/cmoda7_top.v
read_xdc $here/cmoda7.xdc

# The boot ROM image (one word per line), by absolute path for $readmemh.
set rom $root/boot10a/boot10a.hex
if {$step eq "probe"} { set rom $out/flashprobe.hex }
if {$step eq "t99"} { set rom $out/t99board.hex }
if {$step eq "h99"} { set rom $out/hello99r.hex }
if {$step eq "m99"} { set rom $out/ms99board.hex }
# The BIOS overlay (spec §10.8): every step but probe starts in the BIOS;
# build.sh assembles bios/bios.hex first.
set bios $root/bios/bios.hex
set biosen [expr {$step eq "probe" ? 0 : 1}]

set extra {}
if {$step eq "ila"} { set extra {-fsm_extraction off} }
if {$step eq "perf"} { set extra {-generic PERF=1} }
if {$step eq "perfbram"} { set extra {-generic PERF=1 -generic MEM_KB=128} }
if {$step eq "bram"} { set extra {-generic MEM_KB=192} }
if {$step eq "x12" || $step eq "t99" || $step eq "h99"} { set extra {-generic ISA12=1 -generic PERS_OK=23} }
if {$step eq "x12nf" || $step eq "m99"} { set extra {-generic ISA12=1 -generic PERS_OK=23 -generic FPU=0} }
synth_design -top cmoda7_top -part $part -include_dirs $root/rtl \
    -generic CORE_MHZ=$mhz -generic "BOOTROM_FILE=\"$rom\"" \
    -generic "BIOS_FILE=\"$bios\"" -generic BIOS_EN=$biosen {*}$extra
write_checkpoint -force $out/synth.dcp
report_utilization -file $out/synth_util.rpt
report_timing_summary -file $out/synth_timing.rpt
if {$step eq "ila" || $step eq "perf" || $step eq "perfbram"} { source $here/ila.tcl }
if {$step eq "synth"} { exit }

opt_design
place_design
phys_opt_design
route_design
# A small miss after routing: one post-route physical optimisation pass
# (Claude's choice, 2026-12-16; the 120 MHz 10A build missed by 0.019 ns
# on one path). Builds that meet timing are not touched.
if {[get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]] < 0} {
    phys_opt_design -directive AggressiveExplore
}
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
if {$step eq "ila" || $step eq "perf" || $step eq "perfbram"} { write_debug_probes -force $out/cmoda7.ltx }
puts "BUILD: wrote $out/cmoda7.bit"
