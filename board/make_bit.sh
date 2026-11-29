#!/usr/bin/env bash
# make_bit.sh — put a program into the board bitstream without re-implementing: board/make_bit.sh <name> [in.bit] [out.bit]
# <name> is a board program built by board/sw/build.sh (board/sw/build/<name>.elf). updatemem rewrites the
# block-RAM initial contents in the bitstream (seconds, no Vivado synthesis or placement).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/.." && pwd)"
name="$1"; in="${2:-$ROOT/build/board/nexys_a7.bit}"; out="${3:-$ROOT/build/board/nexys_a7_$name.bit}"
python3 "$HERE/make_mmi.py" "$(dirname "$in")/sram_cells.txt" "$(dirname "$in")/nexys_a7.mmi"
# updatemem wants the program as a .mem (word-addressed hex)  -- the .hex is one 32-bit word per line
python3 - "$HERE/sw/build/$name.hex" "$HERE/sw/build/$name.mem" <<'PY'
import sys
w = [l.strip() for l in open(sys.argv[1]) if l.strip()]
w += ["00000013"] * (32768 - len(w))      # the SRAM's NOP fill, as the simulation has it
open(sys.argv[2], "w").write("@00000000\n" + "\n".join(w) + "\n")
PY
/opt/Xilinx/2025.2/Vivado/bin/updatemem -force -meminfo "$(dirname "$in")/nexys_a7.mmi" -data "$HERE/sw/build/$name.mem" \
  -proc sram -bit "$in" -out "$out"
echo "wrote $out"
