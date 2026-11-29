#!/usr/bin/env bash
# run_zkr_tests.sh — the entropy source's unit bench: normal flow and health tests, then a source that dies
# inside BIST (sample 300) and one that dies after start-up (sample 2000). Icarus only; seconds.
set -euo pipefail
cd "$(dirname "$0")/.."
B=build/zkr; mkdir -p "$B"
iverilog -g2005 -o "$B/tb_zkr.vvp" tb/tb_zkr_entropy.v rtl/periph/zkr_entropy.v rtl/periph/zkr_health.v rtl/periph/zkr_noise_model.v
rc=0
for a in "" "+zkr_stuck_at=300" "+zkr_stuck_at=2000"; do
  out=$(vvp -n "$B/tb_zkr.vvp" $a)
  echo "$out" | sed "s|^|[${a:-normal}] |"
  echo "$out" | grep -q "^TB PASS" || rc=1
done
exit $rc
