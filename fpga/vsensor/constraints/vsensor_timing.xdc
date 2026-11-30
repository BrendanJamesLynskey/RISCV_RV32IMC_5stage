## vsensor_timing.xdc — timing exceptions of the sensor build (applied after synthesis). Every exception is listed
## in doc/vsensor.md with the reason; nothing here hides a path that is meant to meet timing.
##
## The clocks: the 100 MHz input (sys_clk_pin, in vsensor_pins.xdc) and the MMCM's two 100 MHz outputs
## (clk0, and clk_cap at +112.5 degrees plus a dynamic fine shift). clk0 -> clk_cap -> clk0 crossings of the
## ordinary logic are timed as ordinary related-clock paths (3.125 ns and 6.875 ns windows); they are NOT excepted.

## E1. The delay line. launch flip-flop (clk0) -> CARRY4 chain -> tap flip-flops (clk_cap). The line is the
## measurement: the transition is meant to be somewhere inside the chain when clk_cap samples, so a path that "fails"
## the 3.125 ns clock relation is the intended behaviour. The paths are cut from the clock relation and bounded instead:
## the datapath (chain and routing) must stay under 8 ns, so a placement or routing blow-up still shows as a violation.
set vs_launch [get_cells -hier -filter {NAME =~ *u_dl/launch_reg}]
set vs_taps   [get_cells -hier -filter {NAME =~ *u_dl/tap_q_reg[*] || NAME =~ *u_dl/lq_reg}]
set_max_delay -datapath_only 8.0 -from $vs_launch -to $vs_taps
## hold: the same pair, no hold requirement (data is meant to arrive at any time relative to clk_cap)
set_false_path -hold -from $vs_launch -to $vs_taps

## E2. The ring oscillator. The ring and its 5-bit divider run on the ring's own net, which is not a clock the tools
## time; the divided bit is synchronised into clk0 by two flip-flops (ASYNC_REG), so the path into the first one is a
## false path. The ring is a combinational loop on purpose: ALLOW_COMBINATORIAL_LOOPS on its nets, and LUTLP-1 is
## downgraded to a warning for the same reason.
set_false_path -to [get_cells -hier -filter {NAME =~ *u_ro/s1_reg}]
set_property ALLOW_COMBINATORIAL_LOOPS TRUE [get_nets -hier -filter {NAME =~ *u_ro/*g_h.r[*]}]
set_property SEVERITY {Warning} [get_drc_checks LUTLP-1]

## E3. Board I/O. Switches, button, reset button and the UART receive line are slow and asynchronous; LEDs, the UART
## transmit line and the STEP/TRIG pins (output flip-flops in the I/O block, constant output delay) have no external
## timing requirement. The instrument measures the phase of STEP and TRIG against the core clock on the board.
set_false_path -from [get_ports {SW0 BTNC CPU_RESETN UART_TXD_IN}]
set_false_path -to   [get_ports {LED[*] UART_RXD_OUT TRIG STEP}]
