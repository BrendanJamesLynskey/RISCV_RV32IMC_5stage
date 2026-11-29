// ============================================================================
// dash_core.v — the dashboard's numbers, in the core's clock domain
//
// Every 2^LOG2 core clock cycles the counters (minstret and the ten cause counters, mhpmcounter3..16, see
// perf_events.v) are read, the change since the last time is taken, and the results are held still for the
// pixel clock to copy:
//   - the CPI stack: seg[0] = retired cycles, seg[1..10] = lost cycles by cause, each in pixels out of 1024
//     (the interval is a power of two, so cycles-to-pixels is a shift, with no divider);
//   - four figures in permille: IPC, mispredicted share of retired branches, I-cache stalls and D-cache
//     stalls per 1000 retired instructions (one serial divider, three jobs).
// `upd` toggles when a new set is ready; the values do not change again for the next 2^LOG2 cycles, so the
// pixel domain can copy them after seeing the toggle (a 2-flip-flop synchroniser) without a handshake back.
// ============================================================================
module dash_core #(
  parameter LOG2 = 22
)(
  input  wire         clk,
  input  wire         rst_n,
  input  wire [479:0] perf_cnt,      // [k*32 +: 32]: k = 0 minstret, k = 1..14 events 1..14
  output reg  [131:0] seg_flat,      // 12 x 11 bits: segment s at [s*11 +: 11], s = 0 retired, 1..10 causes
  output reg  [9:0]   ipc_pm, mp_pm, ic_pm, dc_pm,
  output reg          upd
);
  reg [LOG2-1:0] tick;
  reg [479:0]    prev, d;
  reg [3:0]      state;      // 0 idle, 1..3 divide jobs
  reg [5:0]      step;
  reg [63:0]     rem_q;      // restoring divider: {remainder, quotient}
  reg [31:0]     den;
  integer k;

  wire [63:0] sh   = {rem_q[62:0], 1'b0};
  wire [31:0] sh_r = sh[63:32];
  wire wrap = (tick == {LOG2{1'b1}});

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      tick <= 0; prev <= 480'd0; d <= 480'd0; state <= 0; step <= 0; upd <= 1'b0;
      seg_flat <= 132'd0; ipc_pm <= 0; mp_pm <= 0; ic_pm <= 0; dc_pm <= 0; rem_q <= 0; den <= 0;
    end else begin
      tick <= tick + 1'b1;
      if (wrap && state == 0) begin
        for (k = 0; k < 15; k = k + 1) begin
          d[k*32 +: 32]    <= perf_cnt[k*32 +: 32] - prev[k*32 +: 32];
          prev[k*32 +: 32] <= perf_cnt[k*32 +: 32];
        end
        state <= 4'd8;    // one cycle for d to settle, then the pixel conversions
      end else case (state)
        4'd8: begin
          for (k = 0; k < 11; k = k + 1)
            seg_flat[k*11 +: 11] <= (d[k*32 +: 32] >> (LOG2-10)) > 32'd1024 ? 11'd1024 : (d[k*32 +: 32] >> (LOG2-10));
          seg_flat[11*11 +: 11] <= 11'd0;
          ipc_pm <= ((d[31:0] * 32'd1000) >> LOG2) > 32'd1000 ? 10'd1000 : ((d[31:0] * 32'd1000) >> LOG2);
          // job 1: mispredicted / branches
          rem_q <= {32'd0, d[12*32 +: 32] * 32'd1000}; den <= d[11*32 +: 32]; step <= 0; state <= 4'd1;
        end
        4'd1, 4'd2, 4'd3: begin
          if (step < 32) begin
            // one restoring-division step: shift, subtract if it fits
            if (sh_r >= den && den != 0) rem_q <= {sh_r - den, sh[31:1], 1'b1};
            else                         rem_q <= sh;
            step <= step + 1'b1;
          end else begin
            case (state)
              4'd1: begin
                mp_pm <= (den == 0) ? 10'd0 : (rem_q[31:0] > 32'd1000 ? 10'd1000 : rem_q[9:0]);
                rem_q <= {32'd0, d[13*32 +: 32] * 32'd1000}; den <= d[31:0]; step <= 0; state <= 4'd2;
              end
              4'd2: begin
                ic_pm <= (den == 0) ? 10'd0 : (rem_q[31:0] > 32'd1023 ? 10'd1023 : rem_q[9:0]);
                rem_q <= {32'd0, d[14*32 +: 32] * 32'd1000}; den <= d[31:0]; step <= 0; state <= 4'd3;
              end
              default: begin
                dc_pm <= (den == 0) ? 10'd0 : (rem_q[31:0] > 32'd1023 ? 10'd1023 : rem_q[9:0]);
                upd <= ~upd; state <= 0;
              end
            endcase
          end
        end
        default: ;
      endcase
    end
  end
endmodule
