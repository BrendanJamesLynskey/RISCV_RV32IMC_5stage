#!/usr/bin/env bash
# run_vectors_core.sh — masked Decaps ON THE CORE (Verilator) over test vectors: the model's valid, tampered and random
# ciphertexts for several keys (tests/bench/gen_masked_vectors.py; ACVP_DIR=<folder> adds NIST's ACVP ML-KEM-512 decapsulation
# cases if a few fit), each run twice (the core's entropy source gives different masks each time). The key must equal the
# unmasked reference's. The host test (masked_host_test.c) runs all vectors, but on the plain C: the assembly routines of the
# separated build only run here. Prints RESULT PASS if every key is right.
# Usage: [NV=<vectors, default 9>] [SEP=<n>] [SIMDIR=<built model>] tests/leakage/run_vectors_core.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
BENCH="$ROOT/tests/bench"; B="$HERE/build"; mkdir -p "$B/vc"
CROSS="${CROSS:-riscv64-unknown-elf-}"
MARCH="${MARCH:-rv32imc_zicsr}"
NV="${NV:-9}"
python3 "$BENCH/gen_data.py" > "$BENCH/build/bench_data.h"
python3 "$BENCH/gen_kem.py" > "$BENCH/build/kem_data.h"
( cd "$BENCH" && python3 gen_masked_vectors.py ${ACVP_DIR:+"$ACVP_DIR"} ) > "$B/vc/vectors.bin"
python3 - "$B/vc/vectors.bin" "$B/vc/leak_vec.h" "$NV" <<'PY'
import sys
d = open(sys.argv[1], 'rb').read(); n = int(sys.argv[3]); rec = 1632 + 768 + 32
total = len(d) // rec
# spread over the file: every (total/n)-th vector, so valid, tampered and random cases for several keys are all in
idx = [i * total // n for i in range(n)]
with open(sys.argv[2], 'w') as f:
    f.write('#define LEAK_NV %d\nstatic const unsigned char leak_vec[%d][%d] = {\n' % (n, n, rec))
    for i in idx:
        f.write('{' + ','.join(str(b) for b in d[i * rec:(i + 1) * rec]) + '},\n')
    f.write('};\n')
PY
printf '#define LEAK_N 1\n#define LEAK_TARGET 3\nstatic const unsigned leak_tab[1][2] = {{0, 0}};\n' > "$B/vc/leak_data.h"
defs=(-DLEAK_WINDOWS -DKEM_MASKED -DLEAK_VEC_CHECK -DLEAK_TARGET=3)
[ -n "${SEP:-}" ] && defs+=(-DMASK_SEP="$SEP")
CFLAGS=(-O2 -falign-loops=4 -mabi=ilp32 -mcmodel=medany -ffreestanding -I "$B/vc" -I "$BENCH/build" -I "$BENCH" -I "$HERE")
"${CROSS}gcc" "${CFLAGS[@]}" -march="$MARCH" -c "$BENCH/keccak.c" -o "$B/vc/keccak.o"
elf="$B/vc/vectors_core.elf"
"${CROSS}gcc" "${CFLAGS[@]}" "${defs[@]}" -march="$MARCH" -static -nostdlib -nostartfiles -T "$BENCH/link_kem.ld" \
  "$BENCH/crt.S" "$HERE/leak_main.c" "$B/vc/keccak.o" "$BENCH/mlkem_kem.c" "$BENCH/mlkem.c" -o "$elf"
"${CROSS}objcopy" -O binary "$elf" "$B/vc/vectors_core.bin"
python3 "$ROOT/tests/isa/elf2hex.py" "$B/vc/vectors_core.bin" "$B/vc/vectors_core.hex"
tohost=$("${CROSS}nm" "$elf" | awk '$3 == "tohost" { print $1 }')
SIMDIR="${SIMDIR:-$B/sim}"
cd "$ROOT"
"$SIMDIR/obj/vtb" +hex="$B/vc/vectors_core.hex" +tohost="$tohost" +timeout=400000000 | grep '^RESULT'
