#!/usr/bin/env bash
# run_fir.sh — build audio_fir.c and run it on BRV32P (Icarus or SIM=verilator), check the
# outputs against the model (the program does), and print cycles per sample for the plain
# and Xbrvdsp kernels. Spike lockstep (LOCKSTEP=1, needs Spike and the Xbrvdsp library).
#
# Usage: fpga/audio/fw/run_fir.sh
# Needs: riscv64-unknown-elf-gcc, iverilog (or SIM=verilator), python3.
# Writes fpga/audio/fw/build/.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
CROSS="${CROSS:-riscv64-unknown-elf-}"
MARCH="${MARCH:-rv32imc_zicsr}"
B="$HERE/build"
mkdir -p "$B"

python3 "$HERE/gen_audio_data.py" > "$B/audio_data.h"
"${CROSS}gcc" -O2 -falign-loops=4 -march="$MARCH" -mabi=ilp32 -mcmodel=medany -ffreestanding \
  -I "$B" -I "$ROOT/tests/bench" -static -nostdlib -nostartfiles -T "$ROOT/tests/bench/link.ld" \
  "$ROOT/tests/bench/crt.S" "$HERE/audio_fir.c" -o "$B/audio_fir.elf"
"${CROSS}objcopy" -O binary "$B/audio_fir.elf" "$B/audio_fir.bin"
python3 "$ROOT/tests/isa/elf2hex.py" "$B/audio_fir.bin" "$B/audio_fir.hex"
"${CROSS}objdump" -d "$B/audio_fir.elf" > "$B/audio_fir.dis"
tohost=$("${CROSS}nm" "$B/audio_fir.elf" | awk '$3 == "tohost" { print $1 }')

. "$ROOT/tests/bench/sim.sh"
sim_build "$B/sim" 16384
result=$(cd "$B" && $(sim_cmd "$B/sim") +hex="$B/audio_fir.hex" +tohost="$tohost" +trace="$B/audio_fir.trace" \
           +marks="$B/marks.txt" +timeout=4000000 | grep '^RESULT' || echo "RESULT ERROR (simulator)")
echo "$result"
case "$result" in "RESULT PASS"*) ;; *) exit 1 ;; esac

SPIKE="${SPIKE:-$(command -v spike || true)}"
if [ "${LOCKSTEP:-1}" = 1 ] && [ -x "$SPIKE" ]; then
  XBRVDSP_LIB="${XBRVDSP_LIB:-$ROOT/tools/spike_xbrvdsp/build/libxbrvdsp.so}"
  "$SPIKE" --priv=m --isa="${MARCH}" --extlib="$XBRVDSP_LIB" --extension=xbrvdsp -m0x80000000:0x10000 \
    --log-commits "$B/audio_fir.elf" 2> "$B/audio_fir.spike" || true
  python3 "$ROOT/tests/isa/lockstep.py" "$B/audio_fir.trace" "$B/audio_fir.spike" | tail -n 1
fi

python3 - "$B/marks.txt" <<'PY'
import sys
m = {}
for line in open(sys.argv[1]):
    a = line.split()
    if len(a) >= 2: m.setdefault(int(a[0]), int(a[1]))
N = 160
print(f"{'kernel':<28}{'cycles':>8}{'cycles/sample':>15}")
for b, name in [(0, "plain, cold caches"), (2, "plain"), (4, "Xbrvdsp, cold caches"), (6, "Xbrvdsp (dmac.lp)")]:
    c = m[b + 1] - m[b]
    print(f"{name:<28}{c:>8}{c / N:>15.1f}")
print(f"speed-up (warm): {(m[3]-m[2]) / (m[7]-m[6]):.2f}x")
PY
