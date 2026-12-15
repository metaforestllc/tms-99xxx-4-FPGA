# perf_run.tcl - instruction timing captures with the perf build.
#   vivado -mode batch -source perf_run.tcl -tclargs BIT LTX PREFIX COUNT GAP_S [load]
#
# Takes COUNT captures, GAP_S seconds apart, each of 8192 consecutive
# instruction records (cmoda7_top PERF = 1, probes in ila.tcl), written to
# PREFIX_1.csv ... PREFIX_COUNT.csv. With "load", loads BIT first. Read the
# CSVs with perf_report.py.
lassign $argv bit ltx prefix count gap load
if {$count eq ""} { set count 1 }
if {$gap eq ""} { set gap 10 }

open_hw_manager
connect_hw_server
open_hw_target
set dev [lindex [get_hw_devices xc7a35t*] 0]
current_hw_device $dev
set_property PROGRAM.FILE $bit $dev
set_property PROBES.FILE $ltx $dev
set_property FULL_PROBES.FILE $ltx $dev
if {$load eq "load"} {
    program_hw_devices $dev
    puts "PERF_RUN: loaded $bit"
}
refresh_hw_device $dev
set ila [lindex [get_hw_ilas -of $dev] 0]
proc pr {n} {
    global ila
    foreach p [get_hw_probes -of $ila] {
        if {[lindex [split [get_property MAP $p] {[}] 0] eq "probe$n"} { return $p }
    }
    error "perf_run.tcl: no probe$n"
}
# trigger and keep: p_smp (0) == 1, one sample per instruction record
set_property TRIGGER_COMPARE_VALUE eq1'b1 [pr 0]
set_property CONTROL.TRIGGER_CONDITION OR $ila
set_property CAPTURE_COMPARE_VALUE eq1'b1 [pr 0]
set_property CONTROL.CAPTURE_MODE BASIC $ila
set_property CONTROL.CAPTURE_CONDITION OR $ila
set_property CONTROL.DATA_DEPTH 8192 $ila
set_property CONTROL.TRIGGER_POSITION 0 $ila

for {set k 1} {$k <= $count} {incr k} {
    run_hw_ila $ila
    wait_on_hw_ila -timeout 1 $ila
    upload_hw_ila_data $ila
    set csv ${prefix}_$k.csv
    write_hw_ila_data -force -csv_file $csv [current_hw_ila_data]
    puts "PERF_RUN: [clock format [clock seconds] -format %T] capture $k -> $csv"
    if {$k < $count} { after [expr {$gap * 1000}] }
}
close_hw_manager
