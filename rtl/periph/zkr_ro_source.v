// ============================================================================
// zkr_ro_source.v — ring-oscillator noise source for the FPGA (select with `define BRV32P_ENTROPY_RO)
// ============================================================================
// N_RO free-running rings of odd length (3, 5, 7, 9, ... inverters, each ring a combinational loop of LUTs),
// XORed together and sampled by the system clock through two flip-flops (metastability) every SAMPLE_DIV
// clocks. The entropy is the oscillators' phase jitter accumulated between samples. NOT SIMULATABLE (the
// loops have no stable value in zero-delay simulation): simulation uses zkr_noise_model.v.
// Honest limits: the rings can lock to each other or to the supply and then give a periodic, low-entropy
// stream; the health tests catch the gross cases (stuck, heavily biased), not a slow pattern.
// The paths from the rings to the sampler are asynchronous by design: constrain them with set_false_path
// and keep the loops (ALLOW_COMBINATORIAL_LOOPS, DONT_TOUCH) in the board constraints. Untested on a board.
module zkr_ro_source #(
  parameter N_RO       = 8,
  parameter SAMPLE_DIV = 64
) (
  input  wire clk,
  input  wire rst_n,
  output reg  raw_bit,
  output reg  raw_valid
);
  wire [N_RO-1:0] ring_out;
  genvar r;
  generate
    for (r = 0; r < N_RO; r = r + 1) begin : g_ring
      localparam LEN = 3 + 2 * r;                       // odd number of inversions
      (* DONT_TOUCH = "true", KEEP = "true", ALLOW_COMBINATORIAL_LOOPS = "true" *) wire [LEN-1:0] w;
      assign w[0] = ~(w[LEN-1] & rst_n);                // the enable (reset low parks the ring high)
      genvar s;
      for (s = 1; s < LEN; s = s + 1) begin : g_inv
        assign w[s] = ~w[s-1];
      end
      assign ring_out[r] = w[LEN-1];
    end
  endgenerate

  (* ASYNC_REG = "true" *) reg s1, s2;
  reg [7:0] div;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      s1 <= 1'b0; s2 <= 1'b0; div <= 8'd0; raw_bit <= 1'b0; raw_valid <= 1'b0;
    end else begin
      s1 <= ^ring_out; s2 <= s1;
      raw_valid <= 1'b0;
      if (div == SAMPLE_DIV - 1) begin
        div <= 8'd0; raw_bit <= s2; raw_valid <= 1'b1;
      end else div <= div + 8'd1;
    end
  end
endmodule
