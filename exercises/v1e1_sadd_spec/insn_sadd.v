// Exercise 1 (doc/verification/01-formal.md): write the riscv-formal spec of sadd.
//   sadd rd, rs1, rs2 = sat32(rs1 + rs2), the signed sum clamped to [-2^31, 2^31-1].
//   Xbrvdsp, custom-0 opcode 0001011, funct3 100, funct7 0000000. R-type; it writes rd (not x0) and nothing else.
// Fill in the five TODO lines. Run: python -m pytest exercises/v1e1_sadd_spec -q (about a minute).
// When it fails, the counterexample is in the log path the test prints: read it as in section 4 of the walkthrough.
module rvfi_insn_sadd (
  input                                 rvfi_valid,
  input  [`RISCV_FORMAL_ILEN   - 1 : 0] rvfi_insn,
  input  [`RISCV_FORMAL_XLEN   - 1 : 0] rvfi_pc_rdata,
  input  [`RISCV_FORMAL_XLEN   - 1 : 0] rvfi_rs1_rdata,
  input  [`RISCV_FORMAL_XLEN   - 1 : 0] rvfi_rs2_rdata,
  input  [`RISCV_FORMAL_XLEN   - 1 : 0] rvfi_mem_rdata,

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
  wire [`RISCV_FORMAL_ILEN-1:0] insn_padding = rvfi_insn >> 16 >> 16;
  wire [6:0] insn_funct7 = rvfi_insn[31:25];
  wire [4:0] insn_rs2    = rvfi_insn[24:20];
  wire [4:0] insn_rs1    = rvfi_insn[19:15];
  wire [2:0] insn_funct3 = rvfi_insn[14:12];
  wire [4:0] insn_rd     = rvfi_insn[11: 7];
  wire [6:0] insn_opcode = rvfi_insn[ 6: 0];

  // TODO 1: the saturated sum (use a 33-bit sum; overflow when its top two bits differ)
  wire [31:0] result = 32'h0;

  // TODO 2: which retired instructions this spec describes
  assign spec_valid    = rvfi_valid;   // as written this claims every instruction is a sadd: it must match sadd only
  assign spec_rs1_addr = insn_rs1;
  assign spec_rs2_addr = insn_rs2;
  assign spec_rd_addr  = insn_rd;
  // TODO 3: rd is written with the result unless rd is x0
  assign spec_rd_wdata = 0;
  // TODO 4: where the pc goes next
  assign spec_pc_wdata = rvfi_pc_rdata;
  // TODO 5: does sadd ever trap? (state the answer as a constant)
  assign spec_trap     = 1'b1;
  assign spec_mem_addr = 0;
  assign spec_mem_rmask = 0;
  assign spec_mem_wmask = 0;
  assign spec_mem_wdata = 0;
endmodule
