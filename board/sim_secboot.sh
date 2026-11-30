#!/usr/bin/env bash
# sim_secboot.sh — the secure-boot board top level in simulation: board/sim_secboot.sh [good|tampered]   (SW15=1: banner mode)
# Needs fpga/secboot/build_board.sh <variant> first (it writes the image and the fuse value).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/.." && pwd)"
v="${1:-good}"; SW15="${SW15:-0}"; B="$ROOT/fpga/secboot/build/board_$v"
[ -f "$B/image.hex" ] || "$ROOT/fpga/secboot/build_board.sh" "$v"
iverilog -g2005 -DDIV="${DIV:-15}" -DSW15="${SW15:-0}" -DHEX="\"$B/image.hex\"" -DFUSE="$(cat "$B/fuse.txt")" -o "$B/tb_top$SW15.vvp" -I "$ROOT/rtl/pkg" -I "$ROOT/rtl/core" \
  "$ROOT"/rtl/core/*.v "$ROOT"/rtl/cache/*.v "$ROOT"/rtl/bus/*.v "$ROOT"/rtl/periph/*.v "$ROOT/rtl/brv32p_soc.v" \
  "$ROOT"/rtl/board/*.v "$ROOT/tb/tb_nexys_a7_secboot.v"
vvp -n "$B/tb_top$SW15.vvp" +x | tee "$B/sim_top$SW15.log"
