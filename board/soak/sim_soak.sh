#!/usr/bin/env bash
# sim_soak.sh — build the soak ROM and the simulation of the board top level (loader ROM, SW14 up, no dashboard):
#   board/soak/sim_soak.sh   ->  build/soak/tb_soak.vvp  (HARNESS=1: tb_soak_h.vvp, with the test harness)   (soak.py --sim runs it with +rx= +tx= +brk=)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
"$HERE/build_rom.sh" > /dev/null
B="$ROOT/build/soak"
# HARNESS=1: the same top level with the test harness built in (HARNESS_EN = 1, a 3000-clock idle gap), tb_soak_h.vvp
if [ "${HARNESS:-0}" = 1 ]; then OUT=tb_soak_h.vvp; HDEF="-DHARNESS -DHICLK=${HICLK:-3000}"; else OUT=tb_soak.vvp; HDEF=""; fi
iverilog -g2005 -DDIV="${DIV:-15}" $HDEF ${TRACE_DEFS:-} -DHEX="\"$B/image.hex\"" -o "$B/$OUT" -I "$ROOT/rtl/pkg" -I "$ROOT/rtl/core" \
  "$ROOT"/rtl/core/*.v "$ROOT"/rtl/cache/*.v "$ROOT"/rtl/bus/*.v "$ROOT"/rtl/periph/*.v "$ROOT/rtl/brv32p_soc.v" \
  "$ROOT"/rtl/board/*.v "$HERE/tb_soak.v"
echo "built $B/$OUT"
