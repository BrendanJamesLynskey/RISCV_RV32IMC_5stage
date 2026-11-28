// cic_decim.v - 4th-order CIC decimator for a 1-bit PDM stream.
//
// Input bit b -> x = b ? +1 : -1. N = 4 integrators at the PDM rate, a
// decimation by R, then N combs (differential delay 1) at the output rate.
// All arithmetic is modulo 2^W (Hogenauer), W = 1 + N*log2(R) = 25 for
// R = 64. The DC gain is R^N = 2^24, so the output is 25 bits signed;
// out = sat16(y >>> 9) (arithmetic shift) so that +-full scale maps to
// +-32767 (+2^24 itself saturates to 32767).
// The result is the same as fpga/audio/model/cic_model.py, bit for bit.
//
// A sample appears on `out` with out_valid high for one clk, once per R
// input strobes.
module cic_decim #(
  parameter R = 64,
  parameter LOGR = 6,
  parameter W = 25
) (
  input  wire               clk,
  input  wire               rst_n,
  input  wire               in_valid,
  input  wire               in_bit,
  output reg  signed [15:0] out,
  output reg                out_valid
);
  reg signed [W-1:0] i1, i2, i3, i4;
  reg signed [W-1:0] c1, c2, c3, c4;       // comb delays
  reg [LOGR-1:0]     cnt;

  wire signed [W-1:0] x = in_bit ? 1 : -1;
  // the integrators update in the same strobe as the sampling: the comb input is the
  // value after this strobe's integration (model: integrate, then sample every R-th)
  wire signed [W-1:0] n1 = i1 + x;
  wire signed [W-1:0] n2 = i2 + n1;
  wire signed [W-1:0] n3 = i3 + n2;
  wire signed [W-1:0] n4 = i4 + n3;
  wire signed [W-1:0] e1 = n4 - c1;
  wire signed [W-1:0] e2 = e1 - c2;
  wire signed [W-1:0] e3 = e2 - c3;
  wire signed [W-1:0] e4 = e3 - c4;
  wire signed [W-1:0] es = e4 >>> (W - 16);

  always @(posedge clk) begin
    if (!rst_n) begin
      i1 <= 0; i2 <= 0; i3 <= 0; i4 <= 0;
      c1 <= 0; c2 <= 0; c3 <= 0; c4 <= 0;
      cnt <= 0; out <= 0; out_valid <= 1'b0;
    end else begin
      out_valid <= 1'b0;
      if (in_valid) begin
        i1 <= n1; i2 <= n2; i3 <= n3; i4 <= n4;
        cnt <= cnt + 1'b1;
        if (cnt == R - 1) begin
          cnt <= 0;
          c1 <= n4; c2 <= e1; c3 <= e2; c4 <= e3;
          out <= (es > 32767) ? 16'sd32767 : (es < -32768) ? -16'sd32768 : es[15:0];
          out_valid <= 1'b1;
        end
      end
    end
  end
endmodule
