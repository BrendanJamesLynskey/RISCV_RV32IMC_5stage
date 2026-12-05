#!/usr/bin/env python3
"""sram_init.py — the SRAM block RAMs' INIT strings for a program: board/sram_init.py <program.hex> <out.tcl> [words]

The board build infers the 128 KB SRAM (rtl/bus/axi_sram.v) as 32 RAMB36s, each 32K x 1: the cell
u_soc/u_sram/mem_reg_<a>_0_<b> holds bit 8a+b of every word (checked on the routed design: its DIADI[0] is
write-data bit 8a+b). In 1-bit mode INIT_<k> (k = 00..7F) holds addresses 256k to 256k+255, address 256k in its
least significant bit. Unused words are the SRAM's NOP fill (0x00000013), as in synthesis and simulation.
The output is Tcl that sets every INIT on the open design (board/swap_program.tcl sources it).
"""
import sys
hexf, out = sys.argv[1], sys.argv[2]
words = int(sys.argv[3]) if len(sys.argv) > 3 else 32768
w = [int(l.strip(), 16) for l in open(hexf) if l.strip()]
assert len(w) <= words, f"program is {len(w)} words, the SRAM {words}"
w += [0x00000013] * (words - len(w))
lines = []
for bit in range(32):
    a, b = divmod(bit, 8)
    cell = f"u_soc/u_sram/mem_reg_{a}_0_{b}"
    for k in range(words // 256):
        v = 0
        for j in range(256):
            v |= ((w[256 * k + j] >> bit) & 1) << j
        lines.append(f"set_property INIT_{k:02X} 256'h{v:064X} [get_cells {cell}]")
open(out, "w").write("\n".join(lines) + "\n")
