#!/usr/bin/env bash
# run_dspcmp.sh — the comparison of Xbrvdsp with the standard alternatives
# (doc/dsp_vs_standard.md): FIR, energy, biquad and FFT as RV32IM fixed point,
# Xbrvdsp fixed point, float32 with soft float (all three measured on the RTL),
# and float32 on an RV32IMF core (estimated: Spike instruction counts and a
# stated timing model, dspcmp_model.py).
#
# Usage: tests/bench/run_dspcmp.sh
# Needs: riscv64-unknown-elf-gcc with the rv32imac/ilp32 and rv32imafc/ilp32f
#        multilibs (libgcc), iverilog (or SIM=verilator: take a heavy slot), Spike
#        ($SPIKE or on the PATH) and the Xbrvdsp model ($XBRVDSP_LIB, built by
#        tools/spike_xbrvdsp/build.sh), python3 with numpy (matplotlib for the chart).
# Steps:
#   1. build dspcmp.elf (FIXED=1, rv32imac) and dspcmp_f.elf (FIXED=0, rv32imafc)
#   2. run dspcmp.elf on the RTL (+marks, +trace; skipped if already run on the
#      same image, RERUN=1 forces) and on Spike; lockstep check
#   3. run dspcmp_f.elf on Spike (commit log)
#   4. dspcmp_report.py: cycles, the model's check against the RTL, the F
#      estimate, SNR, code size; writes build/dspcmp/report.md and report.json,
#      and (PLOT=1) doc/img/dsp_vs_standard.svg
# Icarus 12 takes about 25 minutes for the RTL run; Verilator about 20 s after its build.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
CROSS="${CROSS:-riscv64-unknown-elf-}"
B="$HERE/build/dspcmp"
mkdir -p "$B"
SPIKE="${SPIKE:-$(command -v spike || true)}"
[ -x "$SPIKE" ] || { echo "run_dspcmp.sh: Spike not found (set SPIKE=)" >&2; exit 1; }
XBRVDSP_LIB="${XBRVDSP_LIB:-$ROOT/tools/spike_xbrvdsp/build/libxbrvdsp.so}"
RERUN="${RERUN:-0}"

python3 "$HERE/gen_data.py" > "$B/bench_data.h"
python3 "$HERE/gen_dspcmp.py" header > "$B/dspcmp_data.h"

COMMON=(-O2 -falign-loops=4 -mcmodel=medany -ffreestanding -fno-strict-aliasing
        -ffunction-sections -fdata-sections -I "$B" -I "$HERE")
LINK=(-static -nostdlib -nostartfiles -T "$HERE/link.ld" -Wl,--gc-sections)
build() {   # <elf> <march> <mabi> <FIXED>
  "${CROSS}gcc" "${COMMON[@]}" -march="$2" -mabi="$3" -DFIXED="$4" "${LINK[@]}" \
    "$HERE/crt.S" "$HERE/dspcmp.c" "$HERE/dspcmp_float.c" -lgcc -o "$1"
  "${CROSS}objdump" -d -M no-aliases,numeric "$1" > "${1%.elf}.dis"
}
build "$B/dspcmp.elf"   rv32imac_zicsr  ilp32  1
build "$B/dspcmp_f.elf" rv32imafc_zicsr ilp32f 0
"${CROSS}objcopy" -O binary "$B/dspcmp.elf" "$B/dspcmp.bin"
python3 "$ROOT/tests/isa/elf2hex.py" "$B/dspcmp.bin" "$B/dspcmp.hex"
tohost=$("${CROSS}nm" "$B/dspcmp.elf" | awk '$3 == "tohost" { print $1 }')

# The RTL run: the cycles of every kernel version except the F estimate
# (skipped when rtl.marks exists for the same program image, rtl.hex: RERUN=1 forces)
if [ "$RERUN" = 1 ] || [ ! -s "$B/rtl.marks" ] || ! cmp -s "$B/dspcmp.hex" "$B/rtl.hex"; then
  . "$HERE/sim.sh"
  sim_build "$B/sim" 16384
  result=$(cd "$B" && $(sim_cmd "$B/sim") +hex="$B/dspcmp.hex" +tohost="$tohost" +trace="$B/rtl.trace" \
             +marks="$B/rtl.marks.tmp" +timeout=8000000 | grep '^RESULT' || echo "RESULT ERROR (simulator)")
  echo "$result"
  case "$result" in "RESULT PASS"*) mv "$B/rtl.marks.tmp" "$B/rtl.marks"; cp "$B/dspcmp.hex" "$B/rtl.hex" ;; *) exit 1 ;; esac
fi

# Spike: the same program in lockstep (and its commit log for the model's
# check), then the F build
"$SPIKE" --priv=m --isa=rv32imac_zicsr --extlib="$XBRVDSP_LIB" --extension=xbrvdsp -m0x80000000:0x10000 \
  --log-commits "$B/dspcmp.elf" 2> "$B/dspcmp.spike" || true
python3 "$ROOT/tests/isa/lockstep.py" "$B/rtl.trace" "$B/dspcmp.spike" | tail -n 1
"$SPIKE" --priv=m --isa=rv32imafc_zicsr -m0x80000000:0x10000 \
  --log-commits "$B/dspcmp_f.elf" 2> "$B/dspcmp_f.spike" || true
tohost_f=$("${CROSS}nm" "$B/dspcmp_f.elf" | awk '$3 == "tohost" { print $1 }')
if grep -q "mem 0x$tohost_f 0x00000001\$" "$B/dspcmp_f.spike"; then echo "F build on Spike: PASS"
else echo "F build on Spike: FAIL (see the tohost store in $B/dspcmp_f.spike)"; exit 1; fi

python3 "$HERE/dspcmp_report.py" "$B" | tee "$B/report.md"
