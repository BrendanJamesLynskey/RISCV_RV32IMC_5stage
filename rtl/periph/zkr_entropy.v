// ============================================================================
// zkr_entropy.v — the entropy source behind the Zkr `seed` CSR (0x015)
// ============================================================================
// Raw bits (a ring-oscillator source on the FPGA, or the behavioural noise model in simulation) pass through
// the health tests (zkr_health.v). Every value read from `seed` is
//   [31:30] OPST   00 BIST   01 WAIT   10 ES16   11 DEAD
//   [29:16] 0
//   [15:0]  entropy bits, only in ES16 (0 in the other states)
// States, as the ratified Zkr specification defines them:
//   BIST  after reset, the first BIST_SAMPLES raw samples go through the health tests; pass -> WAIT/ES16
//   WAIT  not enough entropy collected yet
//   ES16  16 entropy bits are available; reading `seed` consumes them (back to WAIT until 16 more are ready)
//   DEAD  a health test failed, at start-up or later: sticky, only a reset leaves it
// Each of the 16 output bits is the XOR of FOLD raw samples (a fold, not a conditioner: Zkr leaves
// conditioning to software, which must hash several ES16 reads before use). Whether 16 folded bits carry 16
// bits of entropy is a claim about the physical source that only the board measurement can support.
module zkr_entropy #(
  parameter BIST_SAMPLES = 1024,
  parameter FOLD         = 4
) (
  input  wire        clk,
  input  wire        rst_n,
  input  wire        seed_rd,     // a seed read completes this cycle: consume the ES16 value
  output wire [31:0] seed_val,
  output wire        health_fail,   // a health test has failed (held; for the formal proofs and debug)
  output wire        bist_done_o
);
  wire raw_bit, raw_valid;
`ifdef BRV32P_ENTROPY_FORMAL
  (* anyseq *) wire f_bit, f_valid;       // formal proofs: the raw source is completely free
  assign raw_bit = f_bit; assign raw_valid = f_valid;
`elsif BRV32P_ENTROPY_RO
  zkr_ro_source u_src (.clk(clk), .rst_n(rst_n), .raw_bit(raw_bit), .raw_valid(raw_valid));
`else
  zkr_noise_model u_src (.clk(clk), .rst_n(rst_n), .raw_bit(raw_bit), .raw_valid(raw_valid));   // SIMULATION MODEL
`endif

  wire fail_rct, fail_apt;
  zkr_health u_health (.clk(clk), .rst_n(rst_n), .bit_in(raw_bit), .valid(raw_valid),
                       .fail_rct(fail_rct), .fail_apt(fail_apt));

  assign health_fail = fail_rct | fail_apt;
  reg        dead, bist_done, have16;
  assign bist_done_o = bist_done;
  reg [15:0] pool;
  reg [4:0]  nbits;       // folded bits in the pool
  reg [3:0]  fcnt;        // raw samples in the current fold
  reg        facc;
  reg [15:0] bist_cnt;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      dead <= 1'b0; bist_done <= 1'b0; have16 <= 1'b0; pool <= 16'd0; nbits <= 5'd0;
      fcnt <= 4'd0; facc <= 1'b0; bist_cnt <= 16'd0;
    end else begin
      if (fail_rct || fail_apt) dead <= 1'b1;           // sticky: nothing else assigns dead
      if (seed_rd && have16) begin have16 <= 1'b0; pool <= 16'd0; nbits <= 5'd0; end   // the value is gone once read
      if (raw_valid) begin
        if (!bist_done) begin
          bist_cnt <= bist_cnt + 16'd1;
          if (bist_cnt == BIST_SAMPLES - 1) bist_done <= 1'b1;
        end else if (!have16 && !seed_rd) begin
          if (fcnt == FOLD - 1) begin
            fcnt <= 4'd0; facc <= 1'b0;
            pool <= {pool[14:0], facc ^ raw_bit};
            nbits <= nbits + 5'd1;
            if (nbits == 5'd15) have16 <= 1'b1;
          end else begin
            fcnt <= fcnt + 4'd1; facc <= facc ^ raw_bit;
          end
        end
      end
    end
  end

  assign seed_val = dead       ? 32'hC000_0000 :
                    !bist_done ? 32'h0000_0000 :
                    have16     ? {2'b10, 14'd0, pool} : 32'h4000_0000;
endmodule
