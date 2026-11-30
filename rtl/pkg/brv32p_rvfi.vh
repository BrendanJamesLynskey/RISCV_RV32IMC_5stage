// ============================================================================
// brv32p_rvfi.vh — RVFI (RISC-V Formal Interface) for brv32p_core
// ============================================================================
// Included at the end of brv32p_core under `ifdef RISCV_FORMAL; synthesis
// never sees it. One retire record per instruction, in program order:
//   - a trapping instruction (ECALL, EBREAK, illegal, misaligned access)
//     retires with rvfi_trap = 1, no register or memory effect and
//     pc_wdata = mtvec (the core itself does not count it as retired);
//   - rvfi_intr marks the first instruction after an interrupt is taken;
//   - nothing flushed by a mispredict, a trap or an interrupt retires;
//   - a 16-bit instruction reports its 16-bit encoding and pc_wdata = pc + 2;
//   - memory fields describe the access at retirement (not at the bus). The
//     core's dmem_rdata is already aligned and extended by the D-cache, so
//     mem_rdata carries its low bytes in the access's byte lanes.
// ============================================================================

assign rvfi_halt = 1'b0;
assign rvfi_mode = 2'd3;   // machine mode only
assign rvfi_ixl  = 2'd1;   // XLEN 32

// Side data that travels with each instruction: the 32-bit form (the
// compressed decoder's output), and the next pc as EX works it out
reg  [31:0] ins_ex, ins_mem, npc_mem;
reg  [4:0]  rs1a_mem, rs2a_mem;
reg         intr_pend;
reg  [31:0] rv1_mem, rv2_mem;      // the operands the instruction used, as it leaves EX
reg  [31:0] cap1, cap2;            // a division's operands, as the divider captured them at its start
reg         busy_q;
wire        div_ex = ctrl_ex[`CTRL_MULDIV_EN] && md_op_ex[2];
always @(posedge clk or negedge rst_n) begin
  if (!rst_n) begin busy_q <= 1'b0; cap1 <= 32'b0; cap2 <= 32'b0; end
  else begin
    busy_q <= muldiv_busy;
    // While a division waits in EX the forwarding sources move on (the producer
    // retires and ID/EX is not re-read), so rs1_fwd at the end is not what the
    // divider used. It captures its operands in its first cycle; so do we.
    if (muldiv_busy && !busy_q) begin cap1 <= rs1_fwd; cap2 <= rs2_fwd; end
  end
end

wire        mret_ex_raw = ctrl_ex[`CTRL_MRET];
wire [31:0] npc_ex = mret_ex_raw ? mepc_out : branch_target_ex;

always @(posedge clk or negedge rst_n) begin
  if (!rst_n || (flush_ex && !mem_stall))
    ins_ex <= 32'b0;
  else if (!stall_ex && !mem_stall)
    ins_ex <= instr_id;
end

always @(posedge clk or negedge rst_n) begin
  if (!rst_n || flush_mem) begin
    ins_mem  <= 32'b0;
    npc_mem  <= 32'b0;
    rs1a_mem <= 5'b0;
    rs2a_mem <= 5'b0;
    rv1_mem  <= 32'b0;
    rv2_mem  <= 32'b0;
  end else if (!mem_stall) begin
    rv1_mem  <= div_ex ? cap1 : rs1_fwd;
    rv2_mem  <= div_ex ? cap2 : rs2_fwd;
    ins_mem  <= ins_ex;
    npc_mem  <= npc_ex;
    rs1a_mem <= rs1_addr_ex;
    rs2a_mem <= rs2_addr_ex;
  end
end

// Which source registers the instruction reads (from its 32-bit form)
reg use_rs1, use_rs2;
always @(*) begin
  use_rs1 = 1'b0;
  use_rs2 = 1'b0;
  case (ins_mem[6:0])
    7'b1100111, 7'b0000011, 7'b0010011: use_rs1 = 1'b1;               // JALR, loads, OP-IMM
    7'b1100011, 7'b0100011, 7'b0110011: begin use_rs1 = 1'b1; use_rs2 = 1'b1; end   // branches, stores, OP
    7'b1110011: use_rs1 = (ins_mem[14:12] == 3'b001 || ins_mem[14:12] == 3'b010 || ins_mem[14:12] == 3'b011);
    OP_CUSTOM0, OP_CUSTOM1: begin use_rs1 = 1'b1; use_rs2 = 1'b1; end
    OP_AMO: begin use_rs1 = 1'b1; use_rs2 = 1'b1; end                  // LR (rs2 = x0), SC, AMO
    default: ;
  endcase
end

