#!/usr/bin/env bash
# sim.sh — run a board program in simulation on the board's top level: board/sim.sh <name>
# Prints what the UART would show on the host, and the cycle counts the program measured itself.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/.." && pwd)"
name="${1:-bringup}"
mkdir -p "$HERE/sw/build"
iverilog -g2005 -DDIV="${DIV:-15}" -DHEX="\"$HERE/sw/build/$name.hex\"" -o "$HERE/sw/build/tb_$name.vvp" -I "$ROOT/rtl/pkg" -I "$ROOT/rtl/core" \
  "$ROOT"/rtl/core/*.v "$ROOT"/rtl/cache/*.v "$ROOT"/rtl/bus/*.v "$ROOT"/rtl/periph/*.v "$ROOT/rtl/brv32p_soc.v" \
  "$ROOT"/rtl/board/*.v "$ROOT/tb/tb_nexys_a7_top.v"
vvp -n "$HERE/sw/build/tb_$name.vvp" +x | tee "$HERE/sw/build/sim_$name.log"
