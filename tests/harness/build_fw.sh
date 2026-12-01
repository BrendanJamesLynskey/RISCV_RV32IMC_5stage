#!/usr/bin/env bash
# build_fw.sh — the test programs of the top-level harness test: tests/harness/build_fw.sh  ->  build/harness/{th_prog,th_hung}.hex
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
CROSS="${CROSS:-riscv64-unknown-elf-}"
B="$ROOT/build/harness"; mkdir -p "$B"
for p in th_prog th_hung; do
  "${CROSS}gcc" -O2 -falign-loops=4 -march=rv32imc_zicsr -mabi=ilp32 -mcmodel=medany -ffreestanding -static -nostdlib -nostartfiles \
    -T "$ROOT/board/sw/link_board.ld" "$ROOT/tests/bench/crt.S" "$HERE/fw/$p.c" -o "$B/$p.elf"
  "${CROSS}objcopy" -O binary "$B/$p.elf" "$B/$p.bin"
  python3 "$ROOT/tests/isa/elf2hex.py" "$B/$p.bin" "$B/$p.hex"
done
echo "built $B/th_prog.hex $B/th_hung.hex"