// MEM -> record. The record is built as the instruction leaves MEM, the same
// cycle valid_wb is set, and held for one cycle like the WB registers.
reg         rv_trap;
reg  [31:0] rv_insn, rv_pc, rv_npc, rv_rs1d, rv_rs2d;
reg  [4:0]  rv_rs1a, rv_rs2a;
reg         rv_intr;

always @(posedge clk or negedge rst_n) begin
  if (!rst_n) begin
    intr_pend <= 1'b0;
    rvfi_valid <= 1'b0;
    rvfi_order <= 64'b0;
    rv_trap <= 1'b0; rv_insn <= 32'b0; rv_pc <= 32'b0; rv_npc <= 32'b0;
    rv_rs1d <= 32'b0; rv_rs2d <= 32'b0; rv_rs1a <= 5'b0; rv_rs2a <= 5'b0;
    rv_intr <= 1'b0;
  end else begin
    // an interrupt taken now marks the next record, not the one leaving MEM
    if (trap_enter && !exc_mem)
      intr_pend <= 1'b1;
    else if (!mem_stall && valid_mem)
      intr_pend <= 1'b0;

    if (rvfi_valid)
      rvfi_order <= rvfi_order + 64'd1;

    if (!mem_stall) begin
      rvfi_valid <= valid_mem;
      rv_trap    <= exc_mem;
      // the 16-bit encoding for a compressed instruction, as fetched
      rv_insn    <= raw_mem;
      rv_pc      <= pc_mem;
      rv_npc     <= exc_mem ? mtvec_out : npc_mem;
      rv_rs1a    <= use_rs1 ? rs1a_mem : 5'b0;
      rv_rs2a    <= use_rs2 ? rs2a_mem : 5'b0;
      rv_rs1d    <= (use_rs1 && rs1a_mem != 5'b0) ? rv1_mem : 32'b0;
      rv_rs2d    <= (use_rs2 && rs2a_mem != 5'b0) ? rv2_mem : 32'b0;
      rv_intr    <= intr_pend;
    end else begin
      rvfi_valid <= 1'b0;
    end
  end
end

// Output stage (combinational from the WB registers)
wire [1:0]  rv_w     = ctrl_wb[`CTRL_MEM_WIDTH];
wire [1:0]  rv_lane  = mem_addr_wb[1:0];
wire [3:0]  rv_bmask = (rv_w == 2'd0) ? 4'b0001 : (rv_w == 2'd1) ? 4'b0011 : 4'b1111;
// A extension: SC.W reads no memory; an AMO reads and writes the word; LR.W reads it; amo_st_wb marks the
// A instructions that wrote (an SC that failed wrote nothing). rd_wdata is the old word (AMO, LR) or the SC status.
wire        rv_sc    = ctrl_wb[`CTRL_MEM_RD] && raw_wb[6:0] == OP_AMO && raw_wb[31:27] == 5'b00011;
wire        rv_ld    = ctrl_wb[`CTRL_MEM_RD] && !rv_sc && !rv_trap;
wire        rv_st    = (ctrl_wb[`CTRL_MEM_WR] || amo_st_wb) && !rv_trap;
wire [31:0] rv_dmask = {{8{rv_bmask[3]}}, {8{rv_bmask[2]}}, {8{rv_bmask[1]}}, {8{rv_bmask[0]}}};
wire        rv_rd_we = ctrl_wb[`CTRL_REG_WR] && !rv_trap && rd_addr_wb != 5'b0;

always @(*) begin
  rvfi_insn      = rv_insn;
  rvfi_trap      = rv_trap;
  rvfi_intr      = rv_intr;
  rvfi_rs1_addr  = rv_rs1a;
  rvfi_rs2_addr  = rv_rs2a;
  rvfi_rs1_rdata = rv_rs1d;
  rvfi_rs2_rdata = rv_rs2d;
  rvfi_rd_addr   = rv_rd_we ? rd_addr_wb : 5'b0;
  rvfi_rd_wdata  = rv_rd_we ? wb_rd_data : 32'b0;
  rvfi_pc_rdata  = rv_pc;
  rvfi_pc_wdata  = rv_npc;
  rvfi_mem_addr  = (rv_ld || rv_st) ? {mem_addr_wb[31:2], 2'b00} : 32'b0;
  rvfi_mem_rmask = rv_ld ? (rv_bmask << rv_lane) : 4'b0;
  rvfi_mem_wmask = rv_st ? (rv_bmask << rv_lane) : 4'b0;
  rvfi_mem_rdata = rv_ld ? ((mem_result_wb & rv_dmask) << (8 * rv_lane)) : 32'b0;
  rvfi_mem_wdata = rv_st ? ((mem_wdata_wb & rv_dmask) << (8 * rv_lane)) : 32'b0;
end
