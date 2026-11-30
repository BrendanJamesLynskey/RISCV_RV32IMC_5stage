#!/usr/bin/env bash
# run_mutants.sh - the mutation check of the UVM bench: each mutant of tests/uvm/mutants.tsv is one textual change to the RTL,
# applied to a scratch copy; the bench (a subset of tests, a few seeds) must fail on it. The kill rate is in tests/uvm/logs/mutants.tsv.
# Usage: tests/uvm/run_mutants.sh [--seeds "1 2"] [--tests "..."] [--only "M1 M2"]
# Heavy job: each mutant is an xelab build plus a few runs; take a slot first.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SEEDS="1 2"; TESTS="t_irq_nested t_irq_storm t_irq_rand t_waits"; ONLY=""
while [ $# -gt 0 ]; do
  case "$1" in
    --seeds) SEEDS="$2"; shift 2;; --tests) TESTS="$2"; shift 2;; --only) ONLY="$2"; shift 2;;
    *) echo "unknown option $1"; exit 2;;
  esac
done
W="$HERE/build_mut"; mkdir -p "$W"
RES="$W/mutants.tsv"
printf 'id\tclass\tresult\tfirst failing run\tchecks that fired\twhat it breaks\n' > "$RES"
while IFS=$'\t' read -r id file old new cls what; do
  [ "$id" = id ] && continue
  [ -n "$ONLY" ] && ! echo " $ONLY " | grep -q " $id " && continue
  d="$W/$id"; rm -rf "$d"; mkdir -p "$d"
  cp -r "$ROOT/rtl" "$d/rtl"
  OLD="$old" NEW="$new" python3 - "$d/$file" <<'PY' || { echo "$id: the change does not apply exactly once"; exit 1; }
import os, sys
p = sys.argv[1]; s = open(p).read(); o = os.environ["OLD"]; n = os.environ["NEW"]
if s.count(o) != 1:
    sys.exit(1)
open(p, "w").write(s.replace(o, n))
PY
  "$HERE/run_uvm.sh" --rtl "$d" --out "$d/out" --seeds "$SEEDS" --tests "$TESTS" --record "" > "$d/run.log" 2>&1
  failed=$(awk -F'\t' '$3 == "FAIL" { print $1 "_s" $2; exit }' "$d/out/results.tsv")
  fired=$(cat "$d"/out/runs/*.log 2>/dev/null | grep -a -o "^UVM_ERROR [^@]*@ [0-9]*: [^ ]* \[[A-Z_0-9]*\]" | sed 's/.*\[//; s/\]//' | sort | uniq -c | sort -rn | awk '{ printf "%s%s(%s)", (n++ ? " " : ""), $2, $1 }')
  if [ -n "$failed" ]; then r=KILLED; else r=SURVIVED; fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$id" "$cls" "$r" "${failed:--}" "${fired:--}" "$what" | tee -a "$RES"
  rm -rf "$d/out/xsim.dir" "$d/rtl"
done < "$HERE/mutants.tsv"
k=$(grep -c KILLED "$RES"); n=$(($(wc -l < "$RES") - 1))
echo "killed $k of $n"
