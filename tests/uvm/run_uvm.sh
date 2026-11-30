#!/usr/bin/env bash
# run_uvm.sh - the UVM 1.2 regression for BRV32P in Vivado xsim (stage V4). LOCAL ONLY: xsim comes with Vivado, which is not
# available to GitHub CI; the committed logs under tests/uvm/logs/ are the evidence.
#
# Usage: tests/uvm/run_uvm.sh [options]
#   --seeds "1 2 3"     program seeds (tests/random/gen_random.py <seed> 150 --irq); also feeds xsim's -sv_seed
#   --tests "a b"       UVM tests (default: all of them, see TESTS below)
#   --blocks N          blocks per random program (default 60)
#   --out DIR           build and result directory (default tests/uvm/build)
#   --record DIR        copy the summary, per-run logs and coverage there afterwards (default tests/uvm/logs)
#   --no-build          reuse the elaborated snapshot in --out
#   --rtl DIR           RTL root to simulate (default this repo; a mutant copy for the mutation check)
# Each (test, seed) pair: builds the program once per seed (the V2 generator with --irq, the same assembler flags as
# tests/random), runs Spike on it for the reference (ref/spike_ref.py), then runs xsim. A run passes if its UVM summary
# has no UVM_ERROR or UVM_FATAL, the scoreboard reports finished=1 and xsim exits 0.
# Needs: riscv64-unknown-elf-gcc, Spike (SPIKE, default ~/.local/opt/spike/bin/spike; XBRVDSP_LIB for its extension),
# Vivado 2025.2 (XSIM_BIN, default /opt/Xilinx/2025.2/Vivado/bin). Heavy job: take a slot first (CLAUDE.md rule 4).
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
XSIM_BIN="${XSIM_BIN:-/opt/Xilinx/2025.2/Vivado/bin}"
SPIKE="${SPIKE:-$HOME/.local/opt/spike/bin/spike}"
CROSS="${CROSS:-riscv64-unknown-elf-}"
SEEDS="1 2 3 4 5 6 7 8"
TESTS="t_plain t_waits t_irq_timer t_irq_ext t_irq_nested t_irq_storm t_irq_rand"
BLOCKS=150
OUT="$HERE/build"
RECORD="$HERE/logs"
BUILD=1
RTL="$ROOT"
while [ $# -gt 0 ]; do
  case "$1" in
    --seeds) SEEDS="$2"; shift 2;;
    --tests) TESTS="$2"; shift 2;;
    --blocks) BLOCKS="$2"; shift 2;;
    --out) OUT="$2"; shift 2;;
    --record) RECORD="$2"; shift 2;;
    --no-build) BUILD=0; shift;;
    --rtl) RTL="$2"; shift 2;;
    *) echo "unknown option $1"; exit 2;;
  esac
