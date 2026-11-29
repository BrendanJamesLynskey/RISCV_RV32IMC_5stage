#!/usr/bin/env bash
# sim_dash_unit.sh — simulate the dashboard on its own and save a frame: board/sim_dash_unit.sh [frame]
# Writes board/sw/build/dash_unit_frame.png (see tb/tb_dash_unit.v for what is and is not checked).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/.." && pwd)"
B="$HERE/sw/build"; mkdir -p "$B"
iverilog -g2005 -o "$B/tb_dash_unit.vvp" "$ROOT/rtl/board/dash_core.v" "$ROOT/rtl/board/vga_dash.v" "$ROOT/rtl/board/dash_text.v" \
  "$ROOT/rtl/board/font_rom.v" "$ROOT/tb/tb_dash_unit.v"
vvp -n "$B/tb_dash_unit.vvp" +frame="${1:-3}" +ppm="$B/dash_unit_frame.ppm" | tee "$B/dash_unit.log"
# 1280x720@60: 1650 pixels a line, 40-pixel hsync, 5-line vsync
grep -q "hsync 40 pixels, line 1650 pixels, vsync 5 lines" "$B/dash_unit.log"
python3 - "$B/dash_unit_frame.ppm" "$B/dash_unit_frame.png" <<'PY'
import sys
from PIL import Image
t = open(sys.argv[1]).read().split()
w, h = int(t[1]), int(t[2])
v = [int(x) * 17 for x in t[4:]]
im = Image.new("RGB", (w, h)); im.putdata([(v[i], v[i + 1], v[i + 2]) for i in range(0, len(v), 3)])
im.save(sys.argv[2])
PY
