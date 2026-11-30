#!/usr/bin/env bash
# vivado_secboot.sh — build the secure-boot board bitstream: fpga/secboot/vivado_secboot.sh good|tampered
# Output: build/secboot_<variant>/nexys_a7.bit (+ the timing and utilisation reports). One full Vivado run (~14 min):
# take a heavy slot first (_handoff/take_heavy_slot.sh) and run it under systemd-run --user --scope -p MemoryMax=8G.
# Both variants use the same RTL and the same FUSE_HASH (the genuine application's digest); only the image differs.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
v="${1:?good|tampered}"
"$HERE/build_board.sh" "$v"
B="$HERE/build/board_$v"
cd "$ROOT"
vivado -mode batch -source scripts/vivado_board.tcl -tclargs "$B/image.hex" "build/secboot_$v" \
  SECBOOT_GATE=1 "FUSE_HASH=$(cat "$B/fuse.txt")" "RESET_PC=32'h80000000" "ROM_BASE=32'h80000000" "ROM_LIMIT=32'h80004000"
