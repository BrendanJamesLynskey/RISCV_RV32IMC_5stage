// ============================================================================
// decoder.v — RV32IMC Instruction Decoder for BRV32P
// ============================================================================
// Decodes a 32-bit instruction (already expanded from C) into the control
// bundle plus register addresses and immediate value.
// ============================================================================

module decoder (
  input  wire [31:0]          instr,
  output wire [4:0]           rs1_addr,
  output wire [4:0]           rs2_addr,
  output wire [4:0]           rd_addr,
  output reg  [31:0]          imm,
  output reg  [43:0]          ctrl   // CTRL_W = 44
);

  `include "brv32p_defs.vh"

  wire [6:0] opcode;
  wire [2:0] funct3;
  wire [6:0] funct7;

  assign opcode   = instr[6:0];
  assign funct3   = instr[14:12];
  assign funct7   = instr[31:25];
  assign rs1_addr = instr[19:15];
  assign rs2_addr = instr[24:20];
  assign rd_addr  = instr[11:7];

  // ── Immediate generation ─────────────────────────────────────────────
  always @(*) begin
    case (opcode)
      OP_LOAD, OP_JALR, OP_IMM:
        imm = {{20{instr[31]}}, instr[31:20]};
      OP_STORE:
        imm = {{20{instr[31]}}, instr[31:25], instr[11:7]};
      OP_BRANCH:
        imm = {{19{instr[31]}}, instr[31], instr[7], instr[30:25], instr[11:8], 1'b0};
      OP_LUI, OP_AUIPC:
        imm = {instr[31:12], 12'b0};
      OP_JAL:
        imm = {{11{instr[31]}}, instr[31], instr[19:12], instr[20], instr[30:21], 1'b0};
      OP_SYSTEM:   // CSR write data: zimm (the rs1 field) for CSRR*I, else 0 (rs1 + 0)
        imm = instr[14] ? {27'b0, instr[19:15]} : 32'b0;
      default:
        imm = 32'b0;
    endcase
  end

  // ── Zbkb, Zbkc, Zbkx, Zknh, Zkne, Zknd (scalar cryptography): zk_unit.v
  wire [11:0] imm12 = instr[31:20];
  wire is_zk =
    (opcode == OP_REG &&
      ((funct7 == 7'b0110000 && (funct3 == 3'b001 || funct3 == 3'b101)) ||                   // rol, ror
       (funct7 == 7'b0100000 && (funct3 == 3'b111 || funct3 == 3'b110 || funct3 == 3'b100)) || // andn, orn, xnor
       (funct7 == 7'b0000100 && (funct3 == 3'b100 || funct3 == 3'b111)) ||                   // pack, packh
       (funct7 == 7'b0000101 && (funct3 == 3'b001 || funct3 == 3'b011)) ||                   // clmul, clmulh
       (funct7 == 7'b0010100 && (funct3 == 3'b010 || funct3 == 3'b100)) ||                   // xperm4, xperm8
       (funct3 == 3'b000 && (funct7 == 7'h28 || funct7 == 7'h29 || funct7 == 7'h2a ||        // sha512*
                             funct7 == 7'h2b || funct7 == 7'h2e || funct7 == 7'h2f)) ||
       (funct3 == 3'b000 && (funct7[4:0] == 5'b10001 || funct7[4:0] == 5'b10011 ||           // aes32*: bs in
                             funct7[4:0] == 5'b10101 || funct7[4:0] == 5'b10111)))) ||       // funct7[6:5]
    (opcode == OP_IMM &&
      ((funct3 == 3'b101 && (funct7 == 7'b0110000 ||                                         // rori
                             imm12 == 12'h687 || imm12 == 12'h698 || imm12 == 12'h08f)) ||   // brev8, rev8, unzip
       (funct3 == 3'b001 && (imm12 == 12'h08f || imm12 == 12'h100 || imm12 == 12'h101 ||     // zip, sha256*
                             imm12 == 12'h102 || imm12 == 12'h103))));

  // ── Zba, Zbb, Zbs (the B extension): the encodings Zbkb does not already cover, handled in zk_unit.v
  wire is_zb =
    (opcode == OP_REG &&
      ((funct7 == 7'b0010000 && (funct3 == 3'b010 || funct3 == 3'b100 || funct3 == 3'b110)) ||   // sh1add, sh2add, sh3add
       (funct7 == 7'b0000101 && funct3[2]) ||                                                    // min, minu, max, maxu
       (funct7 == 7'b0100100 && (funct3 == 3'b001 || funct3 == 3'b101)) ||                       // bclr, bext
       (funct7 == 7'b0110100 && funct3 == 3'b001) ||                                             // binv
       (funct7 == 7'b0010100 && funct3 == 3'b001))) ||                                           // bset
    (opcode == OP_IMM &&
      ((funct3 == 3'b001 && (funct7 == 7'b0100100 || funct7 == 7'b0110100 || funct7 == 7'b0010100 ||   // bclri, binvi, bseti
                             (funct7 == 7'b0110000 && (imm12[4:0] == 5'd0 || imm12[4:0] == 5'd1 ||    // clz, ctz
                                                       imm12[4:0] == 5'd2 || imm12[4:0] == 5'd4 ||    // cpop, sext.b
                                                       imm12[4:0] == 5'd5)))) ||                      // sext.h
       (funct3 == 3'b101 && (funct7 == 7'b0100100 || imm12 == 12'h287))));                            // bexti, orc.b

  // ── Zicond: czero.eqz and czero.nez (OP, funct7 0000111, funct3 101 and 111), handled in zk_unit.v
  wire is_zicond = opcode == OP_REG && funct7 == 7'b0000111 && (funct3 == 3'b101 || funct3 == 3'b111);

  // ── CSR legality ─────────────────────────────────────────────────────
  // The CSR address is in the instruction, so legality is decided here, in ID. An access to an address
  // csr.v does not implement, or a write to a read-only CSR (address bits [11:10] = 2'b11), is an illegal
  // instruction: no CSR access, no register write. CSRRW/CSRRWI always write; CSRRS/CSRRC and the immediate
  // forms write only when the rs1 field (the zimm) is non-zero.
  wire [4:0]  csr_lo5 = imm12[4:0];
  wire        csr_hpm_lo = csr_lo5 >= 5'd3 && csr_lo5 <= 5'd16;   // counter 3..16
  wire        csr_impl =
    imm12 == CSR_SEED     || imm12 == CSR_MSTATUS  || imm12 == CSR_MISA     || imm12 == CSR_MIE     ||
    imm12 == CSR_MTVEC    || imm12 == CSR_MSCRATCH || imm12 == CSR_MEPC     || imm12 == CSR_MCAUSE  ||
    imm12 == CSR_MTVAL    || imm12 == CSR_MIP      || imm12 == CSR_MCOUNTINHIBIT ||
    imm12 == CSR_MCYCLE   || imm12 == CSR_MINSTRET || imm12 == CSR_MCYCLEH || imm12 == CSR_MINSTRETH ||
    imm12 == CSR_CYCLE    || imm12 == CSR_INSTRET  || imm12 == CSR_CYCLEH  || imm12 == CSR_INSTRETH ||
    imm12 == CSR_MHARTID  || imm12 == CSR_MVENDORID || imm12 == CSR_MARCHID || imm12 == CSR_MIMPID ||
    imm12 == CSR_MCONFIGPTR || imm12 == CSR_MSTATUSH ||
    (csr_hpm_lo && (imm12[11:5] == 7'h58 || imm12[11:5] == 7'h5C ||    // 0xB03.. mhpmcounter, 0xB83.. high halves
                    imm12[11:5] == 7'h60 || imm12[11:5] == 7'h64 ||    // 0xC03.. hpmcounter,  0xC83.. high halves
                    imm12[11:5] == 7'h19));                            // 0x323.. mhpmevent
  wire        csr_writes = funct3[1:0] == 2'b01 || instr[19:15] != 5'd0;
  wire        csr_illegal = !csr_impl || (imm12[11:10] == 2'b11 && csr_writes);

  // ── Control signal generation ────────────────────────────────────────
  always @(*) begin
    // Defaults — everything off
    ctrl = {`CTRL_W{1'b0}};

    case (opcode)
      OP_LUI: begin
        ctrl[`CTRL_REG_WR]  = 1'b1;
        ctrl[`CTRL_ALU_OP]  = ALU_PASS_B;
        ctrl[`CTRL_ALU_SRC] = 1'b1;
        ctrl[`CTRL_WB_SEL]  = WB_ALU;
      end

      OP_AUIPC: begin
        ctrl[`CTRL_REG_WR]  = 1'b1;
        ctrl[`CTRL_WB_SEL]  = WB_AUIPC;  // pc + imm, computed in EX
      end

      OP_JAL: begin
        ctrl[`CTRL_JAL]     = 1'b1;
        ctrl[`CTRL_REG_WR]  = 1'b1;
        ctrl[`CTRL_WB_SEL]  = WB_PC4;
      end

      OP_JALR: begin
        ctrl[`CTRL_JALR]    = 1'b1;
        ctrl[`CTRL_REG_WR]  = 1'b1;
        ctrl[`CTRL_ALU_SRC] = 1'b1;
        ctrl[`CTRL_ALU_OP]  = ALU_ADD;
        ctrl[`CTRL_WB_SEL]  = WB_PC4;
      end

      OP_BRANCH: begin
        case (funct3)
          3'b000: ctrl[`CTRL_BR_TYPE] = BR_EQ;
          3'b001: ctrl[`CTRL_BR_TYPE] = BR_NE;
          3'b100: ctrl[`CTRL_BR_TYPE] = BR_LT;
          3'b101: ctrl[`CTRL_BR_TYPE] = BR_GE;
          3'b110: ctrl[`CTRL_BR_TYPE] = BR_LTU;
          3'b111: ctrl[`CTRL_BR_TYPE] = BR_GEU;
          default: ctrl[`CTRL_ILLEGAL] = 1'b1;
        endcase
      end

      OP_LOAD: begin
        ctrl[`CTRL_MEM_RD]    = 1'b1;
        ctrl[`CTRL_REG_WR]    = 1'b1;
        ctrl[`CTRL_ALU_SRC]   = 1'b1;
        ctrl[`CTRL_ALU_OP]    = ALU_ADD;
        ctrl[`CTRL_WB_SEL]    = WB_MEM;
        ctrl[`CTRL_MEM_WIDTH] = funct3[1:0];
        ctrl[`CTRL_MEM_SIGN]  = ~funct3[2];
      end

      OP_STORE: begin
        ctrl[`CTRL_MEM_WR]    = 1'b1;
        ctrl[`CTRL_ALU_SRC]   = 1'b1;
        ctrl[`CTRL_ALU_OP]    = ALU_ADD;
        ctrl[`CTRL_MEM_WIDTH] = funct3[1:0];
      end

      // A extension (doc/a_extension.md). The funct5 field is instr[31:27]; aq and rl (instr[26:25])
      // are accepted and ignored (one hart, one in-order memory port). The address is rs1 + 0
      // (imm is 0 for this opcode). Every form is marked as a word load (MEM_RD) so the hazard unit
      // treats the result like a load's; the core's MEM stage does the read-modify-write
      // (brv32p_core.v, "A extension").
      OP_AMO: begin
        if (funct3 == 3'b010 &&
            (instr[31:27] == 5'b00001 || instr[31:27] == 5'b00000 || instr[31:27] == 5'b00100 ||   // swap, add, xor
             instr[31:27] == 5'b01100 || instr[31:27] == 5'b01000 || instr[31:27] == 5'b10000 ||   // and, or, min
             instr[31:27] == 5'b10100 || instr[31:27] == 5'b11000 || instr[31:27] == 5'b11100 ||   // max, minu, maxu
             instr[31:27] == 5'b00011 ||                                                           // sc.w
             (instr[31:27] == 5'b00010 && rs2_addr == 5'd0))) begin                                // lr.w
          ctrl[`CTRL_MEM_RD]    = 1'b1;
          ctrl[`CTRL_REG_WR]    = 1'b1;
          ctrl[`CTRL_ALU_SRC]   = 1'b1;
          ctrl[`CTRL_ALU_OP]    = ALU_ADD;
          ctrl[`CTRL_WB_SEL]    = WB_MEM;
          ctrl[`CTRL_MEM_WIDTH] = MEM_WORD;
          ctrl[`CTRL_MEM_SIGN]  = 1'b1;
        end else
          ctrl[`CTRL_ILLEGAL] = 1'b1;
      end

      OP_IMM: begin
        ctrl[`CTRL_REG_WR]  = 1'b1;
        ctrl[`CTRL_ALU_SRC] = 1'b1;
        ctrl[`CTRL_WB_SEL]  = WB_ALU;
        case (funct3)
          3'b000: ctrl[`CTRL_ALU_OP] = ALU_ADD;
          3'b001: ctrl[`CTRL_ALU_OP] = ALU_SLL;
          3'b010: ctrl[`CTRL_ALU_OP] = ALU_SLT;
          3'b011: ctrl[`CTRL_ALU_OP] = ALU_SLTU;
          3'b100: ctrl[`CTRL_ALU_OP] = ALU_XOR;
          3'b101: ctrl[`CTRL_ALU_OP] = funct7[5] ? ALU_SRA : ALU_SRL;
          3'b110: ctrl[`CTRL_ALU_OP] = ALU_OR;
          3'b111: ctrl[`CTRL_ALU_OP] = ALU_AND;
        endcase
        if (is_zk || is_zb) ctrl[`CTRL_WB_SEL] = WB_DSP;    // the extension result select
      end

      OP_REG: begin
        ctrl[`CTRL_REG_WR] = 1'b1;
        ctrl[`CTRL_WB_SEL] = WB_ALU;
        if (funct7 == 7'b0000001) begin
          // M extension
          ctrl[`CTRL_MULDIV_EN] = 1'b1;
          ctrl[`CTRL_MULDIV_OP] = funct3;
          ctrl[`CTRL_WB_SEL]    = WB_MULDIV;
        end else begin
          case (funct3)
            3'b000: ctrl[`CTRL_ALU_OP] = funct7[5] ? ALU_SUB : ALU_ADD;
            3'b001: ctrl[`CTRL_ALU_OP] = ALU_SLL;
            3'b010: ctrl[`CTRL_ALU_OP] = ALU_SLT;
            3'b011: ctrl[`CTRL_ALU_OP] = ALU_SLTU;
            3'b100: ctrl[`CTRL_ALU_OP] = ALU_XOR;
            3'b101: ctrl[`CTRL_ALU_OP] = funct7[5] ? ALU_SRA : ALU_SRL;
            3'b110: ctrl[`CTRL_ALU_OP] = ALU_OR;
            3'b111: ctrl[`CTRL_ALU_OP] = ALU_AND;
          endcase
          if (is_zk || is_zb || is_zicond) ctrl[`CTRL_WB_SEL] = WB_DSP;  // the extension result select
        end
      end

      OP_SYSTEM: begin
        if (funct3 == 3'b000) begin
          case (instr[31:20])
            12'h000: ctrl[`CTRL_ECALL]   = 1'b1;
            12'h001: ctrl[`CTRL_EBREAK]  = 1'b1;
            12'h302: ctrl[`CTRL_MRET]    = 1'b1;
            // WFI (rd = rs1 = 0) is a hint; the privileged spec allows it to be a NOP, and here it retires as one
            12'h105: if (rd_addr != 5'd0 || rs1_addr != 5'd0) ctrl[`CTRL_ILLEGAL] = 1'b1;
            default: ctrl[`CTRL_ILLEGAL] = 1'b1;
          endcase
        end else begin
          ctrl[`CTRL_CSR_EN]   = 1'b1;
          // A read-only form (CSRRS/CSRRC with rs1 = x0, CSRRSI/CSRRCI with a zero zimm) carries op 2'b00 in
          // bits [1:0]: csr.v then reads the CSR and writes nothing (no write, no write side effect on a counter)
          ctrl[`CTRL_CSR_OP]   = csr_writes ? funct3 : {funct3[2], 2'b00};
          ctrl[`CTRL_ALU_SRC]  = 1'b1;   // CSR write data = rs1 + 0, or zimm for CSRR*I
          ctrl[`CTRL_ALU_OP]   = funct3[2] ? ALU_PASS_B : ALU_ADD;
          ctrl[`CTRL_CSR_ADDR] = instr[31:20];
          ctrl[`CTRL_REG_WR]   = 1'b1;
          ctrl[`CTRL_WB_SEL]   = WB_CSR;
          // Zkr: seed must be accessed with a write. CSRRS/CSRRC with rs1 = x0 and CSRRSI/CSRRCI with a
          // zero immediate are read-only accesses: illegal instruction, and no CSR access happens.
          // The same holds for an unimplemented CSR and for a write to a read-only CSR (csr_illegal above).
          if ((instr[31:20] == 12'h015 && funct3[1] && instr[19:15] == 5'd0) || csr_illegal || funct3 == 3'b100) begin
            ctrl[`CTRL_ILLEGAL] = 1'b1;
            ctrl[`CTRL_CSR_EN]  = 1'b0;
            ctrl[`CTRL_REG_WR]  = 1'b0;
          end
        end
      end

      OP_FENCE: begin
        ctrl[`CTRL_FENCE] = 1'b1;
      end

      // Xbrvdsp accumulator instructions (dsp_unit.v). Updates of acc
      // write no register; acc.rd and acc.rdh write rd from acc.
      OP_CUSTOM0: begin
        if (funct3 == 3'b000 && rd_addr == 5'd0 &&
            (funct7[5:0] == 6'b000000 || funct7[5:0] == 6'b000001 || funct7[5:0] == 6'b000010 ||
             ((funct7 == 7'b0000100 || funct7 == 7'b0000101) && rs2_addr == 5'd0)))
          ;                                           // mac, dmac, msu (+ .lp: funct7 bit 6), acc.set, acc.seth
        else if (((funct3 == 3'b001 || funct3 == 3'b010) && funct7 == 7'b0000000 && rs1_addr == 5'd0) ||
                 (funct3 == 3'b011 && (funct7 == 7'b0000000 || funct7 == 7'b0000001) &&
                  rs1_addr == 5'd0 && rs2_addr == 5'd0) ||
                 (funct3 == 3'b100 && (funct7 == 7'b0000000 || funct7 == 7'b0000001 || funct7 == 7'b0000010 ||
                                       funct7 == 7'b0000011 || funct7 == 7'b0000100))) begin
          ctrl[`CTRL_REG_WR] = 1'b1;                  // acc.rd*, sadd, ssub, radd16, rsub16, pk16
          ctrl[`CTRL_WB_SEL] = WB_DSP;
        end else if (funct3 == 3'b101 && funct7 == 7'b0000001 && rd_addr == 5'd0 && rs2_addr == 5'd0)
          ;                                           // gf.cfg (gf_unit.v)
        else if (funct3 == 3'b101 && (funct7 == 7'b0000000 ||
                                      (funct7 == 7'b0000010 && rs1_addr == 5'd0 && rs2_addr == 5'd0))) begin
          ctrl[`CTRL_REG_WR] = 1'b1;                  // gfmul4, gf.rd
          ctrl[`CTRL_WB_SEL] = WB_DSP;
        end else if (funct3 == 3'b110 && (funct7 == 7'b0000101 || funct7 == 7'b0000110) &&
                     rd_addr == 5'd0 && rs2_addr == 5'd0)
          ;                                           // mq.cfg, mq.zeta (mq_unit.v)
        else if (funct3 == 3'b110 && (funct7[6:3] == 4'b0000 && funct7[2:0] <= 3'b100 || funct7 == 7'b0001001 ||
                                      ((funct7 == 7'b0000111 || funct7 == 7'b0001000) &&
                                       rs1_addr == 5'd0 && rs2_addr == 5'd0))) begin
          ctrl[`CTRL_REG_WR] = 1'b1;                  // mqmul2 .. ctsub2, gsmul2, mq.rd, mq.rdz
          ctrl[`CTRL_WB_SEL] = WB_DSP;
        end else
          ctrl[`CTRL_ILLEGAL] = 1'b1;
      end

      OP_CUSTOM1: begin
        if (funct3 == 3'b000 && (funct7 == 7'b0000000 || funct7 == 7'b0000001 || funct7 == 7'b0000011) &&
            rs2_addr == 5'd0 && rd_addr[4:2] == 3'b000)
          ;                                           // ar.set, ar.cfg, ar.mode
        else if (funct3 == 3'b000 && funct7 == 7'b0000010 && rs2_addr == 5'd0 && rd_addr[4:1] == 4'b0000)
          ;                                           // lp.set, lp.sets
        else if (funct3 == 3'b110 && rd_addr == 5'd0 && instr[31:20] == 12'd0)
          ;                                           // lp.setup
        else if (funct3 == 3'b111 && instr[31:15] == 17'd0 && rd_addr == 5'd0)
          ;                                           // lp.end
        else if ((funct3 == 3'b001 || funct3 == 3'b010 || funct3 == 3'b101) &&
                 rs1_addr == 5'd0 && instr[31:22] == 10'd0) begin
          ctrl[`CTRL_MEM_RD]    = 1'b1;               // lh.a, lw.a, lhu.a
          ctrl[`CTRL_REG_WR]    = 1'b1;
          ctrl[`CTRL_WB_SEL]    = WB_MEM;
          ctrl[`CTRL_MEM_WIDTH] = funct3[1:0];
          ctrl[`CTRL_MEM_SIGN]  = ~funct3[2];
        end else if (funct3 == 3'b011 && rs1_addr == 5'd0 &&
                     (instr[31:23] == 9'd0 || instr[31:20] == 12'd8 || instr[31:20] == 12'd9 ||
                      instr[31:22] == 10'b0000000011)) begin
          ctrl[`CTRL_REG_WR]    = 1'b1;               // ar.rd, ar.rds, ar.rdm, lp.rd
          ctrl[`CTRL_WB_SEL]    = WB_AGU;
        end else
          ctrl[`CTRL_ILLEGAL] = 1'b1;
      end

      default: begin
        ctrl[`CTRL_ILLEGAL] = 1'b1;
      end
    endcase
  end

endmodule
