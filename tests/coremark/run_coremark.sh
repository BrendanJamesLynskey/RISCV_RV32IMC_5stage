#!/usr/bin/env bash
# run_coremark.sh — EEMBC CoreMark on BRV32P in RTL simulation: fetch the
# pinned CoreMark sources into build/, build them with this directory's port
# (core_portme.c/.h), run on the testbench (tests/isa/tb_isa.v) and report
# CoreMark/MHz from the cycle count (coremark_report.py).
#
# Usage: tests/coremark/run_coremark.sh [perf|valid]       (default perf)
#   OPT="-O2"            the optimisation flags (also: OPT="-O3 -funroll-loops")
#   ITERATIONS=100       CoreMark iterations
#   LOCKSTEP=1           also build with the clock reads replaced by a constant
#                        of the same length (core_portme.c) and compare that
#                        build's run with Spike, instruction by instruction
#                        (and print the window's instruction mix, insn_mix.py)
#   CPI=1                also run the CPI breakdown of the timed region
#                        (tests/bench/cpi_breakdown.py, through a named pipe)
#   MARCH=rv32imac_zicsr_zba_zbb_zbs   the -march (default rv32imac_zicsr; with B the compiler uses sh1add, min, max and so on,
#                        and Spike gets the same -march for the lockstep). BTAG names the run directory.
#   SIM=verilator        the fast simulator (tests/bench/sim.sh); the default is Icarus
#   VTB=<dir>            an already built Verilator testbench directory (sim_build output)
# perf: seeds 0,0,0x66 (the 2K performance run); valid: 0x3415,0x3415,0x66
# (the 2K validation run). Both use TOTAL_DATA_SIZE 2000.
# Writes build/coremark_<run>_<flags>/ under tests/coremark/; exits non-zero if
# the run fails, a CRC is wrong or the lockstep fails.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
CROSS="${CROSS:-riscv64-unknown-elf-}"
RUN="${1:-perf}"
OPT="${OPT:--O2}"
ITERATIONS="${ITERATIONS:-100}"
LOCKSTEP="${LOCKSTEP:-0}"
CPI="${CPI:-0}"
SPIKE="${SPIKE:-$(command -v spike || echo "$HOME/.local/opt/spike/bin/spike")}"
MARCH="${MARCH:-rv32imac_zicsr}"
COREMARK_REPO="https://github.com/eembc/coremark.git"
COREMARK_COMMIT="1f483d5b8316753a742cbf5590caf5bd0a4e4777"   # main, 2 Dec 2026
CM="$ROOT/build/coremark"

# 1. the CoreMark sources, pinned (Apache-2.0; fetched, never copied into the repo)
if [ ! -d "$CM/.git" ]; then
  git clone -q "$COREMARK_REPO" "$CM"
fi
[ "$(git -C "$CM" rev-parse HEAD)" = "$COREMARK_COMMIT" ] || git -C "$CM" checkout -q "$COREMARK_COMMIT"

case "$RUN" in
  perf)  RUNDEF=-DPERFORMANCE_RUN=1 ;;
  valid) RUNDEF=-DVALIDATION_RUN=1 ;;
  *) echo "usage: $0 [perf|valid]" >&2; exit 2 ;;
esac
TAG="${RUN}_it${ITERATIONS}_$(echo "$OPT" | tr -d ' ' | tr -c 'A-Za-z0-9\n' '_')${BTAG:-}"
B="$HERE/build/coremark_$TAG"
mkdir -p "$B"

# barebones ee_printf.c leaves uart_send_char as an #error to fill in: a
# generated copy in build/ calls brv32p_putchar (core_portme.c) instead
sed 's|^#error "You must implement the method uart_send_char.*$|    extern void brv32p_putchar(char); brv32p_putchar(c);|' \
  "$CM/barebones/ee_printf.c" > "$B/ee_printf.c"
grep -q brv32p_putchar "$B/ee_printf.c"

FLAGS_STR="$OPT -march=$MARCH -mabi=ilp32"
CFLAGS=($OPT -march="$MARCH" -mabi=ilp32 -I "$HERE" -I "$CM" -I "$ROOT/tests/bench"
        $RUNDEF -DITERATIONS="$ITERATIONS" -DTOTAL_DATA_SIZE=2000 -DFLAGS_STR="\"$FLAGS_STR\"")

