#!/usr/bin/env bash
# run_hpm_mix.sh — build and run hpm_mix.S and check the core's hardware counters against cpi_breakdown.py
# at every marker (hpm_check.py). Needs riscv64-unknown-elf-gcc and iverilog. Writes tests/bench/build/hpm/.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
CROSS="${CROSS:-riscv64-unknown-elf-}"
B="$HERE/build/hpm"
mkdir -p "$B"
"${CROSS}gcc" -O2 -march=rv32imc_zicsr_zifencei -mabi=ilp32 -mcmodel=medany -ffreestanding -static -nostdlib -nostartfiles \
  -T "$HERE/link.ld" "$HERE/crt.S" "$HERE/hpm_mix.S" -o "$B/mix.elf"
"${CROSS}objcopy" -O binary "$B/mix.elf" "$B/mix.bin"
python3 "$ROOT/tests/isa/elf2hex.py" "$B/mix.bin" "$B/mix.hex"
tohost=$("${CROSS}nm" "$B/mix.elf" | awk '$3 == "tohost" { print $1 }')
. "$HERE/sim.sh"
sim_build "$B/sim" 16384
result=$(cd "$B" && $(sim_cmd "$B/sim") +hex="$B/mix.hex" +tohost="$tohost" +trace="$B/mix.trace" \
           +pipe="$B/mix.pipe" +hpm="$B/mix.hpm" +timeout=300000 | grep '^RESULT' || echo "RESULT ERROR (simulator)")
echo "$result"
case "$result" in "RESULT PASS"*) ;; *) exit 1 ;; esac
python3 "$ROOT/scripts/pipeview.py" check "$B/mix.pipe" "$B/mix.trace"
python3 "$HERE/cpi_breakdown.py" "$B/mix.pipe" --marks 0,1,2,3,4,5,6,7,8 --crosscheck | tail -n 20 || true
python3 "$HERE/hpm_check.py" "$B/mix.pipe" "$B/mix.hpm"
