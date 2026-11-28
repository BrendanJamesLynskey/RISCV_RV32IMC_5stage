#!/usr/bin/env bash
# run_all.sh — the RTOS check (CI job `rtos`): build the demo, run the one ELF on the RTL (Icarus) and on the QEMU model,
# compare the UART output. Exit 0 only if both end PASS and the output matches.
#   rtos/run_all.sh [outdir]       env: QEMU (qemu-system-riscv32), SAVE_DSP, CROSS
# Spike has no timer, so the RTOS is not in Spike lockstep (doc/rtos.md).
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${1:-$HERE/build}"
"$HERE/build.sh" "$OUT" || exit 2
qemu_rc=0; rtl_rc=0
"$HERE/run_qemu.py" "$OUT/rtos.elf" "$OUT/qemu" || qemu_rc=$?
"$HERE/run_rtl.sh" "$OUT/rtos.elf" "$OUT/rtl" || rtl_rc=$?
echo "--- RTL UART ---"; cat "$OUT/rtl/rtl.uart"
python3 "$HERE/compare_uart.py" "$OUT/rtl/rtl.uart" "$OUT/qemu/qemu.uart"; cmp_rc=$?
echo "QEMU rc=$qemu_rc  RTL rc=$rtl_rc  compare rc=$cmp_rc"
[ $qemu_rc -eq 0 ] && [ $rtl_rc -eq 0 ] && [ $cmp_rc -eq 0 ]
