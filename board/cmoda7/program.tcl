# program.tcl - load a bitstream into the Cmod A7 over JTAG (volatile: lost at
# power-off). vivado -mode batch -source program.tcl -tclargs FILE.bit
set bit [lindex $argv 0]
open_hw_manager
connect_hw_server
open_hw_target
set dev [lindex [get_hw_devices xc7a35t*] 0]
current_hw_device $dev
set_property PROGRAM.FILE $bit $dev
program_hw_devices $dev
puts "PROGRAM: loaded $bit"
close_hw_manager