done
mkdir -p "$OUT/progs" "$OUT/runs"
rm -f "$OUT"/runs/*      # xsim keeps a .backup.log of every log it overwrites; old runs would be recorded
export PATH="$XSIM_BIN:$PATH"
MARCH=rv32imc_zicsr_zifencei

if [ "$BUILD" = 1 ]; then
  echo "== build (xvlog, xelab)"
  ( cd "$OUT" && rm -rf xsim.dir snap* *.log *.pb
    xvlog -d RISCV_FORMAL -i "$RTL/rtl/pkg" -i "$RTL/rtl/core" \
      "$RTL"/rtl/core/*.v "$RTL"/rtl/cache/*.v "$RTL/rtl/bus/axi_interconnect.v" "$RTL/rtl/bus/axi_periph_bridge.v" \
      "$RTL"/rtl/periph/*.v "$RTL/rtl/brv32p_soc.v" > xvlog_rtl.log 2>&1 || { tail -20 xvlog_rtl.log; exit 1; }
    xvlog -sv -L uvm -i "$HERE" "$HERE/dut/axi_sram_uvm.sv" "$HERE/tb/uvm_ifs.sv" "$HERE/brv32p_uvm_pkg.sv" "$HERE/tb/tb_uvm_top.sv" > xvlog_tb.log 2>&1 \
      || { grep -a -E "ERROR|error" xvlog_tb.log | head -40; exit 1; }
    xelab -L uvm -timescale 1ns/1ps -debug off tb_uvm_top -s snap > xelab.log 2>&1 || { tail -30 xelab.log; exit 1; } ) || exit 1
fi

build_prog() {   # seed -> $OUT/progs/p<seed>.{S,elf,hex,syms,spike,ref}
  local s="$1" p="$OUT/progs/p$1"
  [ -f "$p.ref" ] && return 0
  python3 "$ROOT/tests/random/gen_random.py" "$s" "$BLOCKS" --irq > "$p.S" || return 1
  "${CROSS}gcc" -march=$MARCH -mabi=ilp32 -static -mcmodel=medany -nostdlib -nostartfiles -I "$ROOT/tests/isa/env" \
    -T "$ROOT/tests/isa/env/link.ld" "$p.S" -o "$p.elf" || return 1
  "${CROSS}objcopy" -O binary "$p.elf" "$p.bin"
  python3 "$ROOT/tests/isa/elf2hex.py" "$p.bin" "$p.hex"
  "${CROSS}nm" "$p.elf" | awk '$3 ~ /^(tohost|rnd_trap|irq_ctx|irq_init_start|irq_init_end|irq_flag_load|rnd_irq)$/ { print $3, $1 }' > "$p.syms"
  local th; th=$(awk '$1 == "tohost" { print $2 }' "$p.syms")
  timeout 120 "$SPIKE" --priv=m --isa=$MARCH -m0x80000000:0x8000 --log-commits "$p.elf" 2> "$p.spike" || true
  python3 "$HERE/ref/spike_ref.py" "$p.spike" "$th" > "$p.ref"
  rm -f "$p.bin" "$p.spike"
}

: > "$OUT/results.tsv"
printf 'test\tseed\tresult\tuvm_errors\tuvm_fatals\tprogram\tcompared\thandler\ttimer_irqs\text_irqs\tnested\ttraps\tcov_bins\n' > "$OUT/results.tsv"
fail=0; n=0
for s in $SEEDS; do
  build_prog "$s" || { echo "program build failed for seed $s"; exit 1; }
  i=0
  for t in $TESTS; do
    i=$((i + 1)); n=$((n + 1))
    tag="${t}_s$s"; log="$OUT/runs/$tag.log"
    ( cd "$OUT" && xsim snap -runall -sv_seed $((s * 100 + i)) -log "$log" \
        -testplusarg "UVM_TESTNAME=$t" -testplusarg "HEX=$OUT/progs/p$s.hex" -testplusarg "REF=$OUT/progs/p$s.ref" \
        -testplusarg "SYMS=$OUT/progs/p$s.syms" -testplusarg "RVTRACE=$OUT/runs/$tag.rvtrace" -testplusarg "COVOUT=$OUT/runs/$tag.cov" -testplusarg UVM_VERBOSITY=UVM_LOW > "$OUT/runs/$tag.xsim.out" 2>&1 )
    rc=$?
    errs=$(grep -a -E "^UVM_ERROR :" "$log" | tail -1 | awk '{print $NF}'); errs=${errs:-NA}
    fats=$(grep -a -E "^UVM_FATAL :" "$log" | tail -1 | awk '{print $NF}'); fats=${fats:-NA}
    sb=$(grep -a "\[SB_SUMMARY\] program=" "$log" | tail -1)
    field() { echo "$sb" | grep -o "$1=[0-9]*" | head -1 | cut -d= -f2; }
    res=PASS
    if [ "$rc" != 0 ] || [ "$errs" != 0 ] || [ "$fats" != 0 ] || ! echo "$sb" | grep -q "finished=1"; then res=FAIL; fail=$((fail + 1)); fi
    cb=$(grep -a "mirrored bins hit" "$log" | tail -1 | grep -o "hit [0-9]* of [0-9]*" | sed 's/hit //; s/ of /\//')
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$t" "$s" "$res" "$errs" "$fats" "$(field program)" "$(field compared_with_spike)" \
      "$(field handler)" "$(field timer_irqs)" "$(field ext_irqs)" "$(field nested)" "$(field traps)" "$cb" | tee -a "$OUT/results.tsv"
  done
done
echo "$((n - fail)) / $n runs passed"
if [ -n "$RECORD" ]; then
  mkdir -p "$RECORD/runs"
  cp "$OUT/results.tsv" "$RECORD/results.tsv"
  for f in "$OUT"/runs/*.log; do
    # keep the UVM part of each log (the report lines, not the simulator banner)
    grep -a -E "UVM_(INFO|WARNING|ERROR|FATAL)|^---|^\*\*" "$f" | grep -a -v "UVM_INFO @ 0: reporter" > "$RECORD/runs/$(basename "$f")"
  done
  cp "$OUT"/runs/*.cov "$RECORD/runs/" 2>/dev/null
  python3 "$HERE/cov_merge.py" "$RECORD/runs" > "$RECORD/coverage_report.md" 2>/dev/null || true
fi
[ "$fail" -eq 0 ]
