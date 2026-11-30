# vivado_vsensor_amp.tcl — does the leakage amplifier survive synthesis? K = 1, 2, 4, 8 copies of the 32-bit bus.
#   vivado -mode batch -source fpga/vsensor/vivado_vsensor_amp.tcl -tclargs <out_dir>
# Counts the data and sink flip-flops of the copies in the synthesised netlist (expected 32 x K and K) and the totals.
set out [lindex $argv 0]
set_param general.maxThreads 1
file mkdir $out
set here [file dirname [file normalize [info script]]]
read_verilog [glob $here/rtl/*.v]
read_xdc $here/constraints/vsensor_pins.xdc
set fh [open $out/amp_survival.csv w]
puts $fh "amp_k,data_ffs,expected_data_ffs,sink_ffs,expected_sink_ffs,total_ffs,total_luts"
foreach K {1 2 4 8} {
  synth_design -top vsensor_board -part xc7a100tcsg324-1 -generic G=4 -generic SAFE_GROUPS=4 -generic LEV=3 -generic AMP_K=$K
  set d [llength [get_cells -hier -filter {NAME =~ *u_amp/g_copy*c_reg*}]]
  set r [llength [get_cells -hier -filter {NAME =~ *u_amp/g_copy*r_reg*}]]
  set ff [llength [get_cells -hier -filter {IS_SEQUENTIAL && REF_NAME =~ FD*}]]
  set lut [llength [get_cells -hier -filter {REF_NAME =~ LUT*}]]
  puts $fh "$K,$d,[expr {32*$K}],$r,$K,$ff,$lut"
  puts "AMP K=$K data $d sink $r ff $ff lut $lut"
  close_design
}
close $fh
puts "VSENSOR AMP DONE"
