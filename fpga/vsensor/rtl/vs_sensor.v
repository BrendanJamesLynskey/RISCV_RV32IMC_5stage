// ============================================================================
// vs_sensor.v — one delay-line sensor: line, thermometer to count, flags
//
//   taps (clk_cap) -> popcount (pipelined, 3 stages) -> p = taps that carry the
//   NEW level = how far the transition went (0..N). `launch_q` says which level
//   is new, so a transition that did not reach the first tap (p = 0) and one
//   that ran off the end (p = N) are told apart from "all taps equal" noise.
//   Output `count` is registered on clk_cap; the consumer samples it on clk0
//   (the MMCM puts clk_cap 112.5 degrees after clk0: 6.9 ns of margin, see the
//   timing notes). `sat` = 1 when p = 0 or p = N (out of range: move the phase).
// MODEL = 1 uses vs_delay_model.v (simulation); 0 the CARRY4 line.
// ============================================================================
module vs_sensor #(
  parameter N     = 128,
  parameter PRE   = 0,
  parameter MODEL = 0
)(
  input  wire       clk_launch,
  input  wire       clk_cap,
  input  wire [8:0] model_pos,      // simulation only
  input  wire       model_bubble,   // simulation only
  output reg  [7:0] count,
  output reg        sat
);
  wire [N-1:0] taps;
  wire         lq;
  generate
    if (MODEL) begin : g_m
      vs_delay_model #(.N(N), .PRE(PRE)) u_dl (
        .clk_launch(clk_launch), .clk_cap(clk_cap), .pos(model_pos), .bubble(model_bubble),
        .taps(taps), .launch_q(lq));
    end else begin : g_h
      (* DONT_TOUCH = "TRUE" *)
      vs_delay_line #(.N(N), .PRE(PRE)) u_dl (
        .clk_launch(clk_launch), .clk_cap(clk_cap), .taps(taps), .launch_q(lq));
    end
  endgenerate

  // stage 1: popcount of 8-tap groups (4 bits each), stage 2: sum of the groups
  localparam NG = N / 8;
  reg [4*NG-1:0] g_cnt;
  reg            lq1;
  reg [4*NG-1:0] gtmp;
  reg [3:0]      t;
  integer gi, bi;
  always @(posedge clk_cap) begin
    for (gi = 0; gi < NG; gi = gi + 1) begin
      t = 4'd0;
      for (bi = 0; bi < 8; bi = bi + 1) t = t + {3'b0, taps[gi*8 + bi]};
      gtmp[4*gi +: 4] = t;
    end
    g_cnt <= gtmp;
    lq1   <= lq;
  end
  reg [8:0] ones;
  reg       lq2;
  reg [8:0] s;
  integer si;
  always @(posedge clk_cap) begin
    s = 9'd0;
    for (si = 0; si < NG; si = si + 1) s = s + {5'b0, g_cnt[4*si +: 4]};
    ones <= s;
    lq2  <= lq1;
  end
  // stage 3: taps at the new level
  wire [8:0] p = lq2 ? ones : (N[8:0] - ones);
  always @(posedge clk_cap) begin
    count <= p[7:0];                // N <= 255 fits 8 bits (N = 128: p = 128 is 8'h80)
    sat   <= (p == 9'd0) || (p == N[8:0]);
  end
endmodule
