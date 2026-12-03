#!/bin/bash
# riscv-formal checks for brv32p_core (RVFI, rtl/pkg/brv32p_rvfi.vh).
#
#   tests/formal/run_subset.sh              fast subset: the CI gate
#   tests/formal/run_subset.sh deep         the depths in checks.cfg (hours)
#   tests/formal/run_subset.sh <check>...   named checks, e.g. insn_add_ch0 reg_ch0
#
# Environment: REPO (default: this checkout), OUT (default: build/formal), OVERLAY (files copied over rtl/),
# JOBS (parallel sby runs, default 2), TIMEOUT (seconds per check, default 1800).
# IMEM_REGISTERED=1: model the instruction memory as a registered read (a core whose I-cache reads one cycle ahead).
# Tools: yosys, sby and boolector (oss-cad-suite), python3.
# Which source fronts the core: native Yosys read_verilog -sv (no slang, no sv2v);
# the core is plain Verilog-2001 plus `include.
set -u
REPO=${REPO:-$(cd "$(dirname "$0")/../.." && pwd)}
OUT=${OUT:-$REPO/build/formal}
JOBS=${JOBS:-2}
TIMEOUT=${TIMEOUT:-1800}
RF=$REPO/third_party/riscv-formal
mode=${1:-fast}
RUN=$OUT/riscv-formal-run
rm -rf "$RUN"; mkdir -p "$RUN/cores/brv32p" "$RUN/src"
# Native Yosys cannot map `always @(posedge clk or negedge rst_n)` when the
# reset branch tests a synchronous flush as well (`if (!rst_n || flush)`). The
# formal copy of the RTL therefore uses a synchronous reset: reset is held for
# the first cycles of every trace, so the checks see the same behaviour. Line
# numbers are unchanged. The sources in rtl/ are not touched.
cp -r "$REPO/rtl" "$RUN/src/rtl"
[ -n "${OVERLAY:-}" ] && cp -r "$OVERLAY"/. "$RUN/src/rtl/"   # try a changed core: files copied over rtl/
find "$RUN/src/rtl" -name '*.v' -o -name '*.vh' | xargs sed -i 's/posedge clk or negedge rst_n/posedge clk/g'
ln -s "$RF/checks" "$RUN/checks"
# riscv-formal's instruction specs, plus our own for the A extension (it has none): tests/formal/insns_a,
# and the instruction list for "isa rv32imac" (rv32imc's list, the ten A specs and the 29 B-extension instructions of
# tests/formal/insns_b.txt, whose specs riscv-formal has; SC.W is not specified, see gen_a_insns.py)
mkdir -p "$RUN/insns"
for f in "$RF"/insns/*; do ln -s "$f" "$RUN/insns/$(basename "$f")"; done
cp "$REPO"/tests/formal/insns_a/insn_*.v "$RUN/insns/"
{ cat "$RF/insns/isa_rv32imc.txt"; echo; ls "$REPO"/tests/formal/insns_a/ | sed -n 's/^insn_\(.*\)\.v$/\1/p'; cat "$REPO/tests/formal/insns_b.txt"; } | sed '/^$/d' > "$RUN/insns/isa_rv32imac.txt"
rm -f "$RUN/insns/isa_rv32imac.v"
cd "$RUN/cores/brv32p"
if [ "$mode" = deep ]; then cfg=checks; else cfg=fast; fi
# wrapper.sv lives in tests/, the RTL in the patched copy
sed -e "s|@repo@/tests|$REPO/tests|g" -e "s|@repo@|$RUN/src|g" "$REPO/tests/formal/brv32p/checks.cfg" > "$cfg.cfg"
[ -n "${IMEM_REGISTERED:-}" ] && sed -i 's/^`define BRV32P_IMEM_MODEL$/`define BRV32P_IMEM_MODEL\n`define BRV32P_IMEM_REGISTERED/' "$cfg.cfg"
if [ "$cfg" = fast ]; then   # the CI gate: modest depths
  python3 - "$cfg.cfg" <<'PY'
import re, sys
p = sys.argv[1]; s = open(p).read()
s = re.sub(r"\[depth\].*?\n\n", """[depth]
insn            12
reg       10    14
pc_fwd    10    14
pc_bwd    10    14
liveness  1  10 28
unique    1  10 14
causal    10    14

""", s, flags=re.S)
s = s.replace("`define BRV32P_MAXWAIT 3", "`define BRV32P_MAXWAIT 1")   # CI: memory never stalls the core twice in a row
open(p, "w").write(s)
PY
fi
python3 "$RF/checks/genchecks.py" "$cfg" > genchecks.log 2>&1 || { cat genchecks.log; exit 2; }
case "$mode" in
  fast|deep) names=$(ls "$cfg" | grep '\.sby$' | sed 's/\.sby$//') ;;
  *) names="$*" ;;
esac
printf '%s\n' $names | xargs -P "$JOBS" -I{} sh -c "timeout $TIMEOUT sby -f $cfg/{}.sby >/dev/null 2>&1; true"
# the result of each check is the last line of its sby log: DONE (PASS|FAIL|UNKNOWN|ERROR, rc=...)
for n in $names; do
  echo "$n $(tail -1 "$cfg/$n/logfile.txt" 2>/dev/null | sed -n 's/.*DONE (\([A-Z]*\).*/\1/p' | grep . || echo MISSING)"
done > results.txt
pass=$(grep -c ' PASS$' results.txt); total=$(wc -l < results.txt)
echo "riscv-formal ${mode}: $pass/$total checks pass (results: $PWD/results.txt)"
grep -v ' PASS$' results.txt
[ "$pass" = "$total" ]
