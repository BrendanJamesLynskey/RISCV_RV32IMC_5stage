#!/usr/bin/env python3
"""Write the riscv-formal instruction specs for the A extension (LR.W and the nine AMO*.W) into this directory.

riscv-formal (the revision in third_party/) has no specification of the A extension, so these are written here,
in the shape of its own insns/insn_*.v (the module and port names the insn check expects) and from the
RISC-V unprivileged specification, not from the RTL: an AMO reads the word at rs1 (rd gets it), writes
f(old, rs2) to the same word, and traps if rs1 is not word-aligned; LR reads the word, writes nothing.
SC.W is not specified here: whether it succeeds depends on the reservation, which the interface does not
carry (it is covered by the directed tests, lockstep and the random streams instead).
Usage: gen_a_insns.py   (rewrites insn_*.v and isa_rv32imac.txt additions in this directory)
"""
import os

HEAD = """// Hand-written for BRV32P (riscv-formal has no A-extension specs): see tests/formal/insns_a/gen_a_insns.py

module rvfi_insn_%(name)s (
  input                                 rvfi_valid,
  input  [`RISCV_FORMAL_ILEN   - 1 : 0] rvfi_insn,
  input  [`RISCV_FORMAL_XLEN   - 1 : 0] rvfi_pc_rdata,
  input  [`RISCV_FORMAL_XLEN   - 1 : 0] rvfi_rs1_rdata,
  input  [`RISCV_FORMAL_XLEN   - 1 : 0] rvfi_rs2_rdata,
  input  [`RISCV_FORMAL_XLEN   - 1 : 0] rvfi_mem_rdata,
`ifdef RISCV_FORMAL_CSR_MISA
  input  [`RISCV_FORMAL_XLEN   - 1 : 0] rvfi_csr_misa_rdata,
  output [`RISCV_FORMAL_XLEN   - 1 : 0] spec_csr_misa_rmask,
`endif

  output                                spec_valid,
  output                                spec_trap,
  output [                       4 : 0] spec_rs1_addr,
  output [                       4 : 0] spec_rs2_addr,
  output [                       4 : 0] spec_rd_addr,
  output [`RISCV_FORMAL_XLEN   - 1 : 0] spec_rd_wdata,
  output [`RISCV_FORMAL_XLEN   - 1 : 0] spec_pc_wdata,
  output [`RISCV_FORMAL_XLEN   - 1 : 0] spec_mem_addr,
  output [`RISCV_FORMAL_XLEN/8 - 1 : 0] spec_mem_rmask,
  output [`RISCV_FORMAL_XLEN/8 - 1 : 0] spec_mem_wmask,
  output [`RISCV_FORMAL_XLEN   - 1 : 0] spec_mem_wdata
);

  // AMO format: funct5 aq rl rs2 rs1 funct3 rd opcode
  wire [`RISCV_FORMAL_ILEN-1:0] insn_padding = rvfi_insn >> 16 >> 16;
  wire [4:0] insn_funct5 = rvfi_insn[31:27];
  wire [4:0] insn_rs2    = rvfi_insn[24:20];
  wire [4:0] insn_rs1    = rvfi_insn[19:15];
  wire [2:0] insn_funct3 = rvfi_insn[14:12];
  wire [4:0] insn_rd     = rvfi_insn[11: 7];
  wire [6:0] insn_opcode = rvfi_insn[ 6: 0];

`ifdef RISCV_FORMAL_CSR_MISA
  wire misa_ok = (rvfi_csr_misa_rdata & `RISCV_FORMAL_XLEN'h 1) == `RISCV_FORMAL_XLEN'h 1;   // the A bit
  assign spec_csr_misa_rmask = `RISCV_FORMAL_XLEN'h 1;
`else
  wire misa_ok = 1;
`endif

  wire [`RISCV_FORMAL_XLEN-1:0] addr = rvfi_rs1_rdata;
  wire [31:0] old = rvfi_mem_rdata;
  wire [31:0] rs2 = rvfi_rs2_rdata;
  wire [31:0] new_value = %(new)s;

  assign spec_valid = rvfi_valid && !insn_padding && insn_funct3 == 3'b 010 && insn_opcode == 7'b 0101111 &&
                      insn_funct5 == 5'b %(f5)s%(rs2_zero)s;
  assign spec_rs1_addr = insn_rs1;
  assign spec_rs2_addr = %(rs2_addr)s;
  assign spec_rd_addr = insn_rd;
  assign spec_rd_wdata = spec_rd_addr ? old : 0;
  assign spec_mem_addr = addr & ~(`RISCV_FORMAL_XLEN/8-1);
  assign spec_mem_rmask = 4'b 1111;
  assign spec_mem_wmask = %(wmask)s;
  assign spec_mem_wdata = new_value;
  assign spec_pc_wdata = rvfi_pc_rdata + 4;
  assign spec_trap = ((addr & (4-1)) != 0) || !misa_ok;
endmodule
"""

SPECS = [   # name, funct5, expression for the value written (old = the word read, rs2 = the register)
    ("lr_w",      "00010", None),
    ("amoswap_w", "00001", "rs2"),
    ("amoadd_w",  "00000", "old + rs2"),
    ("amoxor_w",  "00100", "old ^ rs2"),
    ("amoand_w",  "01100", "old & rs2"),
    ("amoor_w",   "01000", "old | rs2"),
    ("amomin_w",  "10000", "($signed(old) < $signed(rs2)) ? old : rs2"),
    ("amomax_w",  "10100", "($signed(old) < $signed(rs2)) ? rs2 : old"),
    ("amominu_w", "11000", "(old < rs2) ? old : rs2"),
    ("amomaxu_w", "11100", "(old < rs2) ? rs2 : old"),
]

here = os.path.dirname(os.path.abspath(__file__))
for name, f5, new in SPECS:
    lr = new is None
    text = HEAD % dict(name=name, f5=f5, new=new or "32'b 0",
                       rs2_zero=" && insn_rs2 == 5'b 0" if lr else "",
                       rs2_addr="5'b 0" if lr else "insn_rs2",
                       wmask="4'b 0000" if lr else "4'b 1111")
    open(os.path.join(here, f"insn_{name}.v"), "w").write(text)
print("wrote", ", ".join(f"insn_{n}.v" for n, _, _ in SPECS))
print("isa_rv32imac.txt additions:", " ".join(n for n, _, _ in SPECS))
