# flash.tcl - write a bitstream to the Cmod A7's quad-SPI configuration flash,
# so the FPGA loads it at power-on without JTAG.
#
#   vivado -mode batch -source flash.tcl -tclargs FILE.bit [CFGMEM_PART]
#   vivado -mode batch -source flash.tcl -tclargs -data FILE.bin ADDRESS [CFGMEM_PART]
#
# The -data form writes the bytes of FILE.bin at ADDRESS (a 99115A boot image
# at 0x3C0000, decision 74; tools/bootimg.py flash makes the file) and leaves
# the rest of the flash, the bitstream included, as it is: the .mcs holds
# only that range, and PROGRAM.ADDRESS_RANGE use_file erases only the
# sectors it covers. An image ends well before the BIOS settings at
# 0x3FE000 (images are at most 64 KB).
#
# Run through build.sh flash. CFGMEM_PART is Vivado's name for the flash
# chip; the default, mx25l3273f-spi-x1_x2_x4 (Macronix MX25L3273F, 4 MB), is
# the part Vivado read from this board's chip ID on 2026-12-14 (the first
# guess, Micron N25Q032, was refused). Vivado reads the chip's ID before it erases anything and
# stops if it does not match the part named, so a wrong name changes nothing;
# get_cfgmem_parts lists the names. The flash is programmed through a
# temporary JTAG-to-SPI bitstream that Vivado loads into the FPGA first; at the
# end the FPGA is told to reconfigure from the flash (boot_hw_device), as at
# power-on.
set defpart "mx25l3273f-spi-x1_x2_x4"
if {[lindex $argv 0] eq "-data"} {
    set data [lindex $argv 1]
    set addr [lindex $argv 2]
    set part [expr {[llength $argv] > 3 ? [lindex $argv 3] : $defpart}]
    set mcs  [file rootname $data].mcs
    # the data alone at ADDRESS
    write_cfgmem -force -format mcs -size 4 -interface SPIx4 \
        -loaddata "up $addr $data" -file $mcs
} else {
    set bit  [lindex $argv 0]
    set part [expr {[llength $argv] > 1 ? [lindex $argv 1] : $defpart}]
    set mcs  [file rootname $bit].mcs
    # the flash image: the bitstream at address 0, quad SPI
    write_cfgmem -force -format mcs -size 4 -interface SPIx4 \
        -loadbit "up 0x00000000 $bit" -file $mcs
}

open_hw_manager
connect_hw_server
open_hw_target
set dev [lindex [get_hw_devices xc7a35t*] 0]
current_hw_device $dev
refresh_hw_device -update_hw_probes false $dev

set parts [get_cfgmem_parts $part]
if {[llength $parts] == 0} {
    puts "FLASH: no configuration memory part named $part; candidates:"
    foreach p [get_cfgmem_parts {*25*3.3v-spi-x1_x2_x4}] { puts "  $p" }
    exit 1
}
set mem [create_hw_cfgmem -hw_device $dev [lindex $parts 0]]
set_property PROGRAM.ADDRESS_RANGE  {use_file} $mem
set_property PROGRAM.FILES          [list $mcs] $mem
set_property PROGRAM.PRM_FILE       {} $mem
set_property PROGRAM.UNUSED_PIN_TERMINATION {pull-none} $mem
set_property PROGRAM.BLANK_CHECK    0 $mem
set_property PROGRAM.ERASE          1 $mem
set_property PROGRAM.CFG_PROGRAM    1 $mem
set_property PROGRAM.VERIFY         1 $mem
set_property PROGRAM.CHECKSUM       0 $mem

# the JTAG-to-SPI bridge bitstream, then the flash itself
create_hw_bitstream -hw_device $dev [get_property PROGRAM.HW_CFGMEM_BITFILE $dev]
program_hw_devices $dev
refresh_hw_device $dev
program_hw_cfgmem -hw_cfgmem $mem
puts "FLASH: wrote and verified $mcs ($part)"

# load the new contents now, as at power-on
boot_hw_device $dev
puts "FLASH: FPGA reconfigured from the flash"
close_hw_manager
