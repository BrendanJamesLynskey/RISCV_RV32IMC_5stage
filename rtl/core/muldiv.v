// ============================================================================
// muldiv.v — Divide Unit (RV32M Extension)
// ============================================================================
// Iterative restoring divide (32 steps, plus a done cycle). The multiplies
// are not done here: they run in MEM (brv32p_core.v), off the forwarding path. Stalls the pipeline via 'busy' during the division. The done state
// holds its result while 'hold' (a pipeline stall) keeps the instruction in EX.
// Operands are captured when a division starts, because forwarded operand
// values are not stable while EX waits.
// ============================================================================

module muldiv (
  input  wire        clk,
  input  wire        rst_n,

  input  wire        start,
  input  wire        hold,       // pipeline stalled: keep a finished result
  input  wire        kill,       // instruction in EX flushed: abandon a division
  input  wire [2:0]  op,
  input  wire [31:0] a,          // rs1
  input  wire [31:0] b,          // rs2
  output reg  [31:0] result,
  output reg         busy,
  output reg         valid       // Result ready this cycle
);

  `include "brv32p_defs.vh"

  // ── Divide (iterative, 33 cycles) ────────────────────────────────────
  reg        div_active;
  reg [5:0]  div_count;
  reg        div_signed_r;
  reg        div_rem;
  reg        negate_result;
  reg        negate_remainder;
  reg [31:0] dividend;
  reg [31:0] divisor_reg;
  reg [63:0] div_acc;    // {remainder, quotient} shift register

  reg [31:0] div_result;
  wire       div_done;

`ifdef RISCV_FORMAL_ALTOPS
  // Formal builds: a two-cycle stand-in for the division, with the
  // arithmetic replaced as in riscv-formal's specs (see mul_result in the core)
  localparam [5:0] DIV_LAST = 6'd2;
  reg [31:0] alt_a, alt_b;
`else
  localparam [5:0] DIV_LAST = 6'd32;
`endif
  assign div_done = div_active && (div_count == DIV_LAST);

  // Operand magnitudes, and one restoring step on the current accumulator
  wire [31:0] abs_a  = a[31] ? (~a + 1'b1) : a;
  wire [31:0] abs_b  = b[31] ? (~b + 1'b1) : b;
  wire [32:0] rem_sh = {div_acc[63:32], div_acc[31]};   // remainder shifted, next dividend bit in
  wire [32:0] trial  = rem_sh - {1'b0, divisor_reg};

  wire is_div_op = (op == MD_DIV || op == MD_DIVU || op == MD_REM || op == MD_REMU);
  wire div_start = start && !div_active && is_div_op;

  // Control: whether a division is running, and how far it has got. Only
  // this depends on 'kill'.
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      div_active <= 1'b0;
      div_count  <= 6'd0;
    end else if (kill) begin
      div_active <= 1'b0;
    end else if (div_start) begin
      div_active <= 1'b1;
      div_count  <= 6'd0;
    end else if (div_active) begin
      if (div_count < DIV_LAST)
        div_count <= div_count + 1'b1;
      else if (!hold)
        div_active <= 1'b0;       // result taken by the pipeline
    end
  end

  // Data: operands captured when a division starts, then one step per cycle.
  // Not gated by 'kill' (a killed division leaves div_active low, so what
  // these hold no longer matters). Keeping the flush out of their enables
  // takes the branch-resolution path off ~140 registers.
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      div_acc          <= 64'd0;
      divisor_reg      <= 32'd0;
      dividend         <= 32'd0;
      div_signed_r     <= 1'b0;
      div_rem          <= 1'b0;
      negate_result    <= 1'b0;
      negate_remainder <= 1'b0;
    end else if (div_start) begin
      dividend     <= a;        // for the remainder of a division by zero
      div_signed_r <= (op == MD_DIV) || (op == MD_REM);
      div_rem      <= (op == MD_REM) || (op == MD_REMU);

      // Handle signs for signed division
      if ((op == MD_DIV) || (op == MD_REM)) begin
        div_acc     <= {32'd0, abs_a};
        divisor_reg <= abs_b;
        negate_result    <= a[31] ^ b[31];
        negate_remainder <= a[31];
      end else begin
        div_acc     <= {32'd0, a};
        divisor_reg <= b;
        negate_result    <= 1'b0;
        negate_remainder <= 1'b0;
      end
    end else if (div_active && div_count < DIV_LAST) begin
      // Restoring division step. div_acc = {remainder, dividend/quotient}:
      // shift the next dividend bit into the remainder, then try to
      // subtract the divisor (33 bits, so a remainder >= 2^31 is safe)
      if (!trial[32])
        div_acc <= {trial[31:0], div_acc[30:0], 1'b1};
      else
        div_acc <= {rem_sh[31:0], div_acc[30:0], 1'b0};
    end
  end

`ifdef RISCV_FORMAL_ALTOPS
  always @(posedge clk)
    if (div_start) begin
      alt_a <= a;
      alt_b <= b;
    end
  always @(*) begin
    case ({div_rem, div_signed_r})
      2'b01:   div_result = (alt_a - alt_b) ^ 32'h7f8529ec;   // div
      2'b00:   div_result = (alt_a - alt_b) ^ 32'h10e8fd70;   // divu
      2'b11:   div_result = (alt_a - alt_b) ^ 32'h8da68fa5;   // rem
      default: div_result = (alt_a - alt_b) ^ 32'h3138d0e1;   // remu
    endcase
  end
`else
  // Division result select
  always @(*) begin
    if (div_rem) begin
      div_result = negate_remainder ? (~div_acc[63:32] + 1) : div_acc[63:32];
    end else begin
      div_result = negate_result ? (~div_acc[31:0] + 1) : div_acc[31:0];
    end
    // Division by zero
    if (divisor_reg == 32'd0) begin
      if (div_rem)
        div_result = dividend;
      else
        div_result = 32'hFFFF_FFFF;
    end
  end
`endif

  // ── Output MUX ────────────────────────────────────────────────────────
  always @(*) begin
    valid  = 1'b0;
    // Busy from the cycle a division starts, so the instruction stays in EX
    busy   = div_start || (div_active && !div_done);
    result = 32'b0;

    if (div_done) begin
      valid  = 1'b1;
      result = div_result;
    end
  end

endmodule
