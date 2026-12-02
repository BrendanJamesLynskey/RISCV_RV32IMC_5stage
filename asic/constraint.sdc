# constraint.sdc — one clock for brv32p_core in the open-PDK flow (OpenROAD-flow-scripts).
# CLK_PERIOD comes from the environment (asic/run_orfs.sh sets it per kit: ns for sky130hd, ps for ASAP7).
# Inputs and outputs get 20% of the period each side: the core's memory ports talk to caches that would sit
# next to it on the same die, so this is a register-to-register estimate with a margin for the wires.
current_design brv32p_core
set clk_name  core_clock
set clk_port_name clk
set clk_period $::env(CLK_PERIOD)
set clk_io_pct 0.2
set clk_port [get_ports $clk_port_name]
create_clock -name $clk_name -period $clk_period $clk_port
set non_clock_inputs [all_inputs -no_clocks]
set_input_delay  [expr $clk_period * $clk_io_pct] -clock $clk_name $non_clock_inputs
set_output_delay [expr $clk_period * $clk_io_pct] -clock $clk_name [all_outputs]
