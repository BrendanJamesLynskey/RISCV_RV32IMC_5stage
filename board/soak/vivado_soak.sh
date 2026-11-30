#!/usr/bin/env bash
# vivado_soak.sh — the soak bitstream: board/soak/vivado_soak.sh  ->  build/soak/nexys_a7.bit (+ the timing and utilisation reports)
# One full Vivado run (~15 min). Take a heavy slot first (_handoff/take_heavy_slot.sh) and run under
# systemd-run --user --scope -p MemoryMax=8G. The image is the loader ROM only; programs arrive over the UART.
# Generics: RESET_PC at the ROM, SOAK_BREAK_RESET on (a serial BREAK resets the SoC), UART at 115200 (the host switches up).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
"$HERE/build_rom.sh"
cd "$ROOT"
vivado -mode batch -source scripts/vivado_board.tcl -tclargs build/soak/image.hex build/soak \
  "RESET_PC=32'h80000000" SOAK_BREAK_RESET=1
