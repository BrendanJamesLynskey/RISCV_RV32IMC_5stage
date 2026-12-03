# vivado_board.tcl — synthesis, implementation and bitstream of the Nexys A7-100T board build.
#
# Usage (from the repo root):
#   vivado -mode batch -source scripts/vivado_board.tcl -tclargs <program.hex> [out_dir] [GENERIC=value ...]
# The STFT demo build: board/sw/build.sh stft, then ... stft.hex build/stft STFT=1 (doc/stft_demo.md).
# Extra arguments after out_dir are top-level generics passed to synth_design (-generic), for example the
# secure-boot build: SECBOOT_GATE=1 "FUSE_HASH=256'h..." "RESET_PC=32'h80000000" (fpga/secboot/vivado_secboot.sh).
# With none the build is the same as before.
# VERILOG_DEFINES="IC_SETS_DEFAULT=64 ..." (environment) sets macros for synthesis, as in vivado_ooc.tcl: for
# example the cache sizes of rtl/pkg/brv32p_cache.vh, to build another size without editing the RTL.
# <program.hex> is the SRAM's initial image (board/sw/build.sh <name>); the bitstream carries it.
# To run another program without re-implementing, swap the image into the bitstream with
# board/make_bit.sh (updatemem, using the .mmi that board/make_mmi.py writes from sram_cells.txt).
# Reports: timing, utilisation, power (40 C ambient, still air, no heat sink: the settings the board's
# power limits are computed for) and the clocks, in <out_dir>.
set hex [file normalize [lindex $argv 0]]
set out [expr {[llength $argv] > 1 ? [lindex $argv 1] : "build/board"}]
set gens [list USE_MMCM=1]
foreach g [lrange $argv 2 end] { lappend gens $g }
set gargs {}
foreach g $gens { lappend gargs -generic $g }
set vdef {}
if {[info exists ::env(VERILOG_DEFINES)]} { foreach d $::env(VERILOG_DEFINES) { lappend vdef -verilog_define $d } }
set_param general.maxThreads 1
file mkdir $out
set root [pwd]

# The audio blocks of the STFT demo (STFT=1; harmless otherwise: they are not instantiated)
set aud {}
foreach f {pdm_mic cic_decim audio_regs audio_pwm tone_src tone_rom} { lappend aud $root/fpga/audio/rtl/$f.v }
read_verilog [glob $root/rtl/core/*.v $root/rtl/cache/*.v $root/rtl/bus/*.v $root/rtl/periph/*.v $root/rtl/board/*.v] $root/rtl/brv32p_soc.v $aud
set_property include_dirs [list $root/rtl/pkg $root/rtl/core] [current_fileset]
read_xdc $root/board/nexys_a7/nexys_a7.xdc

# The SRAM's initial image is read by $readmemh relative to the run directory
cd $out
file copy -force $hex firmware.hex
synth_design -top nexys_a7_top -part xc7a100tcsg324-1 {*}$gargs {*}$vdef
# The core clock (50 MHz) and the pixel clock (74.25 MHz) are unrelated: the dashboard's numbers cross
# between them held still for 2^22 core cycles (dash_core.v), copied after a 2-flip-flop synchroniser
# (the generated clocks are named after the nets at the MMCM outputs: g_mmcm.clk0 core, g_mmcm.c0 pixel)
set_clock_groups -asynchronous \
  -group [get_clocks g_mmcm.clk0] \
  -group [get_clocks g_mmcm.c0] \
  -group [get_clocks sys_clk_pin]
write_checkpoint -force synth.dcp
report_utilization -file utilization_synth.rpt
opt_design
place_design
phys_opt_design
route_design
write_checkpoint -force routed.dcp
report_timing_summary -max_paths 10 -file timing_summary.rpt
report_clocks -file clocks.rpt
report_utilization -file utilization.rpt
report_clock_utilization -file clock_utilization.rpt
report_drc -file drc.rpt
set_operating_conditions -ambient_temp 40 -airflow 0 -heatsink none
report_power -file power.rpt
# Where the SRAM's block RAMs are placed, for board/make_mmi.py (write_mem_info needs a processor in the design)
set fh [open sram_cells.txt w]
foreach c [get_cells -hier -filter {REF_NAME =~ RAMB36* && NAME =~ u_soc/u_sram/*}] { puts $fh "[get_property NAME $c] [get_property LOC $c]" }
close $fh
write_bitstream -force nexys_a7.bit
puts "BOARD BUILD DONE"
