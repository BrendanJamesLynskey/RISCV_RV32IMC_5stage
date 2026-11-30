// ============================================================================
// vs_leak_amp.v — leakage amplifier (calibration aid, build option AMP_K of vsensor_top)
//
// Replicates a W-bit bus into K synchronous copies on the same clock edge; each copy
// drives a small dummy load (a two-level XOR network into a sink flip-flop) so that it
// switches real capacitance. The tools would merge the K identical registers: every
// copy is DONT_TOUCH (and so is the load), so K registers x W bits survive; check it in the
// netlist after synthesis (doc/vsensor.md, "amplifier survives" table).
// Use (D9 brief): k = 8 on an unmasked operation is a positive control, and traces to
// disclosure against k should fall about as 1/k^2. Every k > 1 result is an "amplified build";
// headline results are at k = 1. In this self-contained build the bus is a pseudo-random
// 32-bit LFSR that advances while `en` is high; in a core build it is the write-back bus.
// ============================================================================
module vs_leak_amp #(
  parameter W = 32,
  parameter K = 1
)(
  input  wire         clk,
  input  wire [W-1:0] d,
  output wire         sink
);
  wire [K-1:0] ks;
  genvar k;
  generate
    for (k = 0; k < K; k = k + 1) begin : g_copy
      (* DONT_TOUCH = "TRUE" *) reg [W-1:0] c = {W{1'b0}};
      always @(posedge clk) c <= d;
      // dummy load: each output bit XORs the bit with its two neighbours (rotated), then a parity into one flip-flop
      (* DONT_TOUCH = "TRUE" *) wire [W-1:0] x = c ^ {c[W-2:0], c[W-1]} ^ {c[0], c[W-1:1]};
      (* DONT_TOUCH = "TRUE" *) reg r = 1'b0;
      always @(posedge clk) r <= ^x;
      assign ks[k] = r;
    end
  endgenerate
  assign sink = ^ks;
endmodule
