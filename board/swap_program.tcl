# swap_program.tcl — put another program into a routed board build without re-implementing it:
#   vivado -mode batch -source board/swap_program.tcl -tclargs <routed.dcp> <program.hex> <out.bit>
# Sets the SRAM block RAMs' INIT strings from the program (board/sram_init.py) on the routed checkpoint and
# writes the bitstream: about a minute, the placement and routing unchanged. Replaces board/make_bit.sh, whose
# updatemem memory map did not round-trip (a program swapped into its own bitstream changed 25,000 bytes).
set dcp [lindex $argv 0]; set hex [file normalize [lindex $argv 1]]; set out [lindex $argv 2]
set here [file dirname [file normalize [info script]]]
file mkdir [file dirname $out]
set tcl [file rootname $out]_init.tcl
exec python3 $here/sram_init.py $hex $tcl
open_checkpoint $dcp
source $tcl
write_bitstream -force $out
puts "wrote $out"
