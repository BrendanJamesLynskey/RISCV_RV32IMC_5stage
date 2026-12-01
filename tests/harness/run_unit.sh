#!/usr/bin/env bash
# run_unit.sh — directed unit tests of the test harness (Icarus): tests/harness/run_unit.sh [prod|stream]
#   (none)  a short idle gap (3000 clocks), about 20 s
#   prod    the production idle gap (100000 clocks = 2 ms at 50 MHz)
#   stream  the short gap plus the 1000-read test with the STFT-like stream running (several minutes; nightly)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
B="$ROOT/build/harness"; mkdir -p "$B"
case "${1:-}" in
  prod)   DEFS="-DICLK=100000"; N=unit_prod ;;
  stream) DEFS="-DSTREAM"; N=unit_stream ;;
  *)      DEFS=""; N=unit ;;
esac
iverilog -g2012 $DEFS -I "$HERE" -o "$B/tb_$N.vvp" "$ROOT/rtl/board/test_harness.v" "$HERE/tb_test_harness.v"
stdbuf -oL vvp -n "$B/tb_$N.vvp" | tee "$B/$N.log"
grep -q "^TH-UNIT: pass=[0-9]* fail=0" "$B/$N.log"
