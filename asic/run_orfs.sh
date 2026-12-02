#!/usr/bin/env bash
# run_orfs.sh — brv32p_core from RTL to a routed layout on an open PDK, in the pinned
# OpenROAD-flow-scripts image (Yosys synthesis, OpenROAD floorplan/place/CTS/route, OpenSTA timing and power).
# Usage: asic/run_orfs.sh sky130hd|asap7 [make target, default: finish]
# CLK_PERIOD overrides the kit default (sky130hd 10.0 ns, asap7 1000 ps).
# Results: build/asic/<kit>/{logs,reports,results}/<kit>/brv32p_core/base/
set -euo pipefail
KIT="${1:?sky130hd or asap7}"; TARGET="${2:-finish}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IMAGE="${ORFS_IMAGE:-openroad/orfs:26Q4-615-g8ba54e723}"
OUT="$ROOT/build/asic/$KIT"; mkdir -p "$OUT"
ENVS=(); [ -n "${CLK_PERIOD:-}" ] && ENVS=(-e "CLK_PERIOD=$CLK_PERIOD")
docker run --rm --memory "${MEM:-12g}" --cpus "${CPUS:-6}" -u "$(id -u):$(id -g)" "${ENVS[@]}" \
  -v "$ROOT:/work/src:ro" -v "$OUT:/work/out" "$IMAGE" bash -c "
    set -e; source /OpenROAD-flow-scripts/env.sh >/dev/null
    make -C /OpenROAD-flow-scripts/flow DESIGN_CONFIG=/work/src/asic/config_$KIT.mk WORK_HOME=/work/out $TARGET
  " 2>&1 | tee "$OUT/run_$TARGET.log"
