#!/usr/bin/env bash
# run_secboot.sh — build the secure-boot ROM and an application image, and run them on the SoC (Icarus).
#
# Usage: fpga/secboot/run_secboot.sh [-s image_bytes] [-z 0|1] [-t byte_offset[:bit]]
#   -s  application image size in bytes, a multiple of 4 (default 1024)
#   -z  1: the ROM hashes with Zknh (default); 0: plain RV32IMC SHA-256
#   -r  a rogue ROM that jumps to the image even when refused (needs -t): the fetch gate must keep the image
#       from running (the run times out with the core waiting at the first fetch outside the ROM)
#   -t  flip one bit of the image (offset inside the image, bit 0..7, default bit 0) after it is loaded:
#       the ROM must refuse it
# Prints one line:  SECBOOT <PASS|FAIL> <BOOT|REFUSED> cycles <hash cycles from the BENCH marks> uart "<line>"
# PASS means the outcome was the expected one (the good image boots, a tampered one is refused).
# Needs: riscv64-unknown-elf-gcc, iverilog, python3. Writes fpga/secboot/build/.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
CROSS="${CROSS:-riscv64-unknown-elf-}"
SIZE=1024; ZK=1; TAMPER=""
ROGUE=0
while getopts "s:z:t:r" o; do case $o in s) SIZE=$OPTARG;; z) ZK=$OPTARG;; t) TAMPER=$OPTARG;; r) ROGUE=1;; *) exit 2;; esac; done
B="$HERE/build/s${SIZE}_z${ZK}${TAMPER:+_t${TAMPER/:/_}}$([ $ROGUE = 1 ] && echo _rogue || true)"
mkdir -p "$B"
APP_BASE=0x80004000
MARCH=rv32imc_zicsr_zifencei; MARCH_ZK=${MARCH}_zbkb_zbkc_zbkx_zknh
CF=(-O2 -falign-loops=4 -mabi=ilp32 -mcmodel=medany -ffreestanding -I "$ROOT/tests/bench")

# the SHA-256 the ROM links: sha256_zk (Zknh) or sha256 (plain), from tests/bench
if [ "$ZK" = 1 ]; then
  "${CROSS}gcc" "${CF[@]}" -march="$MARCH_ZK" -c "$ROOT/tests/bench/sha256_zk.c" -o "$B/sha.o"; ZDEF=-DUSE_ZKNH; RMARCH=$MARCH_ZK
else
  "${CROSS}gcc" "${CF[@]}" -march="$MARCH" -c "$ROOT/tests/bench/sha256.c" -o "$B/sha.o"; ZDEF=; RMARCH=$MARCH
fi
[ $ROGUE = 1 ] && ZDEF="$ZDEF -DROGUE_JUMP"
"${CROSS}gcc" "${CF[@]}" -march="$RMARCH" $ZDEF -DAPP_BASE=$APP_BASE -DAPP_LEN="$SIZE" -static -nostdlib -nostartfiles \
  -T "$HERE/link_rom.ld" "$HERE/secboot_crt.S" "$HERE/secboot_rom.c" "$B/sha.o" -o "$B/rom.elf"
tohost=$("${CROSS}nm" "$B/rom.elf" | awk '$3 == "tohost" { print $1 }')
"${CROSS}gcc" -march=rv32i_zicsr -mabi=ilp32 -DAPP_LEN="$SIZE" -DAPP_TOHOST=0x$tohost -static -nostdlib -nostartfiles \
  -T "$HERE/link_app.ld" "$HERE/secboot_app.S" -o "$B/app.elf"
"${CROSS}objcopy" -O binary "$B/rom.elf" "$B/rom.bin"
"${CROSS}objcopy" -O binary "$B/app.elf" "$B/app.bin"
[ "$(stat -c %s "$B/app.bin")" = "$SIZE" ] || { echo "app.bin is not $SIZE bytes" >&2; exit 1; }

# SRAM image: ROM at 0x80000000, zeros up to the application at +0x4000, then the application
python3 - "$B" "$SIZE" <<'PY'
import sys, hashlib
b, n = sys.argv[1], int(sys.argv[2])
rom = open(f"{b}/rom.bin", "rb").read(); app = open(f"{b}/app.bin", "rb").read()
assert len(rom) <= 0x4000
img = rom + bytes(0x4000 - len(rom)) + app
img += bytes(-len(img) % 4)
with open(f"{b}/image.hex", "w") as f:
    for i in range(0, len(img), 4): f.write("%08x\n" % int.from_bytes(img[i:i+4], "little"))
d = hashlib.sha256(app).digest()
# fuse word i = i-th big-endian word of the digest; HASH_INIT = {w7 .. w0}
w = [int.from_bytes(d[4*i:4*i+4], "big") for i in range(8)]
open(f"{b}/fuse.txt", "w").write("256'h" + "".join("%08x" % x for x in reversed(w)) + "\n")
open(f"{b}/digest.txt", "w").write(d.hex() + "\n")
PY

. "$ROOT/tests/bench/sim.sh"
FUSE=$(cat "$B/fuse.txt")
[ -n "${BAD_FUSE:-}" ] && FUSE="256'h$BAD_FUSE"            # test hook: a reference that does not match
sim_build "$B/sim" 16384 -DTB_FUSE_HASH="$FUSE" -I "$ROOT/rtos/tb" "$ROOT/rtos/tb/uart_mon.v"
TARGS=()
[ -n "$TAMPER" ] && { off=${TAMPER%%:*}; bit=0; [[ "$TAMPER" == *:* ]] && bit=${TAMPER##*:}; TARGS=(+tamper=$((0x4000 + off)) +tamperbit=$bit); }
out=$(cd "$B" && $(sim_cmd "$B/sim") +hex="$B/image.hex" +tohost="$tohost" +marks="$B/marks.txt" +uartlog="$B/uart.txt" \
        +timeout=$([ $ROGUE = 1 ] && echo $((SIZE * 100 + 120000)) || echo $((SIZE * 400 + 400000))) "${TARGS[@]}" | grep '^RESULT' || echo "RESULT ERROR")
cyc=$(awk '$1==0{a=$2} $1==1{b=$2} END{print b-a}' "$B/marks.txt")
msg=$(tr -d '\r' < "$B/uart.txt" | head -n 1)
case "$out" in
  "RESULT PASS"*)                 outcome=BOOT ;;
  "RESULT FAIL"*"case 1516"*|"RESULT FAIL"*" 1516"*) outcome=REFUSED ;;
  "RESULT TIMEOUT"*)              outcome=HUNG ;;
  *)                              outcome="ERROR($out)" ;;
esac
want=BOOT; { [ -n "$TAMPER" ] || [ -n "${BAD_FUSE:-}" ]; } && want=REFUSED
[ $ROGUE = 1 ] && want=HUNG
[ "$outcome" = "$want" ] && v=PASS || v=FAIL
echo "SECBOOT $v $outcome cycles $cyc size $SIZE zknh $ZK uart \"$msg\""
[ "$v" = PASS ]
