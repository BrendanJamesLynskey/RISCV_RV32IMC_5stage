// ============================================================================
// zkr_noise_model.v — BEHAVIOURAL NOISE MODEL, FOR SIMULATION ONLY. NOT A REAL ENTROPY SOURCE.
// ============================================================================
// Ring oscillators cannot be simulated faithfully (their jitter is analogue), so simulation uses this
// stand-in: a 32-bit xorshift PRNG thresholded to a biased coin (P(1) = BIAS/256), one raw sample per
// SAMPLE_DIV clocks. It is deterministic and has no entropy at all; it exists to drive the CSR, the OPST
// state machine and the health tests. Simulation fault injection: +zkr_stuck_at=N makes every raw sample
// from sample number N on equal to 1 (a source that has died).
// FAIL-SAFE IN SYNTHESIS: if a hardware build picks this model (no `define BRV32P_ENTROPY_RO), every raw sample
// is 1, so the repetition-count test trips during BIST and `seed` reads DEAD. A build can never hand out this
// deterministic sequence as entropy.
module zkr_noise_model #(
  parameter SAMPLE_DIV = 4,
  parameter BIAS       = 140    // P(1) = 140/256 = 0.547: slightly biased, like a real source
) (
  input  wire clk,
  input  wire rst_n,
  output reg  raw_bit,
  output reg  raw_valid
);
  reg [31:0] x;
  reg [7:0]  div;
  integer    n_samples;
  integer    stuck_at;
  initial begin
    stuck_at = -1;
`ifndef SYNTHESIS
    if (!$value$plusargs("zkr_stuck_at=%d", stuck_at)) stuck_at = -1;
`endif
  end

  wire [31:0] x1 = x ^ (x << 13);
  wire [31:0] x2 = x1 ^ (x1 >> 17);
  wire [31:0] x3 = x2 ^ (x2 << 5);

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      x <= 32'h2545F491; div <= 8'd0; raw_bit <= 1'b0; raw_valid <= 1'b0; n_samples <= 0;
    end else begin
      raw_valid <= 1'b0;
      x <= x3;                       // free-running, like the oscillators
      if (div == SAMPLE_DIV - 1) begin
        div <= 8'd0;
        raw_valid <= 1'b1;
        n_samples <= n_samples + 1;
`ifdef SYNTHESIS
        raw_bit <= 1'b1;               // fail-safe: a stuck source, so the health tests force DEAD
`else
        raw_bit <= (stuck_at >= 0 && n_samples >= stuck_at) ? 1'b1 : (x3[15:8] < BIAS);
`endif
      end else begin
        div <= div + 8'd1;
      end
    end
  end
endmodule
