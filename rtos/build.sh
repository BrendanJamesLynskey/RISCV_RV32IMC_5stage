#!/usr/bin/env bash
# build.sh — build the FreeRTOS demo ELF for BRV32P.
#   rtos/build.sh [outdir]            default outdir rtos/build; env: SAVE_DSP=0 leaves the DSP state out of the
#                                     context; CLKDIV=867 for the board's 115200 baud; CROSS=riscv64-unknown-elf-
# Writes <outdir>/rtos.elf, .map, .dis, .hex (one 32-bit word per line, for $readmemh) and prints the size.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
CROSS="${CROSS:-riscv64-unknown-elf-}"
SAVE_DSP="${SAVE_DSP:-1}"
CLKDIV="${CLKDIV:-8}"
B="${1:-$HERE/build}"
K="$ROOT/third_party/FreeRTOS-Kernel"
mkdir -p "$B"
FLAGS=(-march=rv32imc_zicsr -mabi=ilp32 -mcmodel=medany -Os -ffreestanding -fno-builtin -fno-tree-loop-distribute-patterns
  -ffunction-sections -fdata-sections -Wall -Wno-unused-parameter -DconfigBRV32P_SAVE_DSP="$SAVE_DSP" -DDEMO_UART_CLKDIV="$CLKDIV"
  -I "$HERE" -I "$HERE/include" -I "$HERE/port" -I "$K/include" -I "$K/portable/GCC/RISC-V")
SRC=("$K/tasks.c" "$K/queue.c" "$K/list.c" "$K/timers.c" "$K/portable/MemMang/heap_4.c" "$K/portable/GCC/RISC-V/port.c"
     "$K/portable/GCC/RISC-V/portASM.S" "$HERE/port/port_brv32p.c" "$HERE/demo/main.c" "$HERE/demo/start.S")
"${CROSS}gcc" "${FLAGS[@]}" -static -nostdlib -nostartfiles -T "$HERE/demo/link.ld" -Wl,--gc-sections -Wl,-Map,"$B/rtos.map" \
  "${SRC[@]}" -o "$B/rtos.elf"
"${CROSS}objcopy" -O binary "$B/rtos.elf" "$B/rtos.bin"
python3 "$ROOT/tests/isa/elf2hex.py" "$B/rtos.bin" "$B/rtos.hex"
"${CROSS}objdump" -d "$B/rtos.elf" > "$B/rtos.dis"
"${CROSS}size" "$B/rtos.elf"
