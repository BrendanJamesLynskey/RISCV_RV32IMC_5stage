// ============================================================================
// brv32p_core.v — 5-Stage Pipelined RV32IMC CPU Core
// ============================================================================

`include "brv32p_bp.vh"

module brv32p_core #(
  parameter [31:0] RESET_PC = 32'h0000_0000,
  parameter        BP_KIND     = `BP_KIND_DEFAULT,   // branch predictor: see brv32p_bp.vh
  parameter        BP_BHT_ENTRIES = `BP_BHT_DEFAULT,
  parameter        BP_GH_BITS  = `BP_GH_DEFAULT,
  parameter        BP_RAS_DEPTH = `BP_RAS_DEFAULT,    // return-address stack entries, 0 = none
  parameter        BP_JALR_BTB = `BP_JALR_BTB_DEFAULT  // predict other JALR from the BTB
) (
  input  wire        clk,
  input  wire        rst_n,

  // Instruction memory interface
  output wire [31:0] imem_addr,
  output wire        imem_rd,
  input  wire [31:0] imem_rdata,
  input  wire        imem_ready,

  // Data memory interface
  output wire [31:0] dmem_addr,
  output wire        dmem_rd,
  output wire        dmem_wr,
  output wire [1:0]  dmem_width,
  output wire        dmem_sign_ext,
  output wire [31:0] dmem_wdata,
  input  wire [31:0] dmem_rdata,
  input  wire        dmem_ready,
  output wire        dmem_hold,      // MEM is held by something other than the D-cache

  // Interrupts
  input  wire        ext_irq,
  input  wire        timer_irq,

  // FENCE.I: invalidate the instruction cache
  output wire        icache_invalidate,
  output wire [479:0] perf_cnt,        // minstret and mhpmcounter3..16 (low 32 bits each), for the board's dashboard

  // Retire trace: one pulse per retired instruction, in program order.
  // Not used by the SoC; testbenches compare it against a reference model.
  output wire        retire_valid,
  output wire [31:0] retire_pc,
  output wire [31:0] retire_insn,      // raw encoding; [31:16] = 0 for RVC
  output wire        retire_rd_we,
  output wire [4:0]  retire_rd_addr,
  output wire [31:0] retire_rd_wdata,
  output wire        retire_mem_we,
  output wire [31:0] retire_mem_addr,
  output wire [31:0] retire_mem_wdata,
  output wire [1:0]  retire_mem_width
`ifdef RISCV_FORMAL
  ,
  // RVFI (RISC-V Formal Interface), one channel: formal builds only
  output reg         rvfi_valid,
  output reg  [63:0] rvfi_order,
  output reg  [31:0] rvfi_insn,
  output reg         rvfi_trap,
  output wire        rvfi_halt,
  output reg         rvfi_intr,
  output wire [1:0]  rvfi_mode,
  output wire [1:0]  rvfi_ixl,
  output reg  [4:0]  rvfi_rs1_addr,
  output reg  [4:0]  rvfi_rs2_addr,
  output reg  [31:0] rvfi_rs1_rdata,
  output reg  [31:0] rvfi_rs2_rdata,
  output reg  [4:0]  rvfi_rd_addr,
  output reg  [31:0] rvfi_rd_wdata,
  output reg  [31:0] rvfi_pc_rdata,
  output reg  [31:0] rvfi_pc_wdata,
  output reg  [31:0] rvfi_mem_addr,
  output reg  [3:0]  rvfi_mem_rmask,
  output reg  [3:0]  rvfi_mem_wmask,
  output reg  [31:0] rvfi_mem_rdata,
  output reg  [31:0] rvfi_mem_wdata
`endif
);

  `include "brv32p_defs.vh"

  // ════════════════════════════════════════════════════════════════════
  // Pipeline control signals
  // ════════════════════════════════════════════════════════════════════
  wire stall_if, stall_id, stall_ex, stall_if_raw;
  wire flush_id, flush_ex, flush_mem;
  wire [1:0] fwd_rs1, fwd_rs2;
  wire mem_stall;
  wire dmem_stall;
  wire imem_stall;

  assign dmem_stall = (dmem_rd | dmem_wr) & ~dmem_ready;
  assign imem_stall = imem_rd & ~imem_ready;
  wire mq_stall;      // mqmul2's first cycle in MEM (mq_unit.v)
  wire amo_stall;     // an AMO's read phase in MEM (A extension, below)
  assign mem_stall  = dmem_stall | imem_stall | mq_stall | amo_stall;
  // The D-cache needs this for uncached (peripheral) accesses: a finished
  // access must not be repeated while the instruction is still held in MEM
  assign dmem_hold  = imem_stall | mq_stall;

  // ════════════════════════════════════════════════════════════════════
  // IF — Instruction Fetch
  // ════════════════════════════════════════════════════════════════════
  reg  [31:0] pc_if;
  reg  [31:0] pc_next;
  wire [31:0] instr_raw_if;
  wire        bp_pred_taken;
  wire [31:0] bp_pred_target;
  wire        bp_pred_valid;
  wire        bp_pred_ret;       // the prediction is a return, its target from the return-address stack
  wire        is_compressed_if;

  // Instruction alignment (RV32C). Memory returns aligned 32-bit words, but
  // instructions are 16 or 32 bits on any 16-bit boundary:
  //   pc[1] = 0: the instruction starts in the low half of the word;
  //   pc[1] = 1: it starts in the high half. If that half is a compressed
  //              instruction, use it; otherwise the instruction straddles
  //              two words. Keep the half in half_buf, fetch the next word
  //              (sending a bubble to ID meanwhile), then join the halves.
  // The bubble is avoided when fetch already holds that half: the next
  // instruction in sequence starts in the upper half of the word just read
  // (after a compressed instruction in its lower half, or after a straddling
  // instruction that ended in it). Then the half is kept now (early_straddle)
  // and fetch goes straight on to the following word.
  reg         straddle;          // half_buf holds the low half of the instruction at pc_if
  reg  [15:0] half_buf;
  wire        fetch_valid;       // instr_raw_if is a complete instruction this cycle
  wire [15:0] half_at_pc = pc_if[1] ? imem_rdata[31:16] : imem_rdata[15:0];
  wire        straddle_start = !straddle && pc_if[1] && (half_at_pc[1:0] == 2'b11);
  // A redirect (mispredict, trap, MRET, FENCE.I) loads pc_if, but the cache
  // was read with the old address: the word for the target is requested this
  // cycle and arrives next (IF1 then IF2). fetch_wait marks the cycle in
  // which pc_if is the target and the I-cache output is not yet its word.
  // That is the pending redirect: kept in pc_if, with fetch_wait set.
  reg         fetch_wait;
  wire        seq_upper_half;    // the next instruction in sequence starts in the upper half of this word
  wire        early_straddle = seq_upper_half && (imem_rdata[17:16] == 2'b11);
  wire        if_advance = !stall_if && !mem_stall;
  wire        redirect;          // mispredict, trap, MRET or FENCE.I this cycle
  wire        fencei_take;       // FENCE.I in EX acts this cycle (defined in EX)

  assign fetch_valid  = !straddle_start && !fetch_wait;
  assign instr_raw_if = straddle                   ? {imem_rdata[15:0], half_buf} :
                        (half_at_pc[1:0] != 2'b11) ? {16'b0, half_at_pc}         :
                                                     imem_rdata;
  // The I-cache reads its block RAM one cycle ahead, so imem_addr is the word
  // wanted NEXT cycle, from the next values of pc_if and straddle. A redirect
  // is not on this path: it loads pc_if, and the word for the target is
  // requested in the fetch_wait cycle after it (one bubble). When a straddle
  // will be pending, the word wanted is the one after pc_if's own, or two
  // after it when the straddling instruction now at pc_if (straddle set) ends
  // in the next word and the following one starts in that word's upper half
  // (early_straddle). Both sums come from registers, off the next-PC mux.
  // The cache address ignores a mispredict (its fetch is thrown away: fetch_wait)
  wire        if_adv_addr = !stall_if_raw && !mem_stall;
  wire        straddle_n = if_adv_addr ? (straddle_start || early_straddle) : straddle;
  wire        word_plus2 = if_adv_addr && straddle && early_straddle;
  wire [31:0] pc_seq;                // declared here, driven below: xsim requires the declaration before use
  reg  [31:0] pc_ex, pc_inc_ex;      // ID/EX registers used by the next-pc mux; assigned in the ID/EX block below
  assign imem_addr    = !rst_n     ? RESET_PC                       :   // pc_if is held at RESET_PC in reset
                        fetch_wait ? {pc_if[31:2], 2'b00}           :
                        straddle_n ? {pc_if[31:2] + (word_plus2 ? 30'd2 : 30'd1), 2'b00} :
                        if_adv_addr ? {pc_seq[31:2], 2'b00}          : {pc_if[31:2], 2'b00};
  assign imem_rd      = !fetch_wait;

  // PC Register
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      pc_if    <= RESET_PC;
      straddle <= 1'b0;
      half_buf <= 16'b0;
      fetch_wait <= 1'b0;
    end else if (redirect && !mem_stall) begin
      pc_if    <= pc_next;
      straddle <= 1'b0;
      fetch_wait <= 1'b1;
    end else if (fetch_wait) begin
      if (!mem_stall) fetch_wait <= 1'b0;   // the target's word is in the cache output next cycle
    end else if (if_advance) begin
      pc_if    <= pc_next;           // holds pc_if while a straddle is pending
      straddle <= straddle_start || early_straddle;
      if (straddle_start) half_buf <= half_at_pc;
      else if (early_straddle) half_buf <= imem_rdata[31:16];
    end
  end

  // Compressed decoder
  wire [31:0] instr_expanded_if;
  wire        illegal_c_if;

  compressed_decoder u_cdec (
    .instr_in      (instr_raw_if),
    .instr_out     (instr_expanded_if),
    .is_compressed (is_compressed_if),
    .illegal_c     (illegal_c_if)
  );

  // Branch predictor
  wire        bp_update_en;
  wire [31:0] bp_update_pc, bp_update_target;
  wire        bp_update_taken;
  wire        bp_jump_en;        // a JAL/JALR leaves EX for MEM (defined in EX)
  wire        bp_pred_fire;      // the instruction in IF moves on to ID with its prediction
  wire        bp_jalr_ex;        // the jump in EX is a JALR (defined in EX)
  wire [31:0] pc_inc;
  reg  [4:0]  rs1_addr_ex, rd_addr_ex;   // ID/EX registers, assigned in the ID/EX block below

  branch_predictor #(
    .BP_KIND     (BP_KIND),
    .BHT_ENTRIES (BP_BHT_ENTRIES),
    .GH_BITS     (BP_GH_BITS),
    .RAS_DEPTH   (BP_RAS_DEPTH),
    .JALR_BTB    (BP_JALR_BTB)
  ) u_bp (
    .clk         (clk),
    .rst_n       (rst_n),
    .pc          (pc_if),
    .pred_taken  (bp_pred_taken),
    .pred_target (bp_pred_target),
    .pred_valid  (bp_pred_valid),
    .pred_ret    (bp_pred_ret),
    .pred_fire   (bp_pred_fire),
    .pred_link   (pc_if + pc_inc),
    .update_en   (bp_update_en),
    .update_pc   (bp_update_pc),
    .update_taken(bp_update_taken),
    .update_target(bp_update_target),
    .update_jump (bp_jump_en),
    .update_jalr (bp_jalr_ex),
    .update_rd   (rd_addr_ex),
    .update_rs1  (rs1_addr_ex),
    .update_link (pc_ex + pc_inc_ex),
    .restore     (redirect)
  );
  // The prediction is used when the instruction it belongs to enters ID
  assign bp_pred_fire = fetch_valid && !stall_id && !mem_stall && !flush_id;

  // Next PC MUX
  wire        branch_mispredict_ex;
  wire [31:0] branch_target_ex;
  wire        trap_enter;
  wire [31:0] mtvec_out, mepc_out;
  wire        mret_ex;

  assign pc_inc = is_compressed_if ? 32'd2 : 32'd4;

  // Sequential next pc lands in the upper half of the word just read: a
  // compressed instruction in a lower half (pc[1] = 0), or a straddling
  // instruction (pc[1] = 1, 4 bytes, ending in the word just read). Not when
  // fetch follows a predicted-taken branch instead (pc_next mux below; a
  // redirect resets straddle in any case).
  assign seq_upper_half = fetch_valid && !(bp_pred_taken && bp_pred_valid) &&
                          (pc_if[1] ? (straddle && !is_compressed_if) : is_compressed_if);

  assign redirect = trap_enter || mret_ex || branch_mispredict_ex || fencei_take;

  // The next PC without a redirect: this is what addresses the I-cache
  assign pc_seq = !fetch_valid                   ? pc_if :
                  (bp_pred_taken && bp_pred_valid) ? bp_pred_target :
                                                   pc_if + pc_inc;

  always @(*) begin
    if (trap_enter)
      pc_next = mtvec_out;
    else if (mret_ex)
      pc_next = mepc_out;
    else if (branch_mispredict_ex)
      pc_next = branch_target_ex;
    else if (fencei_take)
      pc_next = pc_ex + pc_inc_ex;
    else
      pc_next = pc_seq;              // pc_if again while the first half of a straddling instruction is fetched or the target's word is awaited
  end

  // ════════════════════════════════════════════════════════════════════
  // IF/ID Pipeline Register
  // ════════════════════════════════════════════════════════════════════
  reg [31:0] pc_id, instr_id;
  reg [31:0] pc_inc_id;
  reg        pred_taken_id;
  reg [31:0] pred_target_id;    // where fetch went next if pred_taken_id
  reg        pred_ret_id;       // ... and that target came from the return-address stack
  reg        illegal_c_id;
  reg        valid_id;                  // stage holds a real instruction, not a bubble
  reg [31:0] raw_id;                    // original encoding, for the retire trace

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      pc_id         <= 32'b0;
      instr_id      <= 32'h0000_0013; // NOP
      pc_inc_id     <= 32'd4;
      pred_taken_id <= 1'b0;
      pred_target_id <= 32'b0;
      pred_ret_id   <= 1'b0;
      illegal_c_id  <= 1'b0;
      valid_id      <= 1'b0;
      raw_id        <= 32'b0;
    end else if (flush_id) begin   // synchronous flush: same values as reset
      pc_id         <= 32'b0;
      instr_id      <= 32'h0000_0013; // NOP
      pc_inc_id     <= 32'd4;
      pred_taken_id <= 1'b0;
      pred_target_id <= 32'b0;
      pred_ret_id   <= 1'b0;
      illegal_c_id  <= 1'b0;
      valid_id      <= 1'b0;
      raw_id        <= 32'b0;
    end else if (!stall_id && !mem_stall) begin
      pc_id         <= pc_if;
      instr_id      <= fetch_valid ? instr_expanded_if : 32'h0000_0013;  // NOP while a straddle completes
      pc_inc_id     <= pc_inc;
      pred_taken_id <= bp_pred_taken && bp_pred_valid && fetch_valid;
      pred_target_id <= bp_pred_target;
      pred_ret_id   <= bp_pred_taken && bp_pred_valid && bp_pred_ret && fetch_valid;
      illegal_c_id  <= illegal_c_if && fetch_valid;
      valid_id      <= fetch_valid;
      raw_id        <= instr_raw_if;
    end
  end

  // ════════════════════════════════════════════════════════════════════
  // ID — Instruction Decode
  // ════════════════════════════════════════════════════════════════════
  wire [4:0]          rs1_addr_id, rs2_addr_id, rd_addr_id;
  wire [31:0]         imm_id;
  wire [`CTRL_W-1:0]  ctrl_id;
  wire [31:0]         rs1_data_raw, rs2_data_raw;

  decoder u_decoder (
    .instr    (instr_id),
    .rs1_addr (rs1_addr_id),
    .rs2_addr (rs2_addr_id),
    .rd_addr  (rd_addr_id),
    .imm      (imm_id),
    .ctrl     (ctrl_id)
  );

  // Register file
  wire        wb_wr_en;
  wire [4:0]  wb_rd_addr;
  reg  [31:0] wb_rd_data;

  regfile u_regfile (
    .clk      (clk),
    .rst_n    (rst_n),
    .rs1_addr (rs1_addr_id),
    .rs1_data (rs1_data_raw),
    .rs2_addr (rs2_addr_id),
    .rs2_data (rs2_data_raw),
    .wr_en    (wb_wr_en),
    .rd_addr  (wb_rd_addr),
    .rd_data  (wb_rd_data)
  );

  // ════════════════════════════════════════════════════════════════════
  // ID/EX Pipeline Register
  // ════════════════════════════════════════════════════════════════════
  reg [31:0]         rs1_data_ex, rs2_data_ex, imm_ex;
  reg [4:0]          rs2_addr_ex;
  reg [`CTRL_W-1:0]  ctrl_ex;
  reg                pred_taken_ex;
  reg [31:0]         pred_target_ex;
  reg                pred_ret_ex;
  reg                valid_ex;
  reg [31:0]         raw_ex;
  reg [31:0]         insn_ex;    // the expanded 32-bit instruction (raw_ex is the original encoding, 16-bit for a compressed one)

  // An illegal compressed instruction traps; clear its other control bits so
  // the expansion it produced cannot write anything
  reg [`CTRL_W-1:0] ctrl_id_eff;
  always @(*) begin
    ctrl_id_eff = ctrl_id;
    if (illegal_c_id) begin
      ctrl_id_eff = {`CTRL_W{1'b0}};
      ctrl_id_eff[`CTRL_ILLEGAL] = 1'b1;
    end
  end

  // flush_ex from a load-use hazard inserts a bubble as the load moves on to
  // MEM; during a memory stall the load is held in EX, so it must not fire
  // (mispredict and trap flushes are already gated by mem_stall).
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      valid_ex      <= 1'b0;
      raw_ex        <= 32'b0;
      insn_ex       <= 32'b0;
      ctrl_ex       <= {`CTRL_W{1'b0}};
      pc_ex         <= 32'b0;
      rs1_data_ex   <= 32'b0;
      rs2_data_ex   <= 32'b0;
      imm_ex        <= 32'b0;
      pc_inc_ex     <= 32'd4;
      rs1_addr_ex   <= 5'b0;
      rs2_addr_ex   <= 5'b0;
      rd_addr_ex    <= 5'b0;
      pred_taken_ex <= 1'b0;
      pred_target_ex <= 32'b0;
      pred_ret_ex   <= 1'b0;
    end else if ((flush_ex && !mem_stall)) begin   // synchronous flush: same values as reset
      valid_ex      <= 1'b0;
      raw_ex        <= 32'b0;
      insn_ex       <= 32'b0;
      ctrl_ex       <= {`CTRL_W{1'b0}};
      pc_ex         <= 32'b0;
      rs1_data_ex   <= 32'b0;
      rs2_data_ex   <= 32'b0;
      imm_ex        <= 32'b0;
      pc_inc_ex     <= 32'd4;
      rs1_addr_ex   <= 5'b0;
      rs2_addr_ex   <= 5'b0;
      rd_addr_ex    <= 5'b0;
      pred_taken_ex <= 1'b0;
      pred_target_ex <= 32'b0;
      pred_ret_ex   <= 1'b0;
    end else if (!stall_ex && !mem_stall) begin
      ctrl_ex       <= ctrl_id_eff;
      pc_ex         <= pc_id;
      rs1_data_ex   <= rs1_data_raw;
      rs2_data_ex   <= rs2_data_raw;
      imm_ex        <= imm_id;
      pc_inc_ex     <= pc_inc_id;
      rs1_addr_ex   <= rs1_addr_id;
      rs2_addr_ex   <= rs2_addr_id;
      rd_addr_ex    <= rd_addr_id;
      pred_taken_ex <= pred_taken_id;
      pred_target_ex <= pred_target_id;
      pred_ret_ex   <= pred_ret_id;
      valid_ex      <= valid_id;
      raw_ex        <= raw_id;
      insn_ex       <= instr_id;
    end
  end

  // ════════════════════════════════════════════════════════════════════
  // EX — Execute
  // ════════════════════════════════════════════════════════════════════

  // Forwarding MUXes
  reg  [31:0] rs1_fwd, rs2_fwd;
  wire [31:0] alu_result_mem;  // From EX/MEM register
  wire [31:0] wb_data_fwd;     // From MEM/WB

  always @(*) begin
    case (fwd_rs1)
      FWD_EX_MEM:  rs1_fwd = alu_result_mem;
      FWD_MEM_WB:  rs1_fwd = wb_data_fwd;
      default:     rs1_fwd = rs1_data_ex;
    endcase
    case (fwd_rs2)
      FWD_EX_MEM:  rs2_fwd = alu_result_mem;
      FWD_MEM_WB:  rs2_fwd = wb_data_fwd;
      default:     rs2_fwd = rs2_data_ex;
    endcase
  end

  // ALU
  wire [31:0] alu_b, alu_result_ex;
  wire        alu_zero;

  assign alu_b = ctrl_ex[`CTRL_ALU_SRC] ? imm_ex : rs2_fwd;

  alu u_alu (
    .a      (rs1_fwd),
    .b      (alu_b),
    .op     (ctrl_ex[`CTRL_ALU_OP]),
    .result (alu_result_ex),
    .zero   (alu_zero)
  );

  // AUIPC result
  wire [31:0] auipc_result;
  assign auipc_result = pc_ex + imm_ex;

  // MulDiv: the divider runs in EX; a multiply only passes through EX and
  // computes in MEM
  wire [2:0]  md_op_ex = ctrl_ex[`CTRL_MULDIV_OP];
  wire        mul_ex   = ctrl_ex[`CTRL_MULDIV_EN] && !md_op_ex[2];
  wire [31:0] muldiv_result;
  wire        muldiv_busy, muldiv_valid;

  muldiv u_muldiv (
    .clk    (clk),
    .rst_n  (rst_n),
    .start  (ctrl_ex[`CTRL_MULDIV_EN]),
    .hold   (mem_stall),
    .kill   (flush_ex && !mem_stall),
    .op     (ctrl_ex[`CTRL_MULDIV_OP]),
    .a      (rs1_fwd),
    .b      (rs2_fwd),
    .result (muldiv_result),
    .busy   (muldiv_busy),
    .valid  (muldiv_valid)
  );

  // Xbrvdsp: multiply-accumulate. An accumulator instruction is committed as
  // it moves from EX to MEM (not while held, and not if a trap flushes it);
  // its products are formed in MEM and acc changes the cycle after
  wire dsp_ex = valid_ex && (raw_ex[6:0] == OP_CUSTOM0) && !ctrl_ex[`CTRL_ILLEGAL];
  wire [31:0] dsp_result;
  wire        acc_wait;     // an accumulator update is in MEM

  dsp_unit u_dsp (
    .clk    (clk),
    .rst_n  (rst_n),
    .update (dsp_ex && !mem_stall && !stall_ex && !flush_mem),
    .funct7 ({1'b0, raw_ex[30:25]}),   // bit 6 marks a loop end (loop_unit.v)
    .funct3 (raw_ex[14:12]),
    .a      (rs1_fwd),
    .b      (rs2_fwd),
    .sh     (raw_ex[24:20]),
    .result (dsp_result),
    .hold   (mem_stall),
    .a_mem  (rs1_data_mem),
    .b_mem  (rs2_data_mem),
    .acc_wait (acc_wait)
  );

  // acc.rd* (funct3 001, 010, 011) read acc in EX: one in ID waits while an
  // accumulator update (funct3 000) is in EX or MEM (dsp_unit.v)
  wire acc_rd_id = instr_id[6:0] == OP_CUSTOM0 &&
                   (instr_id[14:12] == 3'b001 || instr_id[14:12] == 3'b010 || instr_id[14:12] == 3'b011);
  wire acc_use   = acc_rd_id && ((dsp_ex && raw_ex[14:12] == 3'b000) || acc_wait);

  // Xbrvdsp: packed GF(2^8) multiply (funct3 101); gf.cfg updates poly
  // like a MAC updates acc
  wire [31:0] gf_result;

  gf_unit u_gf (
    .clk    (clk),
    .rst_n  (rst_n),
    .update (dsp_ex && raw_ex[14:12] == 3'b101 && !mem_stall && !stall_ex && !flush_mem),
    .funct7 (raw_ex[31:25]),
    .a      (rs1_fwd),
    .b      (rs2_fwd),
    .result (gf_result)
  );

  // Xbrvdsp: packed modular arithmetic (funct3 110): mq_unit, instantiated
  // in MEM, forms the products here and reduces them there
  wire mq_ex  = dsp_ex && raw_ex[14:12] == 3'b110;
  wire mq_wr_ex = mq_ex && ctrl_ex[`CTRL_REG_WR];

  // Zbkb and Zknh: scalar cryptography, one cycle in EX
  wire [31:0] zk_result;

  zk_unit u_zk (
    .insn   (insn_ex),         // the expanded word: Zcb's c.zext.h, c.sext.b and c.sext.h run here
    .a      (rs1_fwd),
    .b      (rs2_fwd),
    .result (zk_result)
  );

  // Xbrvdsp: address generators. An AGU instruction updates its address
  // register as it moves from EX to MEM, with the same gating as acc, and not
  // if the load is misaligned (it traps and runs again after the handler).
  wire agu_ex      = valid_ex && (raw_ex[6:0] == OP_CUSTOM1) && !ctrl_ex[`CTRL_ILLEGAL];
  wire agu_load_ex = agu_ex && ctrl_ex[`CTRL_MEM_RD];
  wire [31:0] agu_addr, agu_result;
  wire        misaligned_ex;

  agu u_agu (
    .clk    (clk),
    .rst_n  (rst_n),
    .update (agu_ex && !mem_stall && !stall_ex && !flush_mem && !misaligned_ex),
    .insn   (raw_ex),
    .a      (rs1_fwd),
    .addr   (agu_addr),
    .result (agu_result)
  );

  // Xbrvdsp: the hardware loop. A loop-end instruction resolves in EX like a
  // branch (below): taken while lc > 1, to lp_start.
  wire        loop_end_ex, loop_back_ex;
  wire [31:0] loop_start, loop_result;

  loop_unit u_loop (
    .clk       (clk),
    .rst_n     (rst_n),
    .update    (valid_ex && !ctrl_ex[`CTRL_ILLEGAL] && !mem_stall && !stall_ex && !flush_mem),
    .valid     (valid_ex && !ctrl_ex[`CTRL_ILLEGAL]),
    .insn      (raw_ex),
    .pc        (pc_ex),
    .a         (rs1_fwd),
    .loop_end  (loop_end_ex),
    .loop_back (loop_back_ex),
    .start     (loop_start),
    .result    (loop_result)
  );

  // Branch resolution
  reg  branch_taken_ex;
  wire [31:0] branch_target_computed;

  always @(*) begin
    branch_taken_ex = 1'b0;
    case (ctrl_ex[`CTRL_BR_TYPE])
      BR_EQ:  branch_taken_ex = (rs1_fwd == rs2_fwd);
      BR_NE:  branch_taken_ex = (rs1_fwd != rs2_fwd);
      BR_LT:  branch_taken_ex = ($signed(rs1_fwd) < $signed(rs2_fwd));
      BR_GE:  branch_taken_ex = ($signed(rs1_fwd) >= $signed(rs2_fwd));
      BR_LTU: branch_taken_ex = (rs1_fwd < rs2_fwd);
      BR_GEU: branch_taken_ex = (rs1_fwd >= rs2_fwd);
      default: branch_taken_ex = 1'b0;
    endcase
  end

  assign branch_target_computed = loop_end_ex        ? loop_start :
                                  ctrl_ex[`CTRL_JALR] ? {alu_result_ex[31:1], 1'b0} : (pc_ex + imm_ex);

  // Mispredict detection
  wire is_branch_or_jump;
  assign is_branch_or_jump = (ctrl_ex[`CTRL_BR_TYPE] != BR_NONE) ||
                              ctrl_ex[`CTRL_JAL] || ctrl_ex[`CTRL_JALR] || loop_end_ex;

  wire actual_taken;
  assign actual_taken = branch_taken_ex || ctrl_ex[`CTRL_JAL] || ctrl_ex[`CTRL_JALR] || loop_back_ex;

  // Redirects (mispredict here, MRET below, traps in MEM) act only on a cycle
  // when the pipeline advances. During a memory stall the EX and MEM
  // instructions are held, so acting early would flush the branch or jump
  // itself while its redirect is lost (the PC does not load while stalled).
  // A mispredict is a wrong direction, or taken to the wrong place (the
  // target fetch followed, pred_target_ex, differs from the real one). A taken
  // prediction for an instruction that is not a branch or jump (a BTB alias,
  // or a stale entry) is also a mispredict: fall through to pc+len. Not while
  // the divider holds that instruction in EX: the flush would clear EX with the
  // divide still in it (it never reaches MEM), so the redirect waits for the
  // cycle the divide leaves (found by the board soak, doc/board_soak.md).
  assign branch_mispredict_ex = !mem_stall && valid_ex &&
    ((is_branch_or_jump &&
      ((actual_taken != pred_taken_ex) ||
       (actual_taken && (branch_target_computed != pred_target_ex)))) ||
     (!is_branch_or_jump && pred_taken_ex && !muldiv_busy));

  assign branch_target_ex = actual_taken ? branch_target_computed :
                            (pc_ex + pc_inc_ex);

  // Misaligned load or store: the address is known here, the exception is
  // taken when the instruction reaches MEM (the access itself is suppressed)
  wire mem_access_ex = ctrl_ex[`CTRL_MEM_RD] || ctrl_ex[`CTRL_MEM_WR];
  // The data address: rs1 + imm from the ALU, or an address register's value
  wire [31:0] mem_addr_ex = (raw_ex[6:0] == OP_CUSTOM1) ? agu_addr : alu_result_ex;
  assign misaligned_ex = mem_access_ex &&
    ((ctrl_ex[`CTRL_MEM_WIDTH] == 2'd1 && mem_addr_ex[0]) ||
     (ctrl_ex[`CTRL_MEM_WIDTH] == 2'd2 && mem_addr_ex[1:0] != 2'b00));

  // FENCE.I (MISC-MEM, funct3 = 001): invalidate the I-cache and refetch the
  // next instruction, so nothing fetched before the fence runs. The D-cache
  // is write-through, so older stores are already in memory.
  wire fencei_ex = valid_ex && (raw_ex[6:0] == 7'b0001111) && (raw_ex[14:12] == 3'b001);
  assign fencei_take = !mem_stall && fencei_ex;
  assign icache_invalidate = fencei_take;

  // Branch predictor update
  assign bp_update_en     = !mem_stall && ((ctrl_ex[`CTRL_BR_TYPE] != BR_NONE) || loop_end_ex);  // once per branch
  assign bp_update_pc     = pc_ex;
  assign bp_update_taken  = branch_taken_ex || loop_back_ex;
  assign bp_update_target = branch_target_computed;
  // Jumps train the BTB and the committed return-address stack once, as they
  // leave EX for MEM: not while held, and not when a trap flushes them (an
  // interrupt taken at the jump, or an exception of the instruction in MEM)
  wire   jump_ex    = ctrl_ex[`CTRL_JAL] || ctrl_ex[`CTRL_JALR];
  assign bp_jalr_ex = ctrl_ex[`CTRL_JALR];
  assign bp_jump_en = valid_ex && jump_ex && !mem_stall && !stall_ex && !trap_enter;
  // A return whose target came from the stack and was right (an event)
  wire   ras_hit    = bp_jump_en && pred_ret_ex && !branch_mispredict_ex;

  // MRET
  assign mret_ex = !mem_stall && ctrl_ex[`CTRL_MRET];  // mstatus update once

  // EX result select
  reg [31:0] ex_result;
  always @(*) begin
    case (ctrl_ex[`CTRL_WB_SEL])
      WB_ALU:    ex_result = alu_result_ex;
      WB_PC4:    ex_result = pc_ex + pc_inc_ex;
      WB_MULDIV: ex_result = muldiv_result;
      WB_AUIPC:  ex_result = auipc_result;
      WB_DSP:    ex_result = (raw_ex[6:0] != OP_CUSTOM0)  ? zk_result :
                             (raw_ex[14:12] == 3'b101) ? gf_result : dsp_result;
      WB_AGU:    ex_result = (raw_ex[23:22] == 2'b10) ? loop_result : agu_result;   // lp.rd : ar.rd*
      WB_MEM:    ex_result = mem_addr_ex;
      default:   ex_result = alu_result_ex;
    endcase
  end

  // ════════════════════════════════════════════════════════════════════
  // EX/MEM Pipeline Register
  // ════════════════════════════════════════════════════════════════════
  reg [31:0]         pc_mem;
  reg [31:0]         ex_result_mem, rs2_data_mem;
  reg [4:0]          rd_addr_mem;
  reg [`CTRL_W-1:0]  ctrl_mem;


  reg                valid_mem;
  reg [31:0]         raw_mem;
  reg                misaligned_mem;
  reg  [31:0]        rs1_data_mem;      // a multiply's first operand

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ctrl_mem       <= {`CTRL_W{1'b0}};
      pc_mem         <= 32'b0;
      ex_result_mem  <= 32'b0;
      rs2_data_mem   <= 32'b0;
      rs1_data_mem   <= 32'b0;
      rd_addr_mem    <= 5'b0;
      misaligned_mem <= 1'b0;
      valid_mem      <= 1'b0;
      raw_mem        <= 32'b0;
    end else if (flush_mem) begin   // synchronous flush: same values as reset
      ctrl_mem       <= {`CTRL_W{1'b0}};
      pc_mem         <= 32'b0;
      ex_result_mem  <= 32'b0;
      rs2_data_mem   <= 32'b0;
      rs1_data_mem   <= 32'b0;
      rd_addr_mem    <= 5'b0;
      misaligned_mem <= 1'b0;
      valid_mem      <= 1'b0;
      raw_mem        <= 32'b0;
    end else if (!mem_stall) begin
      ctrl_mem       <= ctrl_ex;
      pc_mem         <= pc_ex;
      ex_result_mem  <= ex_result;
      rs2_data_mem   <= rs2_fwd;
      rs1_data_mem   <= rs1_fwd;
      rd_addr_mem    <= rd_addr_ex;
      misaligned_mem <= misaligned_ex;
      // While EX is stalled (multi-cycle MUL/DIV) this register keeps copying
      // the waiting instruction; only the final copy is a real instruction.
      valid_mem      <= valid_ex && !stall_ex;
      raw_mem        <= raw_ex;
    end
  end

  // ════════════════════════════════════════════════════════════════════
  // MEM — Memory Access
  // ════════════════════════════════════════════════════════════════════
  // ── A extension (LR.W, SC.W, AMO*.W; doc/a_extension.md) ───────────────
  // One hart and no other bus master, so an atomic memory operation is a read
  // and then a write of the same word, with the pipeline held in MEM between
  // them (amo_stall) and nothing else using the D-cache port: no other master
  // can see or split it, and an interrupt is taken only after it completes
  // (it acts on the instruction in EX). Phase 0 reads the word and keeps it in
  // amo_old; phase 1 writes the new value. LR is the read alone; SC is the
  // write alone, and only if the reservation holds. The decoder gives every
  // A instruction the control bits of a word load, so the hazard unit treats
  // its result like a load's (one bubble for a dependent instruction).
  // The reservation is one word (address bits 31:2), valid or not: LR sets it,
  // SC always clears it, and a trap or MRET clears it (a context switch cannot
  // leave one behind). A plain store does not clear it (as on Spike, and the
  // specification does not require it on one hart). The uncached peripheral
  // window is not special: an AMO there is a read then a write on the bus.
  wire        amo_op_mem  = valid_mem && ctrl_mem[`CTRL_MEM_RD] && raw_mem[6:0] == OP_AMO;
  wire        amo_mem     = amo_op_mem && !misaligned_mem;       // an A access, not a trap
  wire [4:0]  amo_f5      = raw_mem[31:27];
  wire        amo_is_lr   = amo_f5 == 5'b00010;
  wire        amo_is_sc   = amo_f5 == 5'b00011;
  wire        amo_is_rmw  = !amo_is_lr && !amo_is_sc;
  reg         res_valid;                 // the reservation
  reg  [31:2] res_addr;
  wire        sc_ok       = res_valid && res_addr == ex_result_mem[31:2];
  reg         amo_ph;                    // 0: read phase, 1: write phase (read-modify-write only)
  reg  [31:0] amo_old;                   // the word the read phase returned
  assign amo_stall = amo_mem && amo_is_rmw && !amo_ph;

  reg  [31:0] amo_new;                   // the value the write phase stores
  always @(*) begin
    case (amo_f5)
      5'b00000: amo_new = amo_old + rs2_data_mem;                                       // AMOADD
      5'b00100: amo_new = amo_old ^ rs2_data_mem;                                       // AMOXOR
      5'b01100: amo_new = amo_old & rs2_data_mem;                                       // AMOAND
      5'b01000: amo_new = amo_old | rs2_data_mem;                                       // AMOOR
      5'b10000: amo_new = ($signed(amo_old) < $signed(rs2_data_mem)) ? amo_old : rs2_data_mem;   // AMOMIN
      5'b10100: amo_new = ($signed(amo_old) < $signed(rs2_data_mem)) ? rs2_data_mem : amo_old;   // AMOMAX
      5'b11000: amo_new = (amo_old < rs2_data_mem) ? amo_old : rs2_data_mem;            // AMOMINU
      5'b11100: amo_new = (amo_old < rs2_data_mem) ? rs2_data_mem : amo_old;            // AMOMAXU
      default:  amo_new = rs2_data_mem;                                                 // AMOSWAP, SC
    endcase
  end
  wire amo_rd_now = amo_mem && (amo_is_lr || (amo_is_rmw && !amo_ph));
  wire amo_wr_now = amo_mem && ((amo_is_sc && sc_ok) || (amo_is_rmw && amo_ph));
  wire amo_store  = amo_mem && ((amo_is_sc && sc_ok) || amo_is_rmw);   // this instruction writes memory

  // Phase 0 ends when the read has completed and nothing else holds MEM; the
  // same condition lets the D-cache leave its uncached-done state
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      amo_ph    <= 1'b0;
      amo_old   <= 32'b0;
      res_valid <= 1'b0;
      res_addr  <= 30'b0;
    end else begin
      if (!mem_stall)
        amo_ph <= 1'b0;
      else if (amo_stall && dmem_ready && !dmem_hold) begin
        amo_ph  <= 1'b1;
        amo_old <= dmem_rdata;
      end
      if (trap_enter || mret_ex)
        res_valid <= 1'b0;
      else if (!mem_stall && amo_mem && amo_is_lr) begin
        res_valid <= 1'b1;
        res_addr  <= ex_result_mem[31:2];
      end else if (!mem_stall && amo_mem && amo_is_sc)
        res_valid <= 1'b0;
    end
  end

  assign dmem_addr     = ex_result_mem;
  assign dmem_rd       = (ctrl_mem[`CTRL_MEM_RD] && !misaligned_mem && raw_mem[6:0] != OP_AMO) || amo_rd_now;
  assign dmem_wr       = (ctrl_mem[`CTRL_MEM_WR] && !misaligned_mem) || amo_wr_now;
  assign dmem_width    = ctrl_mem[`CTRL_MEM_WIDTH];
  assign dmem_sign_ext = ctrl_mem[`CTRL_MEM_SIGN];
  assign dmem_wdata    = amo_mem ? amo_new : rs2_data_mem;

  // Multiply, from operands registered at the end of EX. Being in MEM keeps
  // the multiplier off the forwarding path into EX (the critical path when it
  // sat in EX); the hazard unit holds a dependent instruction for one cycle,
  // as after a load.
  wire [2:0]  md_op_mem = ctrl_mem[`CTRL_MULDIV_OP];
  wire        mul_mem   = ctrl_mem[`CTRL_MULDIV_EN] && !md_op_mem[2];
  wire signed [32:0] mul_a = {md_op_mem != MD_MULHU && rs1_data_mem[31], rs1_data_mem};
  wire signed [32:0] mul_b = {md_op_mem == MD_MULH && rs2_data_mem[31], rs2_data_mem};
  wire signed [65:0] mul_p = mul_a * mul_b;
`ifdef RISCV_FORMAL_ALTOPS
  // Formal builds replace the multiplier by cheap stand-ins that riscv-formal's
  // specs use too (RISCV_FORMAL_ALTOPS): the checks then cover operand
  // selection, control and write-back, not the product itself.
  wire [31:0] mul_result = (md_op_mem == MD_MUL)    ? ((rs1_data_mem + rs2_data_mem) ^ 32'h5876063e) :
                           (md_op_mem == MD_MULH)   ? ((rs1_data_mem + rs2_data_mem) ^ 32'hf6583fb7) :
                           (md_op_mem == MD_MULHSU) ? ((rs1_data_mem - rs2_data_mem) ^ 32'hecfbe137) :
                                                      ((rs1_data_mem + rs2_data_mem) ^ 32'h949ce5e8);
`else
  wire [31:0] mul_result = (md_op_mem == MD_MUL) ? mul_p[31:0] : mul_p[63:32];
`endif

  // Xbrvdsp modular arithmetic: products from EX, reduction here in MEM, so
  // a result is used like a multiply's; mqmul2 takes a second MEM cycle,
  // holding the pipeline (mq_stall). mq.cfg and mq.zeta update state like
  // gf.cfg, as they leave EX.
  wire mq_mem = valid_mem && ctrl_mem[`CTRL_WB_SEL] == WB_DSP &&
                raw_mem[6:0] == OP_CUSTOM0 && raw_mem[14:12] == 3'b110;
  wire [31:0] mq_result;

  // Operand isolation: the unit's multipliers and adders see zeros unless an
  // mq instruction is in EX, so code that never uses it does not toggle them
  // (the operand buses change on every instruction).
  wire [6:0]  mq_f7_ex = mq_ex ? raw_ex[31:25] : 7'd0;
  wire [31:0] mq_a_ex  = mq_ex ? rs1_fwd : 32'd0;
  wire [31:0] mq_b_ex  = mq_ex ? rs2_fwd : 32'd0;

  mq_unit u_mq (
    .clk        (clk),
    .rst_n      (rst_n),
    .update     (mq_ex && !mem_stall && !stall_ex && !flush_mem),
    .load       (mq_wr_ex && !mem_stall),
    .funct7_ex  (mq_f7_ex),
    .a_ex       (mq_a_ex),
    .b_ex       (mq_b_ex),
    .in_mem     (mq_mem),
    .hold       (mem_stall),
    .funct7_mem (raw_mem[31:25]),
    .a_mem      (rs1_data_mem),
    .b_mem      (rs2_data_mem),
    .result_mem (mq_result),
    .stall      (mq_stall)
  );

  // MEM result
  wire [31:0] mem_result;
  assign mem_result = amo_mem && amo_is_sc  ? {31'b0, !sc_ok} :
                      amo_mem && amo_is_rmw  ? amo_old :
                      ctrl_mem[`CTRL_MEM_RD] ? dmem_rdata :
                      mul_mem                ? mul_result :
                      mq_mem                 ? mq_result  : ex_result_mem;

  // Trap logic
  wire        irq_pending;
  wire [4:0]  irq_code;
  wire [31:0] csr_rdata;

  // Forwarding tap from MEM. A CSR instruction's result (the CSR value read
  // here in MEM) is not forwarded from MEM: the hazard unit holds a dependent
  // instruction for a cycle and it takes the value from WB. Forwarding it from
  // here put the CSR read mux, and mip straight from the peripherals, on a
  // critical path into EX.
  assign alu_result_mem = ex_result_mem;

  // Exceptions belong to the instruction in MEM, which does not retire.
  // Interrupts are taken at the instruction in EX (mepc = pc_ex): it and all
  // younger instructions are flushed, and the instruction in MEM completes
  // normally, so nothing runs twice after MRET. An interrupt waits while EX
  // is a bubble, a MUL/DIV is busy, or MEM holds a CSR instruction (whose
  // write the trap would otherwise override).
  wire exc_mem  = valid_mem && (ctrl_mem[`CTRL_ECALL] || ctrl_mem[`CTRL_EBREAK] ||
                                ctrl_mem[`CTRL_ILLEGAL] || misaligned_mem);
  wire irq_take = irq_pending && valid_ex && !stall_ex && !ctrl_mem[`CTRL_CSR_EN] && !exc_mem;

  assign trap_enter = !mem_stall && (exc_mem || irq_take);

  reg [31:0] trap_cause, trap_val;
  always @(*) begin
    trap_cause = 32'b0;
    trap_val   = 32'b0;
    if (ctrl_mem[`CTRL_ILLEGAL]) begin
      trap_cause = 32'd2;
    end else if (ctrl_mem[`CTRL_ECALL]) begin
      trap_cause = 32'd11;
    end else if (ctrl_mem[`CTRL_EBREAK]) begin
      trap_cause = 32'd3;
    end else if (misaligned_mem) begin
      // store/AMO address misaligned (6) for a store, SC or AMO; load address misaligned (4) for a load or LR
      trap_cause = (ctrl_mem[`CTRL_MEM_WR] || (amo_op_mem && !amo_is_lr)) ? 32'd6 : 32'd4;
      trap_val   = ex_result_mem;
    end else if (irq_take) begin
      trap_cause = {1'b1, 26'b0, irq_code};
    end
  end

  // ════════════════════════════════════════════════════════════════════
  // MEM/WB Pipeline Register
  // ════════════════════════════════════════════════════════════════════
  reg [31:0]         mem_result_wb;
  reg [31:0]         csr_rdata_wb;
  reg [4:0]          rd_addr_wb;
  reg [`CTRL_W-1:0]  ctrl_wb;
  reg                valid_wb;          // high for exactly one cycle per retired instruction
  reg [31:0]         pc_wb, raw_wb, mem_addr_wb, mem_wdata_wb;
  reg                amo_st_wb;         // an A instruction that wrote memory

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ctrl_wb      <= {`CTRL_W{1'b0}};
      mem_result_wb <= 32'b0;
      csr_rdata_wb <= 32'b0;
      rd_addr_wb   <= 5'b0;
      valid_wb     <= 1'b0;
      pc_wb        <= 32'b0;
      raw_wb       <= 32'b0;
      mem_addr_wb  <= 32'b0;
      mem_wdata_wb <= 32'b0;
      amo_st_wb    <= 1'b0;
    end else if (!mem_stall) begin
      ctrl_wb      <= ctrl_mem;
      mem_result_wb <= mem_result;
      csr_rdata_wb <= csr_rdata;
      rd_addr_wb   <= rd_addr_mem;
      valid_wb     <= valid_mem && !exc_mem;   // a trapping instruction does not retire
      pc_wb        <= pc_mem;
      raw_wb       <= raw_mem;
      mem_addr_wb  <= ex_result_mem;
      mem_wdata_wb <= amo_mem ? amo_new : rs2_data_mem;
      amo_st_wb    <= amo_store;
    end else begin
      valid_wb     <= 1'b0;                    // held by a stall: already retired
    end
  end

  // ════════════════════════════════════════════════════════════════════
  // WB — Writeback
  // ════════════════════════════════════════════════════════════════════
  always @(*) begin
    case (ctrl_wb[`CTRL_WB_SEL])
      WB_MEM:    wb_rd_data = mem_result_wb;
      WB_CSR:    wb_rd_data = csr_rdata_wb;
      default:   wb_rd_data = mem_result_wb;
    endcase
  end

  assign wb_wr_en   = ctrl_wb[`CTRL_REG_WR] && valid_wb;
  assign wb_rd_addr = rd_addr_wb;
  assign wb_data_fwd = wb_rd_data;  // Forwarding tap

  // Retire trace
  assign retire_valid     = valid_wb;
  assign retire_pc        = pc_wb;
  assign retire_insn      = raw_wb;
  assign retire_rd_we     = wb_wr_en && (rd_addr_wb != 5'd0);
  assign retire_rd_addr   = rd_addr_wb;
  assign retire_rd_wdata  = wb_rd_data;
  assign retire_mem_we    = valid_wb && (ctrl_wb[`CTRL_MEM_WR] || amo_st_wb);
  assign retire_mem_addr  = mem_addr_wb;
  assign retire_mem_wdata = mem_wdata_wb;
  assign retire_mem_width = ctrl_wb[`CTRL_MEM_WIDTH];

  // ════════════════════════════════════════════════════════════════════
  // CSR Unit
  // ════════════════════════════════════════════════════════════════════
  wire [31:0] csr_wdata;
  // CSR write data comes from EX: rs1 for CSRRW/S/C, zimm for CSRRWI/SI/CI
  assign csr_wdata = ex_result_mem;

  wire [16:1] hpm_ev;
  wire        load_use_hazard, mul_use_hazard, csr_use_hazard;   // from u_hazard
  perf_events u_perf (
    .clk(clk), .rst_n(rst_n), .valid_wb(valid_wb), .raw_wb(raw_wb),
    .dmem_stall(dmem_stall), .imem_stall(imem_stall),
    .stall_ex(stall_ex), .stall_id(stall_id), .flush_id(flush_id), .flush_ex(flush_ex),
    .flush_mem(flush_mem), .mem_stall(mem_stall),
    .load_use(load_use_hazard), .mul_use(mul_use_hazard), .csr_use(csr_use_hazard),
    .mispredict(branch_mispredict_ex), .jump_ex(jump_ex), .ras_hit(ras_hit),
    .trap_enter(trap_enter), .exc_mem(exc_mem), .valid_mem(valid_mem), .irq_take(irq_take),
    .mret(mret_ex), .fencei(fencei_take), .fetch_wait(fetch_wait), .ev(hpm_ev)
  );

  // Zkr entropy source: the ring-oscillator source with `define BRV32P_ENTROPY_RO, else a simulation noise model
  wire [31:0] seed_val;
  wire        seed_rd, seed_health_fail, seed_bist_done;   // the last two are for debug and the proofs
  zkr_entropy u_entropy (.clk(clk), .rst_n(rst_n), .seed_rd(seed_rd), .seed_val(seed_val),
                         .health_fail(seed_health_fail), .bist_done_o(seed_bist_done));

  csr u_csr (
    .clk           (clk),
    .rst_n         (rst_n),
    .csr_en        (valid_mem && ctrl_mem[`CTRL_CSR_EN] && !trap_enter && !mem_stall),  // write once; read value is the old one
    .csr_addr      (ctrl_mem[`CTRL_CSR_ADDR]),
    .csr_op        (ctrl_mem[`CTRL_CSR_OP]),
    .csr_wdata     (csr_wdata),
    .csr_rdata     (csr_rdata),
    .trap_enter    (trap_enter),
    .trap_cause    (trap_cause),
    .trap_val      (trap_val),
    .trap_pc       (exc_mem ? pc_mem : pc_ex),
    .mtvec_out     (mtvec_out),
    .mepc_out      (mepc_out),
    .mret          (mret_ex),
    .ext_irq       (ext_irq),
    .timer_irq     (timer_irq),
    .instr_retired (valid_wb),
    .seed_val      (seed_val),
    .seed_rd       (seed_rd),
    .hpm_ev        (hpm_ev),
    .perf_cnt      (perf_cnt),
    .irq_pending   (irq_pending),
    .irq_code      (irq_code)
  );

  // ════════════════════════════════════════════════════════════════════
  // Hazard Unit
  // ════════════════════════════════════════════════════════════════════
  hazard_unit u_hazard (
    .id_rs1           (rs1_addr_id),
    .id_rs2           (rs2_addr_id),
    .ex_rs1           (rs1_addr_ex),
    .ex_rs2           (rs2_addr_ex),
    .ex_rd            (rd_addr_ex),
    .ex_reg_wr        (ctrl_ex[`CTRL_REG_WR]),
    .ex_mem_rd        (ctrl_ex[`CTRL_MEM_RD]),
    .ex_mul           (mul_ex || mq_wr_ex),
    .ex_csr           (ctrl_ex[`CTRL_CSR_EN] && ctrl_ex[`CTRL_REG_WR]),
    .ex_wb_sel        (ctrl_ex[`CTRL_WB_SEL]),
    .mem_rd           (rd_addr_mem),
    .mem_reg_wr       (ctrl_mem[`CTRL_REG_WR]),
    .wb_rd            (rd_addr_wb),
    .wb_reg_wr        (ctrl_wb[`CTRL_REG_WR]),
    .branch_mispredict(branch_mispredict_ex || trap_enter || mret_ex || fencei_take),
    .jump_ex          (ctrl_ex[`CTRL_JAL] || ctrl_ex[`CTRL_JALR]),
    .trap             (trap_enter),
    .muldiv_busy      (muldiv_busy),
    .acc_use          (acc_use),
    .fwd_rs1          (fwd_rs1),
    .fwd_rs2          (fwd_rs2),
    .stall_if         (stall_if),
    .stall_if_raw     (stall_if_raw),
    .stall_id         (stall_id),
    .stall_ex         (stall_ex),
    .flush_id         (flush_id),
    .flush_ex         (flush_ex),
    .flush_mem        (flush_mem),
    .load_use_hazard  (load_use_hazard),
    .mul_use_hazard   (mul_use_hazard),
    .csr_use_hazard   (csr_use_hazard)
  );

`ifdef RISCV_FORMAL
  `include "brv32p_rvfi.vh"
`endif

endmodule
