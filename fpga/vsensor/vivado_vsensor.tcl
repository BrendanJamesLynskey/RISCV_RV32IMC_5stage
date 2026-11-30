# vivado_vsensor.tcl — synthesis, implementation and reports of the sensor + load-step bench (Nexys A7-100T).
#
#   vivado -mode batch -source fpga/vsensor/vivado_vsensor.tcl -tclargs <out_dir> [G] [SAFE_GROUPS] [LEV] [AMP_K] [bitstream]
# Defaults: 16 groups of 625 flip-flops (LEV 4), SAFE_GROUPS 16, no amplifier, no bitstream.
# Reports in <out_dir>: timing, exceptions, clocks, drc, utilisation, power (40 C ambient, still air, no heat sink),
# placement of every chain, routed.dcp. The power sweep over load levels is vivado_vsensor_power.tcl (opens routed.dcp).
set out    [lindex $argv 0]
set G      [expr {[llength $argv] > 1 ? [lindex $argv 1] : 16}]
set SAFE   [expr {[llength $argv] > 2 ? [lindex $argv 2] : 16}]
set LEV    [expr {[llength $argv] > 3 ? [lindex $argv 3] : 4}]
set AMPK   [expr {[llength $argv] > 4 ? [lindex $argv 4] : 0}]
set BIT    [expr {[llength $argv] > 5 ? [lindex $argv 5] : 0}]
set_param general.maxThreads 1
file mkdir $out
set here [file dirname [file normalize [info script]]]
read_verilog [glob $here/rtl/*.v]
read_xdc $here/constraints/vsensor_pins.xdc
cd $out
synth_design -top vsensor_board -part xc7a100tcsg324-1 -generic G=$G -generic SAFE_GROUPS=$SAFE -generic LEV=$LEV -generic AMP_K=$AMPK
read_xdc $here/constraints/vsensor_place.xdc
read_xdc $here/constraints/vsensor_timing.xdc
write_checkpoint -force synth.dcp
report_utilization -file utilization_synth.rpt
# the amplifier's copies in the netlist (K x 32 data flip-flops + K sink flip-flops expected)
set fh [open amp_cells.txt w]
puts $fh "AMP_K $AMPK  data flip-flops [llength [get_cells -hier -filter {NAME =~ *u_amp/g_copy*c_reg*}]]  sink flip-flops [llength [get_cells -hier -filter {NAME =~ *u_amp/g_copy*r_reg*}]]"
close $fh
opt_design
place_design
phys_opt_design
route_design
write_checkpoint -force routed.dcp
report_timing_summary -max_paths 10 -file timing_summary.rpt
report_exceptions -file exceptions.rpt
report_timing -from [get_cells -hier -filter {NAME =~ *u_dl/launch_reg}] -to [get_cells -hier -filter {NAME =~ *u_dl/tap_q_reg[*]}] -max_paths 6 -delay_type max -file timing_delay_line.rpt
report_timing -from [get_clocks -of_objects [get_pins -hier -filter {NAME =~ *u_clk*u_mmcm/CLKOUT1}]] -to [get_clocks -of_objects [get_pins -hier -filter {NAME =~ *u_clk*u_mmcm/CLKOUT0}]] -max_paths 3 -file timing_cap_to_clk0.rpt
check_timing -file check_timing.rpt
report_clocks -file clocks.rpt
report_clock_utilization -file clock_utilization.rpt
report_drc -file drc.rpt
report_utilization -file utilization.rpt
set_operating_conditions -ambient_temp 40 -airflow 0 -heatsink none
report_power -file power_vectorless.rpt
# placement of every sensor cell
set fh [open placement.txt w]
foreach c [get_cells -hier -filter {REF_NAME == CARRY4}] { puts $fh "[get_property NAME $c] [get_property LOC $c]" }
foreach c [get_cells -hier -filter {NAME =~ *u_dl/tap_q_reg[*]}] { puts $fh "[get_property NAME $c] [get_property LOC $c]" }
close $fh
if {$BIT} { write_bitstream -force vsensor.bit }
puts "VSENSOR BUILD DONE"
