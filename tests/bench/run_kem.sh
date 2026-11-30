#!/usr/bin/env bash
# run_kem.sh — build and run the whole of ML-KEM-512 (kem_main.c) on BRV32P
# (Icarus), with the reference arithmetic and with the Xbrvdsp kernels,
# check each in lockstep with Spike, and report cycles per operation.
#
# Usage: tests/bench/run_kem.sh [ref|ext ...]      (default: both, in turn)
#        KECCAK=64|bi|bi_zbkb tests/bench/run_kem.sh ...
#                                                 which Keccak-f[1600]: 64-bit
#                                                 lanes (default), bit-
#                                                 interleaved 32-bit lanes, or
#                                                 those with Zbkb (keccak.c)
#        PIPE=<file or fifo> tests/bench/run_kem.sh ...
#                                                 also write the pipeline trace
#                                                 there (gigabytes: use a fifo
#                                                 read by cpi_breakdown.py -)
#        HOST=1 tests/bench/run_kem.sh             build with the host's gcc
#                                                 and check against the model
#                                                 (no simulation), every
#                                                 Keccak variant
#        MASKED=1 tests/bench/run_kem.sh ...      Decaps through the first-order masked path
#                                                 (mlkem_masked.inc, doc/masked_mlkem.md): with LOCKSTEP=1 the build
#                                                 ignores the seed values (-DMASK_SEED_LOCKSTEP: Spike's entropy is
#                                                 not the core's), so masks are NOT random; LOCKSTEP=0 uses the core's
#                                                 Zkr source. HOST=1 adds masked_host_test.c.
#                                                 BROKEN=1: the deliberately broken mask (-DKEM_BROKEN_MASK), labelled
# Needs: as run_bench.sh. LOCKSTEP=0 skips the Spike check.
# Writes tests/bench/build/kem_<be>.* (kem_<be>_<keccak>.* for the other
# Keccak variants) and prints the report (kem_report.py), also saved as
# build/kem_<be>.txt. Exits non-zero if a result is wrong or
# the lockstep fails.
#
# Each build is a separate program, not part of dsp.elf: it needs 128 KB
# (link_kem.ld; TB_MEM_DEPTH=32768 and Spike's -m must agree) and runs for
# millions of cycles, so the pipeline trace is not written (bench_report.py
# would need gigabytes to read it). The cycles come from the testbench's
# +marks= file instead: the cycle at which each BENCH_MARK retires.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
CROSS="${CROSS:-riscv64-unknown-elf-}"
MARCH="${MARCH:-rv32imc_zicsr}"
MARCH_ZK="${MARCH}_zbkb_zbkc_zbkx_zknh_zkne_zknd"   # mlkem_x.c uses Zbkb's rori and pack
B="$HERE/build"
mkdir -p "$B"
MEM_WORDS=32768

SPIKE="${SPIKE:-$(command -v spike || true)}"
LOCKSTEP="${LOCKSTEP:-1}"
[ -x "$SPIKE" ] || LOCKSTEP=0

python3 "$HERE/gen_data.py" > "$B/bench_data.h"
python3 "$HERE/gen_kem.py" > "$B/kem_data.h"

if [ "${HOST:-0}" = 1 ]; then
  # (the Zbkb variant has no zip/unzip on the host: keccak.c falls back to plain C)
  for kx in 64 bi bi_zbkb; do
    case "$kx" in 64) kdef=() ;; bi) kdef=(-DKECCAK_BI) ;; bi_zbkb) kdef=(-DKECCAK_BI_ZBKB) ;; esac
    gcc -O2 -Wall -Wextra "${kdef[@]}" -I "$B" -I "$HERE" "$HERE/keccak.c" "$HERE/mlkem_kem.c" "$HERE/mlkem.c" \
      "$HERE/kem_main.c" -o "$B/kem_host_ref"
    gcc -O2 -Wall -Wextra "${kdef[@]}" -DMLKEM_EXT -I "$B" -I "$HERE" "$HERE/keccak.c" "$HERE/mlkem_kem.c" \
      "$HERE/mlkem_x_host.c" "$HERE/kem_main.c" -o "$B/kem_host_ext"
    for be in ref ext; do
      if "$B/kem_host_$be"; then echo "host $be, keccak $kx: PASS"; else echo "host $be, keccak $kx: FAIL case $?"; exit 1; fi
    done
  done
  if [ "${MASKED:-0}" = 1 ]; then       # the masked Decaps: decode, CBD and Decaps over the ACVP/model vectors
    python3 "$HERE/gen_masked_vectors.py" ${ACVP_DIR:+"$ACVP_DIR"} > "$B/masked_vectors.bin"
    gcc -O2 -Wall -Wextra -DKEM_MASKED -I "$B" -I "$HERE" "$HERE/keccak.c" "$HERE/mlkem.c" "$HERE/masked_host_test.c" -o "$B/masked_host_ref"
    gcc -O2 -Wall -Wextra -DKEM_MASKED -DMLKEM_EXT -I "$B" -I "$HERE" "$HERE/keccak.c" "$HERE/mlkem_x_host.c" "$HERE/masked_host_test.c" -o "$B/masked_host_ext"
    for be in ref ext; do "$B/masked_host_$be" "$B/masked_vectors.bin" || { echo "masked host $be: FAIL"; exit 1; }; done
    for be in ref ext; do   # the masked build of the benchmark program itself (the KAT in kem_data.h)
      x=(); [ $be = ext ] && x=(-DMLKEM_EXT "$HERE/mlkem_x_host.c") || x=("$HERE/mlkem.c")
      gcc -O2 -Wall -Wextra -DKEM_MASKED "${x[@]}" -I "$B" -I "$HERE" "$HERE/keccak.c" "$HERE/mlkem_kem.c" "$HERE/kem_main.c" -o "$B/kem_host_masked_$be"
      if "$B/kem_host_masked_$be"; then echo "host masked $be: PASS"; else echo "host masked $be: FAIL case $?"; exit 1; fi
    done
  fi
  exit 0
