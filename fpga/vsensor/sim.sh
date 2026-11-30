#!/usr/bin/env bash
# sim.sh — build and run the self-checking bench (behavioural models, no board): fpga/vsensor/sim.sh [+dump]
#   -> fpga/vsensor/build/tb_vsensor.vvp; prints a PASS/FAIL line per failed check and a summary
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$HERE/build"
iverilog -g2012 -o "$HERE/build/tb_vsensor.vvp" -s tb_vsensor "$HERE"/rtl/*.v "$HERE/tb/tb_vsensor.v"
cd "$HERE/build" && vvp -n tb_vsensor.vvp "$@"
