#!/usr/bin/env bash
# report_endpoints.sh — setup slack per register endpoint of a asic/run_orfs.sh result, grouped by register
# (asic/path_families.py): which families of paths limit the clock, and by how much.
# Usage: asic/report_endpoints.sh sky130hd|asap7 [cts|final]   (cts: after clock-tree synthesis, parasitics
# estimated from placement, about 25 minutes into the flow; final: the routed layout and its extracted parasitics)
set -euo pipefail
KIT="${1:?sky130hd or asap7}"; STAGE="${2:-final}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IMAGE="${ORFS_IMAGE:-openroad/orfs:26Q4-615-g8ba54e723}"
OUT="$ROOT/build/asic/$KIT"; mkdir -p "$OUT/ppa"
docker run --rm --memory "${MEM:-8g}" -u "$(id -u):$(id -g)" -v "$ROOT:/work/src:ro" -v "$OUT:/work/out" \
  -e STAGE="$STAGE" -e OUT=/work/out/ppa/endpoints_$STAGE.rpt \
  -e RES=/work/out/results/$KIT/brv32p_core/base "$IMAGE" bash -c "
    set -e; source /OpenROAD-flow-scripts/env.sh >/dev/null; cd /OpenROAD-flow-scripts/flow
    export LIBS=\"\$(make -s DESIGN_CONFIG=/work/src/asic/config_$KIT.mk print-LIB_FILES | sed 's/^LIB_FILES: //')\"
    export PLATFORM_DIR=\"\$(make -s DESIGN_CONFIG=/work/src/asic/config_$KIT.mk print-PLATFORM_DIR | sed 's/^PLATFORM_DIR: //')\"
    openroad -no_init -exit /work/src/asic/report_endpoints.tcl
  " > "$OUT/ppa/endpoints_$STAGE.log" 2>&1
PERIOD=$(case $KIT in sky130hd) echo "${CLK_PERIOD:-10.0}";; *) echo "${CLK_PERIOD:-1000}";; esac)
python3 "$ROOT/asic/path_families.py" "$OUT/ppa/endpoints_$STAGE.rpt" "$PERIOD" | tee "$OUT/ppa/families_$STAGE.txt"
