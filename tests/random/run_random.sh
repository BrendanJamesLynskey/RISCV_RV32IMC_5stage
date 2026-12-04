#!/usr/bin/env bash
# run_random.sh — random instruction streams on BRV32P (Icarus), each in lockstep with Spike.
#
# Usage: tests/random/run_random.sh [N [SEED0 [BLOCKS]]]
#        N seeds starting at SEED0 (defaults 20, 1), BLOCKS blocks per program (default 60)
# Each seed: gen_random.py writes a program, the core and Spike run it, lockstep.py compares the
# commit logs instruction by instruction and scripts/pipeview.py checks the pipeline trace
# against the retire trace. Writes tests/random/build/<tag>-<seed>.{S,elf,trace,pipe,spike} and
# build/results.txt. Exits non-zero if any seed fails; a failing seed is rerun with the same number.
# SPIKE, CROSS and IVFLAGS work as in tests/isa/run_isa.sh. TAG names the batch (default "rnd").
# AMO=1 adds the A-extension block to the generator (and the A extension to the assembler and Spike);
# the seeds of a run without AMO=1 are unchanged. Use another TAG for it (the CI uses "rnda").
# CALLS=1 adds the call/return block (nested calls deeper than the return-address stack, x5 links, coroutine
# swaps, calls on a skipped path, ECALL in a subroutine); the seeds without it are unchanged too (TAG "rndc").
# ZB=1 adds the bitmanip block (Zba, Zbb, Zbs: chains, branch operands, addresses, behind M and loads) and the B extension
# to the assembler and Spike; it combines with AMO=1 and CALLS=1 (the CI uses TAG "rndb", "rndba" and "rndbc").
# ZC=1 adds the zcb block (Zcb: c.lbu, c.lhu, c.lh, c.sb, c.sh, c.zext.b, c.sext.b, c.zext.h, c.sext.h, c.not, c.mul; Zicond: czero.eqz,
# czero.nez) and _zcb_zicond to the assembler and Spike; use it with ZB=1 (CI: ZB=1 ZC=1 plain, with AMO and with calls; TAG "rndz", "rndza", "rndzc").
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
ISA="$ROOT/tests/isa"
CROSS="${CROSS:-riscv64-unknown-elf-}"
# the patched Spike (tools/spike_patches) when installed: a single hart keeps its LR reservation across the 5000-instruction quantum
SPIKE="${SPIKE:-$( [ -x "$HOME/.local/opt/spike-soak/bin/spike" ] && echo "$HOME/.local/opt/spike-soak/bin/spike" || command -v spike || true)}"
TAG="${TAG:-rnd}"
N="${1:-20}"; SEED0="${2:-1}"; BLOCKS="${3:-60}"
B="${BUILD:-$HERE/build}"
mkdir -p "$B"
MARCH=rv32imc_zicsr_zifencei
GENARG=""
if [ "${AMO:-0}" = 1 ]; then MARCH=rv32imac_zicsr_zifencei; GENARG=amo; fi
if [ "${CALLS:-0}" = 1 ]; then GENARG="$GENARG calls"; fi
if [ "${ZB:-0}" = 1 ]; then MARCH="${MARCH}_zba_zbb_zbs"; GENARG="$GENARG zb"; fi
# ZC=1: Zcb and Zicond (the zcb block); Zcb's extensions are Zbb's, so ZB=1 goes with it
if [ "${ZC:-0}" = 1 ]; then MARCH="${MARCH}_zcb_zicond"; GENARG="$GENARG zc"; fi
[ -x "$SPIKE" ] || { echo "spike not found (set SPIKE)"; exit 2; }

iverilog -g2005 ${IVFLAGS:-} -o "$B/tb_isa.vvp" -I "$ROOT/rtl/pkg" -I "$ROOT/rtl/core" \
  "$ROOT"/rtl/core/*.v "$ROOT"/rtl/cache/*.v \
  "$ROOT/rtl/bus/axi_interconnect.v" "$ROOT/rtl/bus/axi_sram.v" "$ROOT/rtl/bus/axi_periph_bridge.v" \
  "$ROOT"/rtl/periph/*.v "$ROOT/rtl/brv32p_soc.v" "$ISA/tb_isa.v"

: > "$B/results.txt"
fails=0
for ((s = SEED0; s < SEED0 + N; s++)); do
  out="$B/$TAG-$s"
  python3 "$HERE/gen_random.py" "$s" "$BLOCKS" $GENARG > "$out.S"
  "${CROSS}gcc" -march=$MARCH -mabi=ilp32 -static -mcmodel=medany -nostdlib -nostartfiles \
    -I "$ISA/env" -T "$ISA/env/link.ld" "$out.S" -o "$out.elf"
  "${CROSS}objcopy" -O binary "$out.elf" "$out.bin"
  python3 "$ISA/elf2hex.py" "$out.bin" "$out.hex"
  tohost=$("${CROSS}nm" "$out.elf" | awk '$3 == "tohost" { print $1 }')
  result=$(cd "$B" && vvp -n tb_isa.vvp +hex="$out.hex" +tohost="$tohost" +trace="$out.trace" +pipe="$out.pipe" | grep '^RESULT' || echo "RESULT ERROR (simulator)")
  pipe_out=$(python3 "$ROOT/scripts/pipeview.py" check "$out.pipe" "$out.trace" | tail -n 1) || true
  case "$pipe_out" in "PIPE OK"*) ;; *) result="RESULT FAIL pipe trace" ;; esac
  timeout 120 "$SPIKE" --priv=m --isa=$MARCH -m0x80000000:0x8000 --log-commits "$out.elf" 2> "$out.spike" || true
  ls_out=$(python3 "$ISA/lockstep.py" "$out.trace" "$out.spike" | tail -n 1) || ls_out="FAIL"
  case "$ls_out" in MATCH*) ;; *) result="RESULT FAIL lockstep" ;; esac
  printf '%-10s seed %-6s %s  [lockstep: %s]  [pipe: %s]\n' "$TAG" "$s" "${result#RESULT }" "$ls_out" "${pipe_out#PIPE }" | tee -a "$B/results.txt"
  case "$result" in "RESULT PASS"*) rm -f "$out.bin" "$out.hex" ;; *) fails=$((fails + 1)) ;; esac
done
echo "$((N - fails)) / $N passed" | tee -a "$B/results.txt"
[ "$fails" -eq 0 ]
