#!/usr/bin/env bash
# run_leak.sh — simulate the leakage-assessment windows (doc/leakage_assessment.md) on BRV32P with Verilator and
# write the per-cycle toggle traces of the power model (leak_probe.vh).
#
# Usage: tests/leakage/run_leak.sh <build> <target> <n> <seed>
#   build   unmasked | masked | broken       (broken = -DKEM_BROKEN_MASK, the deliberately broken decode)
#   target  1 decode | 2 compare (as built) | 3 compare of shares (masked) | 4 AES first round (Zkne)
#   n       traces;  seed  the input table's seed (use different seeds for independent repeats)
# Output: tests/leakage/build/<build>_t<target>_s<seed>.{trace,classes} and a line "RESULT ..." from the simulator.
# Needs: Verilator (SIM=verilator; VERILATOR_ROOT as ~/.local/opt/verilator-5048/env.sh sets), riscv64-unknown-elf-gcc.
# The Verilator build is a heavy job: take a slot first (CLAUDE.md, rule 4).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
BENCH="$ROOT/tests/bench"
CROSS="${CROSS:-riscv64-unknown-elf-}"
MARCH="${MARCH:-rv32imc_zicsr}"
MARCH_ZK="${MARCH}_zbkb_zbkc_zbkx_zknh_zkne_zknd"
B="$HERE/build"; mkdir -p "$B" "$BENCH/build"
build="$1"; target="$2"; n="$3"; seed="$4"
tag="${build}_t${target}_s${seed}"

python3 "$BENCH/gen_data.py" > "$BENCH/build/bench_data.h"
python3 "$BENCH/gen_kem.py" > "$BENCH/build/kem_data.h"
python3 "$HERE/gen_leak_inputs.py" "$target" "$n" "$seed" "$B/leak_data.h" "$B/$tag.classes"

defs=(-DLEAK_WINDOWS)
case "$build" in
  unmasked) ;;
  masked) defs+=(-DKEM_MASKED) ;;
  broken) defs+=(-DKEM_MASKED -DKEM_BROKEN_MASK) ;;
  *) echo "unknown build: $build"; exit 2 ;;
esac
CFLAGS=(-O2 -falign-loops=4 -mabi=ilp32 -mcmodel=medany -ffreestanding -I "$B" -I "$BENCH/build" -I "$BENCH" -I "$HERE")
"${CROSS}gcc" "${CFLAGS[@]}" -march="$MARCH" -c "$BENCH/keccak.c" -o "$B/leak_keccak.o"
elf="$B/$tag.elf"
if [ "$target" = 4 ]; then
  "${CROSS}gcc" "${CFLAGS[@]}" -march="$MARCH_ZK" -static -nostdlib -nostartfiles -T "$BENCH/link_kem.ld" \
    "$BENCH/crt.S" "$HERE/leak_aes.c" -o "$elf"
else
  "${CROSS}gcc" "${CFLAGS[@]}" "${defs[@]}" -DLEAK_TARGET="$target" -march="$MARCH" -static -nostdlib -nostartfiles \
    -T "$BENCH/link_kem.ld" "$BENCH/crt.S" "$HERE/leak_main.c" "$B/leak_keccak.o" "$BENCH/mlkem_kem.c" "$BENCH/mlkem.c" -o "$elf"
fi
"${CROSS}objcopy" -O binary "$elf" "$B/$tag.bin"
python3 "$ROOT/tests/isa/elf2hex.py" "$B/$tag.bin" "$B/$tag.hex"
tohost=$("${CROSS}nm" "$elf" | awk '$3 == "tohost" { print $1 }')

. "$BENCH/sim.sh"
export SIM=verilator
export VERILATOR="${VERILATOR:-verilator}"
if [ ! -x "$B/sim/obj/vtb" ]; then sim_build "$B/sim" 32768 -DLEAK_PROBE -I"$ROOT"; fi
cd "$ROOT"
"$B/sim/obj/vtb" +hex="$B/$tag.hex" +tohost="$tohost" +leak="$B/$tag.trace" +timeout=400000000 | grep '^RESULT'
