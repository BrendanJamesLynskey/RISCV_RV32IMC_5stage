#!/usr/bin/env bash
# run_ct.sh — the constant-time study (doc/constant_time.md): one ML-KEM-512
# Decaps on BRV32P (Icarus) per case, each in a fresh simulation so every case
# starts from the same cold core, and a table of the cycles.
#
# Usage: tests/bench/run_ct.sh [ref|ext] [case ...]
#        LEAKY=1 tests/bench/run_ct.sh ...   the deliberately leaky compare
#                                            (-DKEM_LEAKY_COMPARE; teaching aid)
#        WARM=1  tests/bench/run_ct.sh ...   one untimed valid Decaps first
#        REUSE=1 keep a case whose marks file is already complete
#        JOBS=2  parallel simulations (each is ~1.5 million cycles of Icarus)
#        MASKED=1 tests/bench/run_ct.sh ..   the first-order masked Decaps (mlkem_masked.inc, doc/masked_mlkem.md);
#                                            the core's Zkr source (with LOCKSTEP=1 a fixed mask stream instead);
#                                            BROKEN=1: the deliberately broken mask, labelled
#        SEP=<n> (with MASKED=1): build with -DMASK_SEP=<n>, the constant writes between shares (0 = none: the plain C of
#                                            the first masked version; unset = the default in mlkem_masked.inc)
#        SIM=verilator  (a model built by tests/leakage/run_leak.sh can serve: tests/bench/build/simct/obj -> its obj directory)
#        LOCKSTEP=1 tests/bench/run_ct.sh .. check each run against Spike
#                                            (default: off; the KEM runs of
#                                            run_kem.sh check the same code)
# A case is name:byte:xor — the valid ciphertext with ct[byte] ^= xor (xor 0 is the valid one;
# byte 65535 = a random ciphertext, seed xor). tests/bench/ct_cases.py says whether a case changes the
# recovered message m: a low-bit flip does not, so only the compare differs; the default cases: valid, p100 (a
# low-bit flip, m unchanged), v1 (v part), u1 and u2 (u part) and two random ciphertexts: m changes in all but p100.
# 400, 700, 767 and the model's own tamper (byte 100, 0x5A).
# Writes tests/bench/build/ct_<be>[_leaky][_warm].{txt,json} (cycles per case).
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
CROSS="${CROSS:-riscv64-unknown-elf-}"
MARCH="${MARCH:-rv32imc_zicsr}"
MARCH_ZK="${MARCH}_zbkb_zbkc_zbkx_zknh_zkne_zknd"
B="$HERE/build"
mkdir -p "$B"
MEM_WORDS=32768
JOBS="${JOBS:-2}"
LOCKSTEP="${LOCKSTEP:-0}"
SPIKE="${SPIKE:-$(command -v spike || true)}"
[ -x "$SPIKE" ] || LOCKSTEP=0

be="${1:-ref}"; [ $# -gt 0 ] && shift
cases=("$@")
[ ${#cases[@]} -eq 0 ] && cases=(valid:0:0 p100:100:1 v1:700:0x88 u1:0:0xFF u2:300:0xFF rnd1:65535:1 rnd2:65535:2)

tag="$be"; defs=(); [ "${LEAKY:-0}" = 1 ] && { tag="${tag}_leaky"; defs+=(-DKEM_LEAKY_COMPARE); }
if [ "${MASKED:-0}" = 1 ]; then
  tag="${tag}_masked"; defs+=(-DKEM_MASKED)
  [ "${BROKEN:-0}" = 1 ] && { tag="${tag}_broken"; defs+=(-DKEM_BROKEN_MASK); }
  [ "$LOCKSTEP" = 1 ] && defs+=(-DMASK_SEED_LOCKSTEP)
  [ -n "${SEP:-}" ] && { tag="${tag}_sep$SEP"; defs+=(-DMASK_SEP="$SEP"); }   # share separation: constant writes between shares (doc/masked_mlkem.md); unset = the default
fi
[ "${WARM:-0}" = 1 ] && { tag="${tag}_warm"; defs+=(-DCT_WARM=1); }
case "$be" in
  ref) srcs=("$HERE/mlkem.c") ;;
  ext) srcs=("$B/ct_mlkem_x.o"); defs+=(-DMLKEM_EXT) ;;
  *) echo "unknown back end: $be (ref or ext)"; exit 2 ;;
