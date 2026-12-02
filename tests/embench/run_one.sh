#!/usr/bin/env bash
# run_one.sh — run one built Embench benchmark on the BRV32P testbench. Called by
# run_brv32p.py from the benchmark's build directory (the ELF is ./<bench>).
#
# Usage: run_one.sh <bench> [log dir]
# Env:   EMBENCH_SIM   the Verilator testbench directory (sim_build output)
#        CPI=1         also run the CPI breakdown of the timed window through
#                      a named pipe (log dir: <bench>.cpi)
# Prints the testbench output (the console: "mcycle <start> <stop>", and the
# RESULT line) and "marks <cycles>": the cycles between BENCH_MARK 0 and 1.
set -euo pipefail
HERE="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
CROSS="${CROSS:-riscv64-unknown-elf-}"
bench="$1"
L="${2:-$PWD}"
mkdir -p "$L"
elf="$PWD/$bench"
"${CROSS}objcopy" -O binary "$elf" "$L/$bench.bin"
python3 "$ROOT/tests/isa/elf2hex.py" "$L/$bench.bin" "$L/$bench.hex"
sym() { "${CROSS}nm" "$elf" | awk -v s="$1" '$3 == s { print $1 }'; }
args=(+hex="$L/$bench.hex" +tohost="$(sym tohost)" +console="$(sym brv32p_console)" +timeout=400000000
      +marks="$L/$bench.marks" +stats="$L/$bench.stats")
if [ "${CPI:-0}" = 1 ]; then
  F="$L/$bench.fifo"; rm -f "$F"; mkfifo "$F"
  python3 "$ROOT/tests/bench/cpi_breakdown.py" - --marks "$bench:0" --md < "$F" > "$L/$bench.cpi" &
  reader=$!
  "$EMBENCH_SIM/obj/vtb" "${args[@]}" +pipe="$F" > "$L/$bench.log"
  wait "$reader"; rm -f "$F"
else
  "$EMBENCH_SIM/obj/vtb" "${args[@]}" > "$L/$bench.log"
fi
awk '$1 == 0 && !a { a = $2 } $1 == 1 && !b { b = $2 } END { print "marks", b - a }' "$L/$bench.marks" >> "$L/$bench.log"
cat "$L/$bench.log"
grep -q '^RESULT PASS' "$L/$bench.log"
