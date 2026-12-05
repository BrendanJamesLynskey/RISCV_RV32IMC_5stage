#!/usr/bin/env bash
# run_board.sh — run a CoreMark bitstream on the Nexys A7 and keep the UART log: fpga/coremark/run_board.sh <name> [seconds]
# <name> from fpga/coremark/build.sh. Make its bitstream first: swap the program into a routed board build
#   vivado -mode batch -source board/swap_program.tcl -tclargs build/board/routed.dcp \
#     board/sw/build/<name>.hex build/board_<name>/nexys_a7.bit                    (about a minute)
# or build it with the program inside (scripts/vivado_board.tcl ... build/board_<name>, 11 to 17 minutes). The bitstream is loaded into the FPGA's configuration SRAM over JTAG
# (board/program_sram.tcl; never the flash), and the UART is read from before the load until <seconds> after
# it -> fpga/coremark/build/<name>.board.log
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
name="$1"; secs="${2:-40}"
cd "$ROOT"
bit="build/board_$name/nexys_a7.bit"
[ -f "$bit" ] || { echo "no $bit: build it first (see the header)" >&2; exit 2; }
mkdir -p "$HERE/build"
python3 board/uart_log.py "$secs" > "$HERE/build/$name.board.log" &
log=$!
sleep 1
/opt/Xilinx/2025.2/Vivado/bin/vivado -mode batch -nojournal -nolog -source board/program_sram.tcl \
  -tclargs "$bit" | grep -E "^DONE=|^ERROR"
wait "$log"
tr -d '\r' < "$HERE/build/$name.board.log"
