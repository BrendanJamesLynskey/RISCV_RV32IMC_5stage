#!/usr/bin/env bash
# run_top.sh — the board top level with the harness (Icarus): tests/harness/run_top.sh prog|hung|loader [iclk]
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
B="$ROOT/build/harness"; mkdir -p "$B"
mode="${1:-prog}"; iclk="${2:-3000}"
case "$mode" in
  prog)   "$HERE/build_fw.sh" >/dev/null; HEX="$B/th_prog.hex"; D=-DT_PROG ;;
  hung)   "$HERE/build_fw.sh" >/dev/null; HEX="$B/th_hung.hex"; D=-DT_HUNG ;;
  loader) "$ROOT/board/soak/build_rom.sh" >/dev/null; HEX="$ROOT/build/soak/image.hex"; D=-DT_LOADER ;;
  *) echo "usage: $0 prog|hung|loader [iclk]"; exit 2 ;;
esac
iverilog -g2012 $D -DICLK="$iclk" -DHEX="\"$HEX\"" -o "$B/tb_top_$mode.vvp" -I "$HERE" -I "$ROOT/rtl/pkg" -I "$ROOT/rtl/core" \
  "$ROOT"/rtl/core/*.v "$ROOT"/rtl/cache/*.v "$ROOT"/rtl/bus/*.v "$ROOT"/rtl/periph/*.v "$ROOT/rtl/brv32p_soc.v" \
  "$ROOT"/rtl/board/*.v "$HERE/tb_harness_top.v"
stdbuf -oL vvp -n "$B/tb_top_$mode.vvp" | tee "$B/top_$mode.log"
grep -q "^TH-TOP: pass=[0-9]* fail=0" "$B/top_$mode.log"
