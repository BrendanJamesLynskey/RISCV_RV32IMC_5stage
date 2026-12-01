#!/usr/bin/env bash
# sim_code.sh — directed test of the running-demo code on the 7-segment display (tb/tb_nexys_a7_code.v):
#   board/sim_code.sh      (needs fpga/secboot/build_board.sh tampered; it is built if missing)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/.." && pwd)"
B="$ROOT/fpga/secboot/build/board_tampered"
[ -f "$B/image.hex" ] || "$ROOT/fpga/secboot/build_board.sh" tampered
iverilog -g2005 -DDIV="${DIV:-15}" -DHEX="\"$B/image.hex\"" -DFUSE="$(cat "$B/fuse.txt")" -o "$B/tb_code.vvp" -I "$ROOT/rtl/pkg" -I "$ROOT/rtl/core" \
  "$ROOT"/rtl/core/*.v "$ROOT"/rtl/cache/*.v "$ROOT"/rtl/bus/*.v "$ROOT"/rtl/periph/*.v "$ROOT/rtl/brv32p_soc.v" \
  "$ROOT"/rtl/board/*.v "$ROOT/tb/tb_nexys_a7_code.v"
vvp -n "$B/tb_code.vvp" +x | tee "$B/sim_code.log"
