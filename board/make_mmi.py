#!/usr/bin/env python3
"""make_mmi.py — write the memory map file (.mmi) that updatemem needs to swap a program into the bitstream.

    make_mmi.py <sram_cells.txt> <out.mmi> [words]

Vivado cannot write the .mmi itself here (write_mem_info needs a processor in the design; ours is RTL). The
SRAM (rtl/bus/axi_sram.v) is inferred as 32 block RAMs, each a 32K x 1 cascaded RAMB36 ("RAMB32" in the file),
one per bit of the 32-bit word: the cell mem_reg_<a>_0_<b> holds bit 8a+b (the byte a that a write strobe
selects, bit b of it). scripts/vivado_board.tcl lists the cells and their placements in sram_cells.txt.
"""
import re, sys
cells, out = sys.argv[1], sys.argv[2]
words = int(sys.argv[3]) if len(sys.argv) > 3 else 32768
lanes = {}
for line in open(cells):
    name, loc = line.split()
    m = re.search(r"mem_reg_(\d+)_0_(\d+)$", name)
    a, b = int(m.group(1)), int(m.group(2))
    lanes[8 * a + b] = re.sub(r"^RAMB36_", "", loc)
assert sorted(lanes) == list(range(32)), "expected 32 one-bit lanes"
x = ['<?xml version="1.0" encoding="UTF-8"?>', '<MemInfo Version="1" Minor="0">',
     f'  <Processor Endianness="Little" InstPath="sram">',
     f'    <AddressSpace Name="sram" Begin="0" End="{words * 4 - 1}">', '      <BusBlock>']
for bit in range(32):
    x += [f'        <BitLane MemType="RAMB32" Placement="{lanes[bit]}">',
          f'          <DataWidth MSB="{bit}" LSB="{bit}"/>',
          f'          <AddressRange Begin="0" End="{words - 1}"/>',
          '          <Parity ON="false" NumBits="0"/>', '        </BitLane>']
x += ['      </BusBlock>', '    </AddressSpace>', '  </Processor>', '  <Config>',
      '    <Option Name="Part" Val="xc7a100tcsg324-1"/>', '  </Config>', '</MemInfo>']
open(out, "w").write("\n".join(x) + "\n")
