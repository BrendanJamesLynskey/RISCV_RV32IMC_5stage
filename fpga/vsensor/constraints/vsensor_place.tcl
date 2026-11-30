## vsensor_place.tcl — hard placement (sourced after synthesis; a Tcl file because it defines a proc; Vivado 2025.2, xc7a100t)
##
## Each delay line is one column of 32 SLICEs (a CARRY4 chain with its 128 tap flip-flops in the same slices),
## inside ONE clock region, so every tap flip-flop of a line sees the same clock-tree segment.
## Three copies, at different distances from the load:
##   u_s0  near   : SLICE_X47, Y54..85, clock region X0Y1 (the load's region, one column beside it)
##   u_s1  other  : SLICE_X60, Y54..85, clock region X1Y1 (the next region to the right, same row)
##   u_s2  far    : SLICE_X60, Y154..185, clock region X1Y3 (two regions up)
## The load generator (32 groups x 125 flip-flops, 125 + 31 LUTs each) is confined to X0Y1 (columns 0-15 and 28-45, rows 50-99: 6800 LUTs).
## Slice columns are from the device's geometry (columns 16-27 of X0Y1 hold block RAM and DSP, not slices).
proc vs_sensor_pblock {name range inst launch_loc} {
  set cells [concat \
    [get_cells -hier -filter "REF_NAME == CARRY4 && NAME =~ *$inst/*"] \
    [get_cells -hier -filter "NAME =~ *$inst/*u_dl/tap_q_reg* || NAME =~ *$inst/*u_dl/lq_reg "]]
  create_pblock $name
  add_cells_to_pblock $name $cells
  resize_pblock $name -add $range
  set_property IS_SOFT FALSE [get_pblocks $name]
  # the launch flip-flop sits beside the first CARRY4 (the first build left it 24 rows away: 1.3 ns of routing before the chain)
  set_property LOC $launch_loc [get_cells -hier -filter "NAME =~ *$inst/*u_dl/launch_reg"]
}
vs_sensor_pblock pb_s0 {SLICE_X47Y54:SLICE_X47Y85}   u_s0 SLICE_X46Y54
vs_sensor_pblock pb_s1 {SLICE_X60Y54:SLICE_X60Y85}   u_s1 SLICE_X59Y54
vs_sensor_pblock pb_s2 {SLICE_X60Y154:SLICE_X60Y185} u_s2 SLICE_X59Y154

create_pblock pb_load
add_cells_to_pblock pb_load [get_cells -hier -filter {NAME =~ *u_load/*}]
resize_pblock pb_load -add {SLICE_X0Y50:SLICE_X15Y99 SLICE_X28Y50:SLICE_X45Y99}
set_property IS_SOFT FALSE [get_pblocks pb_load]
