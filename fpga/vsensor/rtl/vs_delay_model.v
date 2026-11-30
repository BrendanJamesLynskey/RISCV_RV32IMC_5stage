// ============================================================================
// vs_delay_model.v — BEHAVIOURAL MODEL of the delay line, for simulation only
//
// Not the silicon. The testbench supplies `pos`, the number of taps the
// transition has travelled when clk_cap samples (a function the testbench
// defines of the supply voltage it is imitating; the numbers in the testbench
// are illustrative, not measured). The ports match vs_delay_line.v so the
// readout, buffer and UART path above it is the same RTL in both.
// `bubble` flips one tap just ahead of the transition (a real chain shows such
// bubbles); the popcount in vs_sensor.v is meant to tolerate them.
// ============================================================================
module vs_delay_model #(
  parameter N   = 128,
  parameter PRE = 0
)(
  input  wire         clk_launch,
  input  wire         clk_cap,
  input  wire [8:0]   pos,        // model only: taps travelled, 0..N
  input  wire         bubble,     // model only
  output wire [N-1:0] taps,
  output wire         launch_q
);
  reg launch = 1'b0;
  always @(posedge clk_launch) launch <= ~launch;
  reg [N-1:0] tap_q = {N{1'b0}};
  reg         lq = 1'b0;
  integer k;
  always @(posedge clk_cap) begin
    for (k = 0; k < N; k = k + 1)
      tap_q[k] <= (k < pos) ? launch : ~launch;
    if (bubble && pos < N - 2) tap_q[pos + 1] <= launch;   // one tap ahead of the front reads "new"
    lq <= launch;
  end
  assign taps = tap_q;
  assign launch_q = lq;
endmodule
