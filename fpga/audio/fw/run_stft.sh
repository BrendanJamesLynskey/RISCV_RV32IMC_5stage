#!/usr/bin/env bash
# run_stft.sh — build stft_test.c and run it on BRV32P (Icarus; SIM=verilator if set up), compare every case with the
# integer model (the program does, bit for bit), print the cycles per phase for the plain and Xbrvdsp kernels.
# Spike lockstep when SPIKE and the Xbrvdsp library are available (LOCKSTEP=0 to skip).
#   fpga/audio/fw/run_stft.sh            normal run
#   MUT=NOBITREV fpga/audio/fw/run_stft.sh   a mutant (NOBITREV, NOWINDOW, NOSAT, OVERFLOW): must FAIL
# Writes fpga/audio/fw/build_stft[_<mut>]/.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
CROSS="${CROSS:-riscv64-unknown-elf-}"
MARCH="${MARCH:-rv32imc_zicsr}"
MUT="${MUT:-}"
B="$HERE/build_stft${MUT:+_$MUT}"
mkdir -p "$B"
python3 "$ROOT/board/gen_stft_tables.py" > "$B/stft_tables.h"
python3 "$ROOT/board/gen_cqt_tables.py" > "$B/cqt_tables.h"
python3 "$HERE/gen_stft_test_data.py" > "$B/stft_test_data.h"
"${CROSS}gcc" -O2 -falign-loops=4 -DSTFT_MARKS -DSTFT_NO_CYCLES ${MUT:+-DMUT_$MUT} -march="$MARCH" -mabi=ilp32 -mcmodel=medany -ffreestanding \
  -I "$B" -I "$ROOT/board/sw" -I "$ROOT/tests/bench" -static -nostdlib -nostartfiles -T "$ROOT/tests/bench/link.ld" \
  "$HERE/crt_zero.S" "$HERE/stft_test.c" -o "$B/stft_test.elf"
"${CROSS}objcopy" -O binary "$B/stft_test.elf" "$B/stft_test.bin"
python3 "$ROOT/tests/isa/elf2hex.py" "$B/stft_test.bin" "$B/stft_test.hex"
"${CROSS}objdump" -d "$B/stft_test.elf" > "$B/stft_test.dis"
"${CROSS}size" "$B/stft_test.elf" | tail -n 1
tohost=$("${CROSS}nm" "$B/stft_test.elf" | awk '$3 == "tohost" { print $1 }')

. "$ROOT/tests/bench/sim.sh"
sim_build "$B/sim" 16384
result=$(cd "$B" && $(sim_cmd "$B/sim") +hex="$B/stft_test.hex" +tohost="$tohost" +trace="$B/stft_test.trace" \
           +marks="$B/marks.txt" +timeout=${TIMEOUT:-60000000} | grep '^RESULT' || echo "RESULT ERROR (simulator)")
echo "$result"
case "$result" in "RESULT PASS"*) ;; *) exit 1 ;; esac

SPIKE="${SPIKE:-$(command -v spike || ls $HOME/.local/opt/spike/bin/spike 2>/dev/null || true)}"
XBRVDSP_LIB="${XBRVDSP_LIB:-$ROOT/tools/spike_xbrvdsp/build/libxbrvdsp.so}"; [ -f "$XBRVDSP_LIB" ] || XBRVDSP_LIB=$HOME/Claude_sandbox/RISCV_RV32IMC_5stage/tools/spike_xbrvdsp/build/libxbrvdsp.so
if [ "${LOCKSTEP:-1}" = 1 ] && [ -n "$SPIKE" ] && [ -f "$XBRVDSP_LIB" ]; then
  "$SPIKE" --priv=m --isa="${MARCH}" --extlib="$XBRVDSP_LIB" --extension=xbrvdsp -m0x80000000:0x10000 \
    --log-commits "$B/stft_test.elf" 2> "$B/stft_test.spike" || true
  python3 "$ROOT/tests/isa/lockstep.py" "$B/stft_test.trace" "$B/stft_test.spike" | tail -n 1
else
  echo "lockstep: skipped (no Spike / libxbrvdsp.so here)"
fi

python3 "$HERE/stft_cycles.py" "$B/marks.txt"