esac

python3 "$HERE/gen_data.py" > "$B/bench_data.h"
python3 "$HERE/gen_kem.py" > "$B/kem_data.h"
CFLAGS=(-O2 -falign-loops=4 -mabi=ilp32 -mcmodel=medany -ffreestanding -I "$B" -I "$HERE")
"${CROSS}gcc" "${CFLAGS[@]}" -march="$MARCH_ZK" -c "$HERE/mlkem_x.c" -o "$B/ct_mlkem_x.o"
"${CROSS}gcc" "${CFLAGS[@]}" -march="$MARCH" -c "$HERE/keccak.c" -o "$B/ct_keccak.o"

. "$HERE/sim.sh"
[ -d "$B/simct" ] && [ -f "$B/simct/tb.vvp" -o -f "$B/simct/obj/vtb" ] || sim_build "$B/simct" $MEM_WORDS

run_case() {
  local name="$1" pos="$2" xr="$3" out="$B/ct_${tag}_$1"
  if [ "${REUSE:-0}" = 1 ] && grep -q '^1 ' "$out.marks" 2>/dev/null; then echo "ct_${tag}_$name: reused"; return 0; fi
  "${CROSS}gcc" "${CFLAGS[@]}" "${defs[@]}" -DCT_POS="$pos" -DCT_XOR="$xr" -march="$MARCH" -static -nostdlib -nostartfiles \
    -T "$HERE/link_kem.ld" "$HERE/crt.S" "$HERE/ct_main.c" "$B/ct_keccak.o" "$HERE/mlkem_kem.c" "${srcs[@]}" -o "$out.elf"
  "${CROSS}objcopy" -O binary "$out.elf" "$out.bin"
  python3 "$ROOT/tests/isa/elf2hex.py" "$out.bin" "$out.hex"
  local tohost; tohost=$("${CROSS}nm" "$out.elf" | awk '$3 == "tohost" { print $1 }')
  local trace=""; [ "$LOCKSTEP" = 1 ] && trace="+trace=$out.trace"
  local result
  result=$(cd "$B" && $(sim_cmd "$B/simct") +hex="$out.hex" +tohost="$tohost" $trace +marks="$out.marks" +timeout=20000000 \
           | grep '^RESULT' || echo "RESULT ERROR (simulator)")
  echo "ct_${tag}_$name: $result"
  case "$result" in "RESULT PASS"*) ;; *) return 1 ;; esac
  if [ "$LOCKSTEP" = 1 ]; then
    "$SPIKE" --priv=m --isa="$MARCH_ZK${MASKED:+_zkr}" --extlib="${XBRVDSP_LIB:-$ROOT/tools/spike_xbrvdsp/build/libxbrvdsp.so}" --extension=xbrvdsp \
      -m0x80000000:$((MEM_WORDS * 4)) --log-commits "$out.elf" 2> "$out.spike" || true
    local ls_out; ls_out=$(python3 "$ROOT/tests/isa/lockstep.py" "$out.trace" "$out.spike" | tail -n 1)
    echo "ct_${tag}_$name lockstep: $ls_out"
    rm -f "$out.spike" "$out.trace"
    case "$ls_out" in MATCH*) ;; *) return 1 ;; esac
  fi
}

pids=()
fail=0
for c in "${cases[@]}"; do
  IFS=: read -r name pos xr <<< "$c"
  while [ "$(jobs -rp | wc -l)" -ge "$JOBS" ]; do sleep 5; done
  run_case "$name" "$pos" "$xr" &
done
wait || fail=1
[ "$fail" = 0 ] || { echo "a case failed"; exit 1; }
python3 "$HERE/ct_report.py" "$tag" "$B" "${cases[@]}" | tee "$B/ct_$tag.txt"
