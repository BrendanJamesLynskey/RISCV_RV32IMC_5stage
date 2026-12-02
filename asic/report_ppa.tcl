# report_ppa.tcl — area, timing and power of the routed brv32p_core, from the flow's final database and
# its extracted parasitics (6_final.spef). Run by asic/report_ppa.sh inside the pinned image.
# Environment: LIBS (liberty files), RES (the flow's results directory), OUT (report directory),
# ACTS (optional: name=path pairs from asic/saif_to_activity.py, switching activity from simulation).
foreach lib $::env(LIBS) { read_liberty $lib }
read_db $::env(RES)/6_final.odb
read_sdc $::env(RES)/6_final.sdc
read_spef $::env(RES)/6_final.spef
set out $::env(OUT)
set period [get_property [get_clocks core_clock] period]

# Timing: worst register-to-register path and the slack summary
report_checks -path_delay max -group_path_count 1 -fields {slew cap fanout} -digits 3 > $out/timing_max.rpt
report_checks -path_delay min -digits 3 > $out/timing_min.rpt
set wns [sta::worst_slack -max]
set tns [sta::total_negative_slack -max]
set fh [open $out/summary.txt w]
puts $fh "clock_period $period"
puts $fh "wns $wns"
puts $fh "tns $tns"
puts $fh "fmax_estimate [expr {1.0 / ($period - min(0.0,$wns))}]  (1/(period - WNS), in 1/period units)"

# Area: standard cells only (no fill, taps or decaps), and the die
set block [ord::get_db_block]
set std 0.0; set n 0; set seq 0
foreach inst [$block getInsts] {
  set m [$inst getMaster]
  set name [$m getName]
  if {[regexp {fill|tap|decap|FILLER|TAPCELL|DECAP} $name]} continue
  set a [expr {[$m getWidth] * [$m getHeight]}]
  set std [expr {$std + $a}]; incr n
  if {[regexp -nocase {df|dl|latch|sdf} $name]} { incr seq }
}
set dbu [[ord::get_db_tech] getDbUnitsPerMicron]
set die [$block getDieArea]
puts $fh "std_cell_area_um2 [expr {$std / double($dbu*$dbu)}]"
puts $fh "std_cells $n"
puts $fh "sequential_cells $seq"
puts $fh "die_um [expr {[$die dx]/double($dbu)}] x [expr {[$die dy]/double($dbu)}]"

# Power: vectorless first (every input toggling at the default rate), then each SAIF
report_power -digits 4 > $out/power_vectorless.rpt
report_power -digits 4 -format json > $out/power_vectorless.json
# Activity from simulation: asic/saif_to_activity.py gives toggles per cycle for each named net of the core;
# each goes on the net's driver pin. Where that driver is a one-input cell (an inverter or buffer, as after
# ASAP7's QN-only flip-flops), the same activity also goes on the pin that drives it, one level back.
proc apply_activity {file} {
  # Every flip-flop instance keeps its register's name: pc_wb[3]$_DFFE_PN0P_ -> pc_wb[3]
  set flop [dict create]
  foreach c [all_registers -cells] {
    set cn [get_full_name $c]
    if {[regexp {^(.*)\$_(S?DFF|DLATCH|ALDFF)} $cn -> reg]} { dict set flop $reg $c }
  }
  set fh [open $file]; set hit 0; set miss 0; set back 0; set ff 0
  while {[gets $fh line] >= 0} {
    if {$line eq ""} continue
    lassign $line name act duty
    if {[dict exists $flop $name]} {
      set c [dict get $flop $name]
      foreach p [get_pins -quiet -of_objects $c -filter "direction == output"] {
        set d $duty
        if {[string match *QN [get_full_name $p]]} { set d [expr {1.0 - $duty}] }
        set_power_activity -pins $p -activity $act -duty $d
      }
      incr ff
    }
    set port [get_ports -quiet $name]
    if {$port ne "" && [get_property $port direction] eq "input"} {
      set_power_activity -input_ports $port -activity $act -duty $duty; incr hit; continue
    }
    set net [get_nets -quiet $name]
    if {$net eq ""} { incr miss; continue }
    set drv [get_pins -quiet -of_objects $net -filter "direction == output"]
    if {[llength $drv] != 1} { incr miss; continue }
    set_power_activity -pins $drv -activity $act -duty $duty; incr hit
    set cell [get_cells -of_objects $drv]
    set ins [get_pins -quiet -of_objects $cell -filter "direction == input"]
    if {[llength $ins] == 1} {
      set innet [get_nets -quiet -of_objects $ins]
      if {$innet ne ""} {
        set d2 [get_pins -quiet -of_objects $innet -filter "direction == output"]
        if {[llength $d2] == 1} { set_power_activity -pins $d2 -activity $act -duty $duty; incr back }
      }
    }
  }
  close $fh
  return "$hit $miss $back $ff"
}
if {[info exists ::env(ACTS)] && $::env(ACTS) ne ""} {
  foreach pair $::env(ACTS) {
    lassign [split $pair =] name path
    set r [apply_activity $path]
    puts $fh "activity_$name nets_annotated [lindex $r 0] nets_not_found [lindex $r 1] one_level_back [lindex $r 2] flip_flops [lindex $r 3] of [llength [all_registers]]"
    report_activity_annotation > $out/annotation_$name.rpt
    report_power -digits 4 > $out/power_$name.rpt
    report_power -digits 4 -format json > $out/power_$name.json
  }
}
close $fh
