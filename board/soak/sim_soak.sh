#!/usr/bin/env bash
# sim_soak.sh — build the soak ROM and the simulation of the board top level (loader ROM, SW14 up, no dashboard):
#   board/soak/sim_soak.sh   ->  build/soak/tb_soak.vvp   (soak.py --sim runs it with +rx= +tx= +brk=)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
"$HERE/build_rom.sh" > /dev/null
B="$ROOT/build/soak"
iverilog -g2005 -DDIV="${DIV:-15}" ${TRACE_DEFS:-} -DHEX="\"$B/image.hex\"" -o "$B/tb_soak.vvp" -I "$ROOT/rtl/pkg" -I "$ROOT/rtl/core" \
  "$ROOT"/rtl/core/*.v "$ROOT"/rtl/cache/*.v "$ROOT"/rtl/bus/*.v "$ROOT"/rtl/periph/*.v "$ROOT/rtl/brv32p_soc.v" \
  "$ROOT"/rtl/board/*.v "$HERE/tb_soak.v"
echo "built $B/tb_soak.vvp"
