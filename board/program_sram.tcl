# program_sram.tcl — load a bitstream into the Nexys A7's configuration SRAM (volatile) over JTAG.
#
#   vivado -mode batch -source board/program_sram.tcl -tclargs <file.bit>
#
# Only the cable whose serial is 210292AE3B73A is opened; if it is absent the script stops (it never falls
# back to "the first target": another board is on a second cable). Nothing is written to flash.
set bit    [lindex $argv 0]
set serial 210292AE3B73A
open_hw_manager
connect_hw_server
set tg [get_hw_targets -quiet "*/xilinx_tcf/Digilent/$serial"]
if {[llength $tg] != 1} {
  puts "ERROR: cable $serial not found (targets: [get_hw_targets])"
  exit 2
}
open_hw_target $tg
set dev [lindex [get_hw_devices xc7a100t_0] 0]
if {$dev eq ""} { puts "ERROR: no xc7a100t on cable $serial"; exit 3 }
current_hw_device $dev
set_property PROGRAM.FILE $bit $dev
program_hw_devices $dev
refresh_hw_device $dev
puts "DONE=[get_property REGISTER.CONFIG_STATUS.BIT15_DONE $dev] (1 = configured)"
close_hw_target
disconnect_hw_server
close_hw_manager
