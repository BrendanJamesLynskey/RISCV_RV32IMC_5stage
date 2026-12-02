# report_endpoints.tcl — setup slack of every register endpoint, for asic/path_families.py.
# Run by asic/report_endpoints.sh inside the pinned image. Environment: LIBS, RES (results directory),
# STAGE (cts: 4_cts.odb with parasitics estimated from placement; final: 6_final.odb with the extracted SPEF),
# OUT (report file), PLATFORM_DIR.
foreach lib $::env(LIBS) { read_liberty $lib }
if {$::env(STAGE) eq "final"} {
  read_db $::env(RES)/6_final.odb
  read_sdc $::env(RES)/6_final.sdc
  read_spef $::env(RES)/6_final.spef
} else {
  read_db $::env(RES)/4_cts.odb
  read_sdc $::env(RES)/4_cts.sdc
  source $::env(PLATFORM_DIR)/setRC.tcl
  estimate_parasitics -placement
}
report_checks -path_delay max -group_path_count 100000 -endpoint_path_count 1 -format end > $::env(OUT)
