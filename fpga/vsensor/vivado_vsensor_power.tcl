# vivado_vsensor_power.tcl — report_power of the routed build for the load bench at each group level.
#
#   vivado -mode batch -source fpga/vsensor/vivado_vsensor_power.tcl -tclargs <out_dir> [rate_mode]
# Opens <out_dir>/routed.dcp. For L = 0..G: groups below L toggle every clock (flip-flops and the XOR LUT tree, 100 %
# activity at 100 MHz: the wave HIGH state; the LOW state is 0 groups), the rest are static; everything else keeps the
# tool's default activity. Operating conditions: 40 C ambient, still air, no heat sink (the settings the board's limit is
# computed for). Writes power_levels.csv (level, total W, dynamic W, static W, junction C) and power_L<n>.rpt.
set out [lindex $argv 0]
set_param general.maxThreads 1
open_checkpoint $out/routed.dcp
set_operating_conditions -ambient_temp 40 -airflow 0 -heatsink none
# group the load's cells by group index once (names are u_top/u_load/g_grp[k].q_reg[i], .q[i]_i_1 and the tree LUTs)
array set qcells {}; array set lcells {}
foreach c [get_cells -hier -filter {NAME =~ *u_load/g_grp*}] {
  if {![regexp {g_grp\[(\d+)\]} [get_property NAME $c] -> k]} continue
  set ref [get_property REF_NAME $c]
  if {[string match FD* $ref]} { lappend qcells($k) $c } elseif {[string match LUT* $ref]} { lappend lcells($k) $c }
}
set G [llength [array names qcells]]
puts "groups found: $G (flip-flops in group 0: [llength $qcells(0)], LUTs: [llength $lcells(0)])"
proc out_nets {cells} { return [get_nets -of_objects [get_pins -of_objects $cells -filter {DIRECTION == OUT}]] }
set en_nets {}
for {set k 0} {$k < $G} {incr k} { lappend en_nets [get_nets -of_objects [get_pins -of_objects [get_cells "u_top/u_load/en_q_reg\[$k\]"] -filter {DIRECTION == OUT}]] }
set fh [open $out/power_levels.csv w]
puts $fh "level,total_w,dynamic_w,static_w,tj_c"
for {set L 0} {$L <= $G} {incr L} {
  reset_switching_activity -all
  for {set k 0} {$k < $G} {incr k} {
    set nq [out_nets $qcells($k)]; set nl [out_nets $lcells($k)]
    if {$k < $L} {
      set_switching_activity -toggle_rate 100.0 -static_probability 0.5 $nq
      set_switching_activity -toggle_rate 100.0 -static_probability 0.5 $nl
      set_switching_activity -toggle_rate 0.0 -static_probability 1.0 [lindex $en_nets $k]
    } else {
      set_switching_activity -toggle_rate 0.0 -static_probability 0.0 $nq
      set_switching_activity -toggle_rate 0.0 -static_probability 0.0 $nl
      set_switching_activity -toggle_rate 0.0 -static_probability 0.0 [lindex $en_nets $k]
    }
  }
  if {$L == 1} { report_switching_activity -file $out/activity_check_L1.rpt [concat [lrange [out_nets $qcells(0)] 0 3] [lrange [out_nets $lcells(0)] 0 3]] }
  set rpt [report_power -return_string -file $out/power_L$L.rpt]
  regexp {Total On-Chip Power \(W\)\s*\|\s*([0-9.]+)} $rpt -> tot
  regexp {Dynamic \(W\)\s*\|\s*([0-9.]+)} $rpt -> dyn
  regexp {Device Static \(W\)\s*\|\s*([0-9.]+)} $rpt -> sta
  regexp {Junction Temperature \(C\)\s*\|\s*([0-9.]+)} $rpt -> tj
  puts $fh "$L,$tot,$dyn,$sta,$tj"
  puts "level $L total $tot W dynamic $dyn W Tj $tj C"
}
close $fh
puts "VSENSOR POWER DONE"
