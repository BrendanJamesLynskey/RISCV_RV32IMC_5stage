#!/usr/bin/env bash
# report_ppa.sh — run report_ppa.tcl on a finished asic/run_orfs.sh result.
# Usage: asic/report_ppa.sh sky130hd|asap7   (activity from tests/power/run_saif.sh's SAIFs is used if present)
set -euo pipefail
KIT="${1:?sky130hd or asap7}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IMAGE="${ORFS_IMAGE:-openroad/orfs:26Q4-615-g8ba54e723}"
OUT="$ROOT/build/asic/$KIT"; mkdir -p "$OUT/ppa"
# Switching activity per clock cycle from tests/power/run_saif.sh's SAIFs (10 ns simulation clock), if present
ACTS=""; for b in ref ext; do if [ -f "$ROOT/build/power/$b.saif" ]; then
  python3 "$ROOT/asic/saif_to_activity.py" "$ROOT/build/power/$b.saif" "$ROOT/build/power/${b}_act.txt" tb_isa/dut/u_core 10000 >/dev/null
  ACTS="$ACTS $b=/work/src/build/power/${b}_act.txt"; fi; done
docker run --rm --memory "${MEM:-8g}" -u "$(id -u):$(id -g)" -v "$ROOT:/work/src:ro" -v "$OUT:/work/out" \
  -e ACTS="$ACTS" -e OUT=/work/out/ppa \
  -e RES=/work/out/results/$KIT/brv32p_core/base "$IMAGE" bash -c "
    set -e; source /OpenROAD-flow-scripts/env.sh >/dev/null; cd /OpenROAD-flow-scripts/flow
    export LIBS=\"\$(make -s DESIGN_CONFIG=/work/src/asic/config_$KIT.mk print-LIB_FILES | sed 's/^LIB_FILES: //')\"
    openroad -no_init -exit /work/src/asic/report_ppa.tcl
  " 2>&1 | tee "$OUT/ppa/report.log"
