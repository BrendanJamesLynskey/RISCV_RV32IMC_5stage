// ============================================================================
// vs_stream.v — free-running averaging of the three sensor counts, for slow
// calibration and for the noise floor
//
// Every clk cycle one count per sensor arrives (100 MS/s). Over a window of 2^WIN
// samples this block accumulates, per sensor: the sum, the sum of squares, the
// minimum and the maximum. From these the host gets the mean (sum / n), the
// variance (sumsq / n - mean^2; the noise floor, REQ-VS-2) and the range. At the
// end of a window `snap` pulses and `snap_vec` holds the 50-byte frame payload
// (little endian, first byte lowest):
//   seq u32 | win_log2 u8 | flags u8 | vccint u16 | temp u16 | ro u32 |
//   for sensor 0 (near), 1 (other region), 2 (far): sum u32, sumsq u48, min u8, max u8
// flags: bit0..2 a sensor out of range (p = 0 or N) in the window; bit3 load wave high at the end.
// Largest window 2^20: sum <= 2^20 x 255 < 2^28; sumsq <= 2^20 x 255^2 < 2^36.
// ============================================================================
module vs_stream (
  input  wire         clk,
  input  wire         rst_n,
  input  wire [4:0]   win_log2,
  input  wire [7:0]   c0, c1, c2,
  input  wire [2:0]   sat,
  input  wire         wave,
  input  wire [15:0]  vccint,
  input  wire [15:0]  temp,
  input  wire [31:0]  ro,
  output reg          snap,
  output reg  [399:0] snap_vec
);
  reg [31:0] wcnt;
  reg [31:0] seq;
  reg [31:0] sum0, sum1, sum2;
  reg [47:0] sq0, sq1, sq2;
  reg [7:0]  mn0, mn1, mn2, mx0, mx1, mx2;
  reg [2:0]  satacc;
  wire [4:0] wl = (win_log2 > 5'd20) ? 5'd20 : win_log2;
  wire last = (wcnt == ((32'd1 << wl) - 32'd1));
  wire [15:0] s0 = c0 * c0;
  wire [15:0] s1 = c1 * c1;
  wire [15:0] s2 = c2 * c2;

  wire [31:0] n_sum0 = sum0 + {24'd0, c0};
  wire [31:0] n_sum1 = sum1 + {24'd0, c1};
  wire [31:0] n_sum2 = sum2 + {24'd0, c2};
  wire [47:0] n_sq0 = sq0 + {32'd0, s0};
  wire [47:0] n_sq1 = sq1 + {32'd0, s1};
  wire [47:0] n_sq2 = sq2 + {32'd0, s2};
  wire [7:0]  n_mn0 = (c0 < mn0) ? c0 : mn0;
  wire [7:0]  n_mn1 = (c1 < mn1) ? c1 : mn1;
  wire [7:0]  n_mn2 = (c2 < mn2) ? c2 : mn2;
  wire [7:0]  n_mx0 = (c0 > mx0) ? c0 : mx0;
  wire [7:0]  n_mx1 = (c1 > mx1) ? c1 : mx1;
  wire [7:0]  n_mx2 = (c2 > mx2) ? c2 : mx2;
  wire [2:0]  n_sat = satacc | sat;

  always @(posedge clk) begin
    snap <= 1'b0;
    if (!rst_n) begin
      wcnt <= 32'd0; seq <= 32'd0; sum0 <= 0; sum1 <= 0; sum2 <= 0; sq0 <= 0; sq1 <= 0; sq2 <= 0;
      mn0 <= 8'hFF; mn1 <= 8'hFF; mn2 <= 8'hFF; mx0 <= 8'h00; mx1 <= 8'h00; mx2 <= 8'h00; satacc <= 3'd0;
      snap_vec <= 400'd0;
    end else if (last) begin
      wcnt <= 32'd0; seq <= seq + 32'd1;
      snap_vec <= { n_mx2, n_mn2, n_sq2, n_sum2, n_mx1, n_mn1, n_sq1, n_sum1, n_mx0, n_mn0, n_sq0, n_sum0,
                    ro, temp, vccint, {4'd0, wave, n_sat}, {3'd0, wl}, seq };
      sum0 <= 0; sum1 <= 0; sum2 <= 0; sq0 <= 0; sq1 <= 0; sq2 <= 0;
      mn0 <= 8'hFF; mn1 <= 8'hFF; mn2 <= 8'hFF; mx0 <= 8'h00; mx1 <= 8'h00; mx2 <= 8'h00; satacc <= 3'd0;
      snap <= 1'b1;
    end else begin
      wcnt <= wcnt + 32'd1;
      sum0 <= n_sum0; sum1 <= n_sum1; sum2 <= n_sum2; sq0 <= n_sq0; sq1 <= n_sq1; sq2 <= n_sq2;
      mn0 <= n_mn0; mn1 <= n_mn1; mn2 <= n_mn2; mx0 <= n_mx0; mx1 <= n_mx1; mx2 <= n_mx2; satacc <= n_sat;
    end
  end
endmodule
