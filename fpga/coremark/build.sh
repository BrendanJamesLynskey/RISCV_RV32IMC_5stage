#!/usr/bin/env bash
# build.sh — CoreMark for the board: fpga/coremark/build.sh [perf|valid]   (default perf)
#   -> fpga/coremark/build/coremark_<run>_<flags>.elf, .hex, and board/sw/build/<same>.hex for board/make_bit.sh
# The same sources and port as tests/coremark/run_coremark.sh (the pinned EEMBC sources, core_portme.c),
# built with -DBRV32P_BOARD so the output goes to the UART, and linked for the board's 128 KB SRAM
# (board/sw/link_board.ld). The score is CoreMark's own: ticks are mcycle at the board's 50 MHz.
#   OPT="-O2"   ITERATIONS=2000 (about 15 s at 2.7 CoreMark/MHz: EEMBC's rules ask for at least 10 s)
#   MARCH=rv32imac_zicsr_zba_zbb_zbs   (the -march of the published simulation figure)
# Then: fpga/coremark/run_board.sh <name> (its header gives the bitstream build).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
CROSS="${CROSS:-riscv64-unknown-elf-}"
RUN="${1:-perf}"
OPT="${OPT:--O2}"
ITERATIONS="${ITERATIONS:-2000}"
MARCH="${MARCH:-rv32imac_zicsr_zba_zbb_zbs}"
CM="$ROOT/build/coremark"
COREMARK_COMMIT="$(sed -n 's/^COREMARK_COMMIT="\([0-9a-f]*\)".*/\1/p' "$ROOT/tests/coremark/run_coremark.sh")"
if [ ! -d "$CM/.git" ]; then git clone -q https://github.com/eembc/coremark.git "$CM"; fi
[ "$(git -C "$CM" rev-parse HEAD)" = "$COREMARK_COMMIT" ] || git -C "$CM" checkout -q "$COREMARK_COMMIT"
case "$RUN" in
  perf)  RUNDEF=-DPERFORMANCE_RUN=1 ;;
  valid) RUNDEF=-DVALIDATION_RUN=1 ;;
  *) echo "usage: $0 [perf|valid]" >&2; exit 2 ;;
esac
name="coremark_${RUN}_it${ITERATIONS}_$(echo "$OPT" | tr -d ' ' | tr -c 'A-Za-z0-9\n' '_')"
B="$HERE/build"; mkdir -p "$B" "$ROOT/board/sw/build"
sed 's|^#error "You must implement the method uart_send_char.*$|    extern void brv32p_putchar(char); brv32p_putchar(c);|' \
  "$CM/barebones/ee_printf.c" > "$B/ee_printf.c"
grep -q brv32p_putchar "$B/ee_printf.c"
FLAGS_STR="$OPT -march=$MARCH -mabi=ilp32"
"${CROSS}gcc" $OPT -march="$MARCH" -mabi=ilp32 -I "$ROOT/tests/coremark" -I "$CM" -I "$ROOT/tests/bench" \
  -DBRV32P_BOARD $RUNDEF -DITERATIONS="$ITERATIONS" -DTOTAL_DATA_SIZE=2000 -DFLAGS_STR="\"$FLAGS_STR\"" \
  -static -nostdlib -nostartfiles -T "$ROOT/board/sw/link_board.ld" \
  "$ROOT/tests/bench/crt.S" "$ROOT/tests/coremark/core_portme.c" "$B/ee_printf.c" \
  "$CM/core_list_join.c" "$CM/core_main.c" "$CM/core_matrix.c" "$CM/core_state.c" "$CM/core_util.c" \
  -lgcc -o "$B/$name.elf"
"${CROSS}objcopy" -O binary "$B/$name.elf" "$B/$name.bin"
python3 "$ROOT/tests/isa/elf2hex.py" "$B/$name.bin" "$B/$name.hex"
"${CROSS}objdump" -d "$B/$name.elf" > "$B/$name.dis"
cp "$B/$name.hex" "$ROOT/board/sw/build/$name.hex"
"${CROSS}size" "$B/$name.elf"
echo "$name"
