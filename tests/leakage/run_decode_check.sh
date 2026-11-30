#!/usr/bin/env bash
# run_decode_check.sh — correctness of the masked decode ON THE CORE (Verilator): every x in [0, q), random shares, through
# decode_shared (decode_bit_acc, the RISC-V assembly routine, when MASK_SEP > 0), against the plain rule. The host test
# cannot run that routine. Prints RESULT PASS if no bit is wrong.
# Usage: SEP=<n> SIMDIR=<built model> tests/leakage/run_decode_check.sh     (SEP unset: the default MASK_SEP; SEP=0: the plain C)
# Needs the same as run_leak.sh (a built model: SIMDIR=tests/leakage/build/sim, or a heavy-slot build).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
BENCH="$ROOT/tests/bench"; B="$HERE/build"; mkdir -p "$B"
CROSS="${CROSS:-riscv64-unknown-elf-}"
MARCH="${MARCH:-rv32imc_zicsr}"
python3 "$BENCH/gen_data.py" > "$BENCH/build/bench_data.h"
python3 "$BENCH/gen_kem.py" > "$BENCH/build/kem_data.h"
mkdir -p "$B/dc"; printf '#define LEAK_N 1\n#define LEAK_TARGET 3\nstatic const unsigned leak_tab[1][2] = {{0, 0}};\n' > "$B/dc/leak_data.h"
defs=(-DLEAK_WINDOWS -DKEM_MASKED -DLEAK_DECODE_CHECK -DLEAK_TARGET=3)
[ -n "${SEP:-}" ] && defs+=(-DMASK_SEP="$SEP")
CFLAGS=(-O2 -falign-loops=4 -mabi=ilp32 -mcmodel=medany -ffreestanding -I "$B/dc" -I "$BENCH/build" -I "$BENCH" -I "$HERE")
"${CROSS}gcc" "${CFLAGS[@]}" -march="$MARCH" -c "$BENCH/keccak.c" -o "$B/dc/keccak.o"
elf="$B/dc/decode_check.elf"
"${CROSS}gcc" "${CFLAGS[@]}" "${defs[@]}" -march="$MARCH" -static -nostdlib -nostartfiles -T "$BENCH/link_kem.ld" \
  "$BENCH/crt.S" "$HERE/leak_main.c" "$B/dc/keccak.o" "$BENCH/mlkem_kem.c" "$BENCH/mlkem.c" -o "$elf"
"${CROSS}objcopy" -O binary "$elf" "$B/dc/decode_check.bin"
python3 "$ROOT/tests/isa/elf2hex.py" "$B/dc/decode_check.bin" "$B/dc/decode_check.hex"
tohost=$("${CROSS}nm" "$elf" | awk '$3 == "tohost" { print $1 }')
SIMDIR="${SIMDIR:-$B/sim}"
cd "$ROOT"
"$SIMDIR/obj/vtb" +hex="$B/dc/decode_check.hex" +tohost="$tohost" +timeout=400000000 | grep '^RESULT'
