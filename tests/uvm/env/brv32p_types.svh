// ============================================================================
// brv32p_types.svh - shared types: instruction classes, hazards, the decoder used by the scoreboard and coverage
// ============================================================================
typedef enum int {
  IC_ALU, IC_SHIFT, IC_MUL, IC_DIV, IC_LOAD, IC_STORE, IC_BR_T, IC_BR_N, IC_JAL, IC_JALR,
  IC_CSR, IC_MRET, IC_TRAP, IC_FENCE
} iclass_e;

typedef enum int { HZ_NONE, HZ_RAW1, HZ_RAW2, HZ_LOADUSE, HZ_MULUSE, HZ_CSRUSE } hazard_e;

typedef enum int { CAUSE_TIMER, CAUSE_EXT } icause_e;

// What an instruction does, from its encoding alone (a branch is split into taken and not taken by the caller).
// A compressed instruction is classified from its 16-bit form.
function automatic iclass_e classify(logic [31:0] insn, bit is_branch_taken, bit trapped);
  logic [6:0] op;
  logic [2:0] f3;
  logic [6:0] f7;
  if (trapped) return IC_TRAP;
  if (insn[1:0] != 2'b11) begin                     // compressed
    logic [2:0] f = insn[15:13];
    case (insn[1:0])
      2'b00: return (f == 3'b010) ? IC_LOAD : IC_STORE;                 // c.lw / c.sw (c.addi4spn is not emitted)
      2'b01: begin
        case (f)
          3'b001, 3'b101: return IC_JAL;                                // c.jal, c.j
          3'b110, 3'b111: return is_branch_taken ? IC_BR_T : IC_BR_N;   // c.beqz, c.bnez
          3'b100: return (insn[11:10] <= 2'b01) ? IC_SHIFT : IC_ALU;    // c.srli/srai; c.andi, c.sub/xor/or/and
          default: return IC_ALU;                                       // c.addi, c.li, c.lui/addi16sp
        endcase
      end
      default: begin
        case (f)
          3'b000: return IC_SHIFT;                                      // c.slli
          3'b010: return IC_LOAD;                                       // c.lwsp
          3'b110: return IC_STORE;                                      // c.swsp
          3'b100: begin
            if (insn[12] == 1'b0) return (insn[6:2] == 5'b0) ? IC_JALR : IC_ALU;   // c.jr / c.mv
            else if (insn[11:2] == 10'b0) return IC_TRAP;                          // c.ebreak
            else return (insn[6:2] == 5'b0) ? IC_JALR : IC_ALU;                    // c.jalr / c.add
          end
          default: return IC_ALU;
        endcase
      end
    endcase
  end
  op = insn[6:0]; f3 = insn[14:12]; f7 = insn[31:25];
  case (op)
    7'b0110111, 7'b0010111: return IC_ALU;                              // lui, auipc
    7'b1101111: return IC_JAL;
    7'b1100111: return IC_JALR;
    7'b1100011: return is_branch_taken ? IC_BR_T : IC_BR_N;
    7'b0000011: return IC_LOAD;
    7'b0100011: return IC_STORE;
    7'b0010011: return (f3 == 3'b001 || f3 == 3'b101) ? IC_SHIFT : IC_ALU;
    7'b0110011: begin
      if (f7 == 7'b0000001) return f3[2] ? IC_DIV : IC_MUL;
      return (f3 == 3'b001 || f3 == 3'b101) ? IC_SHIFT : IC_ALU;
    end
    7'b0001111: return IC_FENCE;
    7'b1110011: begin
      if (f3 == 3'b000) return (insn == 32'h30200073) ? IC_MRET : IC_TRAP;
      return IC_CSR;
    end
    default: return IC_ALU;
  endcase
endfunction

function automatic string iclass_name(iclass_e c);
  return c.name();
endfunction
