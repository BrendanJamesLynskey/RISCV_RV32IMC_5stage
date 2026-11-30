#!/usr/bin/env bash
# build_rom.sh — the soak ROM: board/soak/build_rom.sh  ->  build/soak/rom.{elf,hex,dis} and build/soak/image.hex
# image.hex is the SRAM's initial image for the soak bitstream (the ROM, padded to 16 KB with zeros: the program area
# is loaded over the UART). Needs riscv64-unknown-elf-gcc and python3.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
CROSS="${CROSS:-riscv64-unknown-elf-}"
B="$ROOT/build/soak"; mkdir -p "$B"
"${CROSS}gcc" -Os -march=rv32imc_zicsr_zifencei -mabi=ilp32 -mcmodel=medany -ffreestanding -fno-builtin -static -nostdlib -nostartfiles \
  -Wl,--no-warn-rwx-segments -T "$HERE/rom/link_rom.ld" "$HERE/rom/soak_crt.S" "$HERE/rom/soak_rom.c" -o "$B/rom.elf"
"${CROSS}objcopy" -O binary "$B/rom.elf" "$B/rom.bin"
"${CROSS}objdump" -d "$B/rom.elf" > "$B/rom.dis"
"${CROSS}nm" "$B/rom.elf" | sort > "$B/rom.sym"
python3 - "$B" <<'PY'
import sys
b = sys.argv[1]
rom = open(f"{b}/rom.bin", "rb").read()
assert len(rom) <= 0x3000, len(rom)
img = rom + bytes(0x4000 - len(rom))
with open(f"{b}/image.hex", "w") as f:
    for i in range(0, len(img), 4): f.write("%08X\n" % int.from_bytes(img[i:i+4], "little"))
print(f"soak ROM: {len(rom)} bytes of the 16384 (image.hex)")
PY