fi

KECCAK="${KECCAK:-64}"
# keccak.c is built on its own: the Zbkb variant needs _zbkb in -march (rori, andn, zip, unzip)
case "$KECCAK" in
  64)      kdefs=();                 kmarch="$MARCH"; suffix="" ;;
  bi)      kdefs=(-DKECCAK_BI);      kmarch="$MARCH"; suffix="_bi" ;;
  bi_zbkb) kdefs=(-DKECCAK_BI_ZBKB); kmarch="$MARCH_ZK"; suffix="_bi_zbkb" ;;
  *) echo "unknown KECCAK: $KECCAK (64, bi or bi_zbkb)"; exit 2 ;;
esac

MDEF=(); MTAG=""; MSPIKE=""
if [ "${MASKED:-0}" = 1 ]; then
  MDEF=(-DKEM_MASKED); MTAG="_masked"; MSPIKE="_zkr"
  [ "$LOCKSTEP" = 1 ] && MDEF+=(-DMASK_SEED_LOCKSTEP)
  [ "${BROKEN:-0}" = 1 ] && { MDEF+=(-DKEM_BROKEN_MASK); MTAG="_masked_broken"; }
fi
CFLAGS=(-O2 -falign-loops=4 -mabi=ilp32 -mcmodel=medany -ffreestanding -I "$B" -I "$HERE")
"${CROSS}gcc" "${CFLAGS[@]}" -march="$MARCH_ZK" -c "$HERE/mlkem_x.c" -o "$B/mlkem_x.o"
"${CROSS}gcc" "${CFLAGS[@]}" "${kdefs[@]}" -march="$kmarch" -c "$HERE/keccak.c" -o "$B/keccak$suffix.o"

. "$HERE/sim.sh"                      # SIM=verilator for a fast simulator (sim.sh)
sim_build "$B/simkem" $MEM_WORDS

backends=("$@")
[ ${#backends[@]} -eq 0 ] && backends=(ref ext)
for be in "${backends[@]}"; do
  suffix_k="$suffix"; suffix="$suffix$MTAG"
  case "$be" in
    ref) srcs=("$HERE/mlkem.c"); defs=() ;;
    ext) srcs=("$B/mlkem_x.o"); defs=(-DMLKEM_EXT) ;;
    *) echo "unknown back end: $be (ref or ext)"; exit 2 ;;
  esac
  elf="$B/kem_$be$suffix.elf"
  "${CROSS}gcc" "${CFLAGS[@]}" "${defs[@]}" "${MDEF[@]}" -march="$MARCH" -static -nostdlib -nostartfiles -T "$HERE/link_kem.ld" \
    "$HERE/crt.S" "$HERE/kem_main.c" "$B/keccak$suffix_k.o" "$HERE/mlkem_kem.c" "${srcs[@]}" -o "$elf"
  "${CROSS}objcopy" -O binary "$elf" "$B/kem_$be$suffix.bin"
  python3 "$ROOT/tests/isa/elf2hex.py" "$B/kem_$be$suffix.bin" "$B/kem_$be$suffix.hex"
  "${CROSS}objdump" -d "$elf" > "$B/kem_$be$suffix.dis"
  tohost=$("${CROSS}nm" "$elf" | awk '$3 == "tohost" { print $1 }')

  result=$(cd "$B" && $(sim_cmd "$B/simkem") +hex="$B/kem_$be$suffix.hex" +tohost="$tohost" +trace="$B/kem_$be$suffix.trace" \
             +marks="$B/kem_$be$suffix.marks" ${PIPE:+"+pipe=$PIPE"} +timeout=60000000 | grep '^RESULT' || echo "RESULT ERROR (simulator)")
  echo "kem_$be$suffix: $result"
  case "$result" in "RESULT PASS"*) ;; *) exit 1 ;; esac

  if [ "$LOCKSTEP" = 1 ]; then
    XBRVDSP_LIB="${XBRVDSP_LIB:-$ROOT/tools/spike_xbrvdsp/build/libxbrvdsp.so}"
    "$SPIKE" --priv=m --isa="$MARCH_ZK$MSPIKE" --extlib="$XBRVDSP_LIB" --extension=xbrvdsp -m0x80000000:$((MEM_WORDS * 4)) \
      --log-commits "$elf" 2> "$B/kem_$be$suffix.spike" || true
    ls_out=$(python3 "$ROOT/tests/isa/lockstep.py" "$B/kem_$be$suffix.trace" "$B/kem_$be$suffix.spike" | tail -n 1)
    echo "kem_$be$suffix lockstep: $ls_out"
    case "$ls_out" in MATCH*) ;; *) exit 1 ;; esac
    rm -f "$B/kem_$be$suffix.spike"            # hundreds of megabytes each; the trace stays for the artifact
  fi

  python3 "$HERE/kem_report.py" "$be" "$B/kem_$be$suffix.marks" "$KECCAK" | tee "$B/kem_$be$suffix.txt"
  suffix="$suffix_k"
done