build() {   # build <out.elf> [extra flags]
  local out="$1"; shift
  "${CROSS}gcc" "${CFLAGS[@]}" "$@" -static -nostdlib -nostartfiles -T "$HERE/link.ld" \
    "$ROOT/tests/bench/crt.S" "$HERE/core_portme.c" "$B/ee_printf.c" \
    "$CM/core_list_join.c" "$CM/core_main.c" "$CM/core_matrix.c" "$CM/core_state.c" "$CM/core_util.c" \
    -lgcc -o "$out"
  "${CROSS}objcopy" -O binary "$out" "${out%.elf}.bin"
  python3 "$ROOT/tests/isa/elf2hex.py" "${out%.elf}.bin" "${out%.elf}.hex"
  "${CROSS}objdump" -d "$out" > "${out%.elf}.dis"
}
sym() { "${CROSS}nm" "$1" | awk -v s="$2" '$3 == s { print $1 }'; }

build "$B/coremark.elf"
"${CROSS}size" -A "$B/coremark.elf" > "$B/size.txt"

. "$ROOT/tests/bench/sim.sh"
if [ -n "${VTB:-}" ]; then SIMDIR="$VTB"; else SIMDIR="$B/sim"; sim_build "$SIMDIR" 8192; fi
TIMEOUT=$(( ITERATIONS * 1000000 + 5000000 ))

run_sim() {   # run_sim <elf> <log> [plusargs]
  local elf="$1" log="$2"; shift 2
  (cd "$B" && $(sim_cmd "$SIMDIR") +hex="${elf%.elf}.hex" +tohost="$(sym "$elf" tohost)" \
     +console="$(sym "$elf" brv32p_console)" +timeout="$TIMEOUT" "$@") > "$log"
}

if [ "$CPI" = 1 ]; then
  F="$B/pipe.fifo"; rm -f "$F"; mkfifo "$F"
  python3 "$ROOT/tests/bench/cpi_breakdown.py" - --marks CoreMark:0 --md < "$F" > "$B/cpi.txt" &
  reader=$!
  run_sim "$B/coremark.elf" "$B/console.log" +marks="$B/marks.txt" +stats="$B/stats.txt" +pipe="$F"
  wait "$reader"; rm -f "$F"
else
  run_sim "$B/coremark.elf" "$B/console.log" +marks="$B/marks.txt" +stats="$B/stats.txt"
fi

python3 "$HERE/coremark_report.py" "$B/console.log" "$B/marks.txt" "$B/stats.txt" --flags "$FLAGS_STR" \
  --gcc "$("${CROSS}gcc" --version | head -n 1)" | tee "$B/report.txt"

if [ "$LOCKSTEP" = 1 ]; then
  build "$B/coremark_ls.elf" -DLOCKSTEP_CLOCK
  # the same program apart from the two clock reads: equal addresses, equal size
  cmp -s <("${CROSS}nm" -n "$B/coremark.elf") <("${CROSS}nm" -n "$B/coremark_ls.elf") \
    || { echo "lockstep build differs in layout from the timed build" >&2; exit 1; }
  run_sim "$B/coremark_ls.elf" "$B/console_ls.log" +trace="$B/coremark_ls.trace"
  grep -q '^RESULT PASS' "$B/console_ls.log" || { tail -n 3 "$B/console_ls.log"; exit 1; }
  "$SPIKE" --priv=m --isa="${MARCH}_zicntr" -m0x80000000:0x8000 --log-commits "$B/coremark_ls.elf" \
    2> "$B/coremark_ls.spike" || true
  python3 "$ROOT/tests/isa/lockstep.py" "$B/coremark_ls.trace" "$B/coremark_ls.spike" | tail -n 1 | tee "$B/lockstep.txt"
  python3 "$HERE/insn_mix.py" "$B/coremark_ls.spike" | tee "$B/insn_mix.txt"   # calls, returns, jumps, loads in the window
  rm -f "$B/coremark_ls.trace" "$B/coremark_ls.spike"     # several hundred MB each
fi
