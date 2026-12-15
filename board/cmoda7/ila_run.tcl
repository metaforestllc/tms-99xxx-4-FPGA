# ila_run.tcl - load the ILA build and capture an SD/disk failure.
#   vivado -mode batch -source ila_run.tcl -tclargs BIT LTX CSV [MINUTES] [MODE]
#
# MODE: load (default) loads BIT and keeps only qualified samples (below);
# now does not load (the design already running, e.g. while hung) and keeps
# every clock, so the window is the 82 us around the trigger; seq does not
# load, triggers at once and keeps a sample only while b_done is high (snap: trigger at once, every clock, 82 us): the next 500 or so requests (b_lba, b_we, b_err,
# and sdspi's tries at the end: the bytes waited for a read token), to see
# what a busy disk is doing.
# init (sdbus builds): does not load; triggers when sdbus gives up (S_FAIL)
# and keeps a sample per command sent and per response check before it
# (press btn0 after arming, to start the card again).
# perf (the perf build, build.sh 100 perf): does not load; triggers at the
# next instruction record (p_smp) and keeps one sample per record: 8192
# consecutive instructions with their clocks (perf_report.py reads the CSV).
# perfload: loads BIT first, then as perf.
#
# Trigger (either): a disk read in progress for over 100 ms (dbg_rd_long),
# or sdspi ending a request with an error (b_err).
# Storage qualification: a sample is kept only when an SPI byte completes
# (sd_bdone) or a block-port signal changes, so the 8192 samples cover the
# last dozen or so block transfers rather than 82 us.
# The trigger sits near the end of the window: the samples show what led up
# to it.
lassign $argv bit ltx csv minutes mode
if {$minutes eq ""} { set minutes 30 }
if {$mode eq ""} { set mode load }

open_hw_manager
connect_hw_server
open_hw_target
set dev [lindex [get_hw_devices xc7a35t*] 0]
current_hw_device $dev
set_property PROGRAM.FILE $bit $dev
set_property PROBES.FILE $ltx $dev
set_property FULL_PROBES.FILE $ltx $dev
if {$mode eq "load" || $mode eq "perfload"} {
    program_hw_devices $dev
    puts "ILA_RUN: loaded $bit"
}
refresh_hw_device $dev

set ila [lindex [get_hw_ilas -of $dev] 0]
# probe by its port number in ila.tcl
proc pr {n} {
    global ila
    foreach p [get_hw_probes -of $ila] {
        if {[lindex [split [get_property MAP $p] {[}] 0] eq "probe$n"} { return $p }
    }
    error "ila_run.tcl: no probe$n"
}
foreach p [get_hw_probes -of $ila] { puts "ILA_RUN: [get_property MAP $p] = $p" }

if {$mode eq "perf" || $mode eq "perfload"} {
    # trigger and keep: p_smp (0) == 1, one sample per instruction record
    set_property TRIGGER_COMPARE_VALUE eq1'b1 [pr 0]
    set_property CONTROL.TRIGGER_CONDITION OR $ila
    set_property CAPTURE_COMPARE_VALUE eq1'b1 [pr 0]
    set_property CONTROL.CAPTURE_MODE BASIC $ila
    set_property CONTROL.CAPTURE_CONDITION OR $ila
    set_property CONTROL.DATA_DEPTH 8192 $ila
    set_property CONTROL.TRIGGER_POSITION 0 $ila
} elseif {$mode eq "init"} {
    # sdbus only: trigger when it gives up (sd_st (0) == S_FAIL, 25); keep a
    # sample when cmd_oe (26), the response check sd_rok (24) or sd_err (2)
    # changes: two samples per command, the last 1000 before the failure
    set_property TRIGGER_COMPARE_VALUE eq6'd25 [pr 0]
    set_property CONTROL.TRIGGER_CONDITION OR $ila
    foreach n {2 24 26} { set_property CAPTURE_COMPARE_VALUE eq1'bB [pr $n] }
    set_property CONTROL.CAPTURE_MODE BASIC $ila
    set_property CONTROL.CAPTURE_CONDITION OR $ila
    set_property CONTROL.DATA_DEPTH 1024 $ila
    set_property CONTROL.TRIGGER_POSITION 1000 $ila
} elseif {$mode eq "snap"} {
    # trigger at once (any value of rd_long); keep every clock
    set_property TRIGGER_COMPARE_VALUE eq1'bX [pr 21]
    set_property CONTROL.TRIGGER_CONDITION OR $ila
    set_property CONTROL.CAPTURE_MODE ALWAYS $ila
    set_property CONTROL.DATA_DEPTH 8192 $ila
    set_property CONTROL.TRIGGER_POSITION 0 $ila
} elseif {$mode eq "seq"} {
    # trigger at once; keep a sample while b_done (8) is high (a few clocks
    # at the end of each request)
    set_property TRIGGER_COMPARE_VALUE eq1'bX [pr 21]
    set_property CONTROL.TRIGGER_CONDITION OR $ila
    set_property CAPTURE_COMPARE_VALUE eq1'b1 [pr 8]
    set_property CONTROL.CAPTURE_MODE BASIC $ila
    set_property CONTROL.CAPTURE_CONDITION OR $ila
    set_property CONTROL.DATA_DEPTH 1024 $ila
    set_property CONTROL.TRIGGER_POSITION 0 $ila
} else {
    # trigger: rd_long (21) == 1 or b_err (9) == 1
    set_property TRIGGER_COMPARE_VALUE eq1'b1 [pr 21]
    set_property TRIGGER_COMPARE_VALUE eq1'b1 [pr 9]
    set_property CONTROL.TRIGGER_CONDITION OR $ila
    # keep a sample on: sd_bdone (2) == 1, or a change of b_req (6), b_done (8),
    # b_rvalid (10), b_rready (11), b_wvalid (12), b_wready (13), x_req (16)
    set_property CAPTURE_COMPARE_VALUE eq1'b1 [pr 2]
    foreach n {6 8 10 11 12 13 16} { set_property CAPTURE_COMPARE_VALUE eq1'bB [pr $n] }
    set_property CONTROL.CAPTURE_MODE [expr {$mode eq "load" ? "BASIC" : "ALWAYS"}] $ila
    set_property CONTROL.CAPTURE_CONDITION OR $ila
    set_property CONTROL.DATA_DEPTH 8192 $ila
    set_property CONTROL.TRIGGER_POSITION [expr {$mode eq "load" ? 8000 : 4096}] $ila
}

run_hw_ila $ila
puts "ILA_RUN: armed; waiting up to $minutes minutes"
if {[catch {wait_on_hw_ila -timeout $minutes $ila} msg]} {
    puts "ILA_RUN: no trigger ($msg)"
    close_hw_manager
    exit 2
}
upload_hw_ila_data $ila
write_hw_ila_data -force -csv_file $csv [current_hw_ila_data]
# wait_on_hw_ila returns normally at the timeout too (the core is then stopped
# and holds no data): a CSV with only its two header lines means no trigger
set f [open $csv r]; set n [llength [split [string trim [read $f]] "\n"]]; close $f
if {$n <= 2} {
    puts "ILA_RUN: no trigger (no samples after $minutes minutes)"
    close_hw_manager
    exit 2
}
puts "ILA_RUN: TRIGGERED; samples in $csv"
close_hw_manager
