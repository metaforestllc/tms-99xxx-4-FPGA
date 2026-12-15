# ila.tcl - add a Vivado ILA to the synthesized design for SD/disk debugging.
# Sourced by build.tcl (step "ila") after synth_design, before opt_design.
#
# Probes: sdspi state, received byte, byte strobe, retry count, byte count,
# error; the block port handshake and LBA; disk.v state and its memory
# request; the SD pins; the wrapper's dbg_rd_long. Each probe has two
# comparators, so it can be used both for the trigger and for storage
# qualification (see ila_run.tcl).

# Each probe is the Q output of a register (cell names survive synthesis
# better than net names) or the fabric side of an I/O buffer.
proc qnet {cell} {
    set p [get_pins -quiet $cell/Q]
    if {[llength $p] == 0} {
        set leaf [lindex [split $cell /] end]
        regsub {_reg.*} $leaf {} base
        puts "ILA: no cell $cell; cells like it: [lrange [get_cells -quiet -hier -filter "NAME =~ *${base}*"] 0 9]"
        error "ila.tcl: no register $cell"
    }
    return [get_nets -of $p]
}
# a register bus name_reg[hi:lo] as a list of nets, LSB first
proc qbus {cell hi lo} {
    set l {}
    for {set i $lo} {$i <= $hi} {incr i} { lappend l [qnet "${cell}_reg\[$i\]"] }
    return $l
}
# a register that synthesis put into a DSP block: its P outputs
proc pbus {cell hi lo} {
    set l {}
    for {set i $lo} {$i <= $hi} {incr i} {
        set n [get_nets -quiet -of [get_pins -quiet "${cell}/P\[$i\]"]]
        if {[llength $n] != 1} { error "ila.tcl: no net on ${cell}/P\[$i\]" }
        lappend l $n
    }
    return $l
}
proc q1 {cell} { return [qnet ${cell}_reg] }
proc obuf {port} { return [get_nets -of [get_pins ${port}_OBUF_inst/I]] }
proc ibuf {port} { return [get_nets -of [get_pins ${port}_IBUF_inst/O]] }

# a register inside a generate block (Vivado names it block.name_reg[i])
proc gbus {name hi lo} {
    set l {}
    for {set i $lo} {$i <= $hi} {incr i} {
        set c [get_cells -quiet -hier -regexp ".*g_perf\\.${name}_reg\\\[$i\\\]"]
        if {[llength $c] != 1} { error "ila.tcl: no single cell g_perf.${name}_reg\[$i\] ($c)" }
        lappend l [get_nets -of [get_pins $c/Q]]
    }
    return $l
}
proc g1 {name} {
    set c [get_cells -quiet -hier -regexp ".*g_perf\\.${name}_reg"]
    if {[llength $c] != 1} { error "ila.tcl: no single cell g_perf.${name}_reg ($c)" }
    return [get_nets -of [get_pins $c/Q]]
}

if {$step eq "perf" || $step eq "perfbram"} {
# instruction timing (cmoda7_top PERF = 1): one record per instruction
set probes [list \
    p_smp     [g1 p_smp] \
    p_pc      [gbus p_pc 15 0] \
    p_ir      [gbus p_ir 15 0] \
    p_clk     [gbus p_clk 15 0] \
    p_acc     [gbus p_acc 7 0] \
    p_hit     [gbus p_hit 7 0] \
    p_idle    [g1 p_idle] \
]
} else {
set probes [list \
    sd_st     [qbus u_sys/u_sd/st 5 0] \
    sd_rxb    [qbus u_sys/u_sd/rxb 7 0] \
    sd_bdone  [q1 u_sys/u_sd/bdone] \
    sd_tries  [qbus u_sys/u_sd/tries 19 0] \
    sd_bc     [qbus u_sys/u_sd/bc 9 0] \
    sd_err    [q1 u_sys/u_sd/err] \
    b_req     [q1 u_sys/u_dsk/b_req] \
    b_we      [q1 u_sys/u_dsk/b_we] \
    b_done    [q1 u_sys/u_sd/b_done] \
    b_err     [q1 u_sys/u_sd/b_err] \
    b_rvalid  [q1 u_sys/u_sd/b_rvalid] \
    b_rready  [q1 u_sys/u_dsk/b_rready] \
    b_wvalid  [q1 u_sys/u_dsk/b_wvalid] \
    b_wready  [q1 u_sys/u_sd/b_wready] \
    b_lba     [pbus u_sys/u_dsk/b_lba_reg 23 0] \
    dk_st     [qbus u_sys/u_dsk/st 3 0] \
    x_req     [q1 u_sys/u_dsk/x_req] \
    pin_cs    [obuf sd_cs_n] \
    pin_sclk  [obuf sd_sclk] \
    pin_mosi  [obuf sd_mosi] \
    pin_miso  [ibuf sd_miso] \
    rd_long   [q1 dbg_rd_long] \
]
}

set clk [get_nets -of [get_pins -of [get_cells -hier -filter {REF_NAME == BUFG}] -filter {DIRECTION == OUT}]]
if {[llength $clk] != 1} { error "ila.tcl: expected one BUFG clock net, got $clk" }

create_debug_core u_ila ila
set_property C_DATA_DEPTH          8192 [get_debug_cores u_ila]
set_property C_TRIGIN_EN           false [get_debug_cores u_ila]
set_property C_TRIGOUT_EN          false [get_debug_cores u_ila]
set_property C_ADV_TRIGGER         false [get_debug_cores u_ila]
set_property C_EN_STRG_QUAL        true [get_debug_cores u_ila]
set_property C_INPUT_PIPE_STAGES   1 [get_debug_cores u_ila]
set_property ALL_PROBE_SAME_MU     true [get_debug_cores u_ila]
set_property ALL_PROBE_SAME_MU_CNT 2 [get_debug_cores u_ila]
set_property port_width 1 [get_debug_ports u_ila/clk]
connect_debug_port u_ila/clk $clk

set i 0
foreach {name nets} $probes {
    if {$i > 0} { create_debug_port u_ila probe }
    set port u_ila/probe$i
    set_property port_width [llength $nets] [get_debug_ports $port]
    connect_debug_port $port $nets
    puts "ILA: probe$i = $name ([llength $nets] bits)"
    incr i
}
puts "ILA: [expr {$i}] probes connected"
