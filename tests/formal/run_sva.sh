#!/bin/bash
# SVA-style (immediate-assert) proofs with sby on the bus fabric and the D-cache.
#   tests/formal/run_sva.sh [name ...]      names: axi_fabric axi_fabric_deviation dcache_flat secboot zkr mq_finish
# Native Yosys front end (read -formal); same synchronous-reset copy of the RTL as run_subset.sh.
set -u
REPO=${REPO:-$(cd "$(dirname "$0")/../.." && pwd)}
OUT=${OUT:-$REPO/build/formal/sva}
rm -rf "$OUT"; mkdir -p "$OUT"; cp -r "$REPO/rtl" "$OUT/rtl"
find "$OUT/rtl" -name '*.v' | xargs sed -i 's/posedge clk or negedge rst_n/posedge clk/g'
names=${*:-axi_fabric dcache_flat}
rc=0
for n in $names; do
  sed -e "s|@rtl@|$OUT/rtl|g" -e "s|@sva@|$REPO/tests/formal/sva|g" "$REPO/tests/formal/sva/$n.sby" > "$OUT/$n.sby"
  (cd "$OUT" && timeout "${TIMEOUT:-1800}" sby -f "$n.sby" >/dev/null 2>&1); r=$?
  for l in "$OUT/$n"*/logfile.txt; do echo "$n rc=$r: $(tail -1 "$l" | sed 's/.*\] //')"; done
  [ "$n" = axi_fabric_deviation ] || [ $r -eq 0 ] || rc=1
done
exit $rc
