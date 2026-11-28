#!/usr/bin/env bash
# run_rtl.sh — run the RTOS ELF on the RTL in simulation (tests/isa/tb_isa.v) with the UART monitor and the
# RX feeder. Icarus by default (what CI uses); SIM=verilator VERILATOR=... for the fast simulator.
#   rtos/run_rtl.sh <elf> <outdir> [feed text, default RTOS]
# Writes <outdir>/rtl.uart (what the SoC sent) and rtl.out (the testbench's RESULT line); exit 0 on RESULT PASS.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
ELF="$1"; mkdir -p "$2"; OUT="$(cd "$2" && pwd)"; FEED="${3:-RTOS}"   # absolute: the run below cd's into it
CROSS="${CROSS:-riscv64-unknown-elf-}"
mkdir -p "$OUT"
"${CROSS}objcopy" -O binary "$ELF" "$OUT/rtos.bin"
python3 "$ROOT/tests/isa/elf2hex.py" "$OUT/rtos.bin" "$OUT/rtos.hex"
tohost="$("${CROSS}nm" "$ELF" | awk '$3 == "tohost" { print $1 }')"
FILES=("$ROOT"/rtl/core/*.v "$ROOT"/rtl/cache/*.v "$ROOT/rtl/bus/axi_interconnect.v" "$ROOT/rtl/bus/axi_sram.v"
  "$ROOT/rtl/bus/axi_periph_bridge.v" "$ROOT"/rtl/periph/*.v "$ROOT/rtl/brv32p_soc.v" "$ROOT/tests/isa/tb_isa.v"
  "$HERE/tb/uart_mon.v" "$HERE/tb/uart_feed.v")
iverilog -g2005 -DTB_MEM_DEPTH=8192 -o "$OUT/tb.vvp" -I "$ROOT/rtl/pkg" -I "$ROOT/rtl/core" "${FILES[@]}" || exit 2
( cd "$OUT" && vvp -n tb.vvp +hex="$OUT/rtos.hex" +tohost="$tohost" +uartlog="$OUT/rtl.uart" +feed="$FEED" \
    +timeout="${RTL_TIMEOUT:-3000000}" | grep '^RESULT' > "$OUT/rtl.out" )
cat "$OUT/rtl.out"
grep -q '^RESULT PASS' "$OUT/rtl.out"
