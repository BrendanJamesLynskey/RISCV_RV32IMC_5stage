#!/usr/bin/env bash
# sim_dash.sh — run a board program with the dashboard in simulation and save a frame as PNG:
#   board/sim_dash.sh <program> [frame] [log2]       (default: menu, frame 3, interval 2^14 cycles)
# The program is built with a short DWELL so the benchmarks change within the run. Writes board/sw/build/<program>_frame.png.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/.." && pwd)"
name="${1:-menu}"; frame="${2:-3}"; log2="${3:-14}"
CFLAGS_EXTRA="-DDWELL=${DWELL:-300000}u" "$HERE/sw/build.sh" "$name" > /dev/null
B="$HERE/sw/build"
iverilog -g2005 -DLOG2="$log2" -DHEX="\"$B/$name.hex\"" -o "$B/tbd_$name.vvp" -I "$ROOT/rtl/pkg" -I "$ROOT/rtl/core" \
  "$ROOT"/rtl/core/*.v "$ROOT"/rtl/cache/*.v "$ROOT"/rtl/bus/*.v "$ROOT"/rtl/periph/*.v "$ROOT/rtl/brv32p_soc.v" \
  "$ROOT"/rtl/board/*.v "$ROOT/tb/tb_dash_frame.v"
vvp -n "$B/tbd_$name.vvp" +frame="$frame" +ppm="$B/${name}_frame.ppm" | tee "$B/dash_$name.log"
python3 - "$B/${name}_frame.ppm" "$B/${name}_frame.png" <<'PY'
import sys
from PIL import Image
t = open(sys.argv[1]).read().split()
w, h, mx = int(t[1]), int(t[2]), int(t[3])
v = [int(x) * 17 for x in t[4:]]
im = Image.new("RGB", (w, h)); im.putdata([(v[i], v[i + 1], v[i + 2]) for i in range(0, len(v), 3)])
im.save(sys.argv[2])
PY
