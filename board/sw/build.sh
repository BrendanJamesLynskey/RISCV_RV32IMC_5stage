#!/usr/bin/env bash
# build.sh — build a board program: board/sw/build.sh <name>   (board/sw/<name>.c -> build/<name>.elf, .hex)
# The .hex is the SRAM's initial image (one 32-bit word per line), the form the board build and the
# simulation both read.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
CROSS="${CROSS:-riscv64-unknown-elf-}"
name="${1:-bringup}"
B="$HERE/build"; mkdir -p "$B"
"${CROSS}gcc" -O2 -falign-loops=4 ${CFLAGS_EXTRA:-} -march=rv32imc_zicsr -mabi=ilp32 -mcmodel=medany -ffreestanding \
  -static -nostdlib -nostartfiles -T "$HERE/link_board.ld" "$ROOT/tests/bench/crt.S" "$HERE/$name.c" -o "$B/$name.elf"
"${CROSS}objcopy" -O binary "$B/$name.elf" "$B/$name.bin"
python3 "$ROOT/tests/isa/elf2hex.py" "$B/$name.bin" "$B/$name.hex"
"${CROSS}objdump" -d "$B/$name.elf" > "$B/$name.dis"
"${CROSS}size" "$B/$name.elf"
