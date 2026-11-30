#!/usr/bin/env bash
# build_board.sh — the secure-boot images for the Nexys A7 board (stage D6): fpga/secboot/build_board.sh [good|tampered]
# Builds the ROM (Zknh SHA-256) and the board application (secboot_app_board.S), writes the SRAM image
# (ROM at 0x8000_0000, the application at 0x8000_4000) and the fuse value (the application's SHA-256).
# "tampered" flips one bit of one application byte in the image; the fuse value is still the GOOD digest, so the
# two bitstreams differ only in that byte. Output: fpga/secboot/build/board_<variant>/{image.hex,fuse.txt,digest.txt,build.env}
# Next: scripts/vivado_board.tcl <image.hex> <out_dir> SECBOOT_GATE=1 "FUSE_HASH=$(cat fuse.txt)" RESET_PC=32'h80000000
# (fpga/secboot/vivado_secboot.sh does all of it.)  Needs riscv64-unknown-elf-gcc, python3.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
CROSS="${CROSS:-riscv64-unknown-elf-}"
VARIANT="${1:-good}"; SIZE=1024
TAMPER_OFF=500; TAMPER_BIT=3                               # the same byte and bit as the CI tamper run
B="$HERE/build/board_$VARIANT"; mkdir -p "$B"
MARCH=rv32imc_zicsr_zifencei; MARCH_ZK=${MARCH}_zbkb_zbkc_zbkx_zknh
CF=(-O2 -falign-loops=4 -mabi=ilp32 -mcmodel=medany -ffreestanding -I "$ROOT/tests/bench")
"${CROSS}gcc" "${CF[@]}" -march="$MARCH_ZK" -c "$ROOT/tests/bench/sha256_zk.c" -o "$B/sha.o"
"${CROSS}gcc" "${CF[@]}" -march="$MARCH_ZK" -DUSE_ZKNH -DAPP_BASE=0x80004000 -DAPP_LEN="$SIZE" -static -nostdlib -nostartfiles \
  -T "$HERE/link_rom.ld" "$HERE/secboot_crt.S" "$HERE/secboot_rom.c" "$B/sha.o" -o "$B/rom.elf"
tohost=$("${CROSS}nm" "$B/rom.elf" | awk '$3 == "tohost" { print $1 }')
"${CROSS}gcc" -march=rv32i_zicsr -mabi=ilp32 -DAPP_LEN="$SIZE" -static -nostdlib -nostartfiles \
  -T "$HERE/link_app.ld" "$HERE/secboot_app_board.S" -o "$B/app.elf"
"${CROSS}objcopy" -O binary "$B/rom.elf" "$B/rom.bin"
"${CROSS}objcopy" -O binary "$B/app.elf" "$B/app.bin"
[ "$(stat -c %s "$B/app.bin")" = "$SIZE" ] || { echo "app.bin is not $SIZE bytes" >&2; exit 1; }
python3 - "$B" "$VARIANT" "$TAMPER_OFF" "$TAMPER_BIT" <<'PY'
import sys, hashlib
b, variant, off, bit = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
rom = open(f"{b}/rom.bin", "rb").read(); app = bytearray(open(f"{b}/app.bin", "rb").read())
assert len(rom) <= 0x4000
d = hashlib.sha256(app).digest()                    # the fuse is always the genuine application's digest
if variant == "tampered": app[off] ^= 1 << bit
img = rom + bytes(0x4000 - len(rom)) + bytes(app)
img += bytes(-len(img) % 4)
with open(f"{b}/image.hex", "w") as f:
    for i in range(0, len(img), 4): f.write("%08x\n" % int.from_bytes(img[i:i+4], "little"))
w = [int.from_bytes(d[4*i:4*i+4], "big") for i in range(8)]
open(f"{b}/fuse.txt", "w").write("256'h" + "".join("%08x" % x for x in reversed(w)) + "\n")
open(f"{b}/digest.txt", "w").write(d.hex() + "\n")
print(f"{variant}: ROM {len(rom)} bytes, app {len(app)} bytes, sha256 {d.hex()}")
PY
