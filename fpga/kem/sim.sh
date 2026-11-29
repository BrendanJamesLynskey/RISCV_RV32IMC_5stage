#!/usr/bin/env bash
# sim.sh — build fpga/kem/build/simkem_<be>.vvp: the board's top level running kem_<be>.hex, UART driven by tb_kem_uart.v
#   fpga/kem/sim.sh <ref|ext>            then run it as: vvp -n build/simkem_<be>.vvp +rx=<file> +tx=<file>
# host.py --sim does both. Each backend has its own .vvp (the hex is compiled in), so two runs never share a file.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
be="${1:?ref or ext}"
[ -f "$HERE/build/kem_$be.hex" ] || "$HERE/build.sh" "$be" > /dev/null
iverilog -g2005 -DDIV="${DIV:-15}" -DHEX="\"$HERE/build/kem_$be.hex\"" -o "$HERE/build/simkem_$be.vvp" -I "$ROOT/rtl/pkg" -I "$ROOT/rtl/core" \
  "$ROOT"/rtl/core/*.v "$ROOT"/rtl/cache/*.v "$ROOT"/rtl/bus/*.v "$ROOT"/rtl/periph/*.v "$ROOT/rtl/brv32p_soc.v" \
  "$ROOT"/rtl/board/*.v "$HERE/tb_kem_uart.v"
