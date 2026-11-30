// ============================================================================
// vs_loadseq.v — load-step sequencer: current level, pulse frequency, duty cycle
//
// A square wave with period `period` clk cycles, `duty` of them high, switches the
// load between `hi` groups (wave high) and `lo` groups (wave low). One burst is
// `nper` periods (0 = run until stopped). After each burst, if sweep_count is
// non-zero, one sweep step is applied and the next burst starts:
//   sweep 1: hi += step groups     (current level sweep, in group steps)
//   sweep 2: period += step cycles (pulse-frequency sweep; duty is kept unless it no longer fits)
//   sweep 3: duty += step cycles   (duty-cycle sweep)
// Every wave edge is also the STEP output (step_q, one clk after the wave
// register) and a pulse on step_rise/step_fall (for the capture trigger).
// Minimum period 8 clocks and minimum high time 5 clocks (shorter values are raised to these).
// Safety: hi and lo are clamped to SAFE_GROUPS (the largest group count the power
// report allows, a build parameter), the load only runs while `allow` is high
// (the interlock switch), and a reset or `allow` low stops it at once.
// Timing of the three views of one edge (measured in simulation, tb_vsensor.v):
//   wave register  t0
//   group enables  t0           (same register stage)
//   STEP pin       t0 + 1 clk   (the pin's own output register)
// ============================================================================
module vs_loadseq #(
  parameter G           = 16,
  parameter SAFE_GROUPS = 16
)(
  input  wire         clk,
  input  wire         rst_n,
  input  wire         allow,
  input  wire         start,
  input  wire         stop,
  input  wire [7:0]   hi_cfg,
  input  wire [7:0]   lo_cfg,
  input  wire [31:0]  period_cfg,
  input  wire [31:0]  duty_cfg,
  input  wire [31:0]  nper_cfg,
  input  wire [1:0]   sweep_mode,
  input  wire [31:0]  sweep_step,
  input  wire [31:0]  sweep_count,
  output reg  [G-1:0] grp_en,
  output reg          wave,
  output wire         running,
  output reg          sweeping,
  output reg  [7:0]   hi_cur,
  output reg  [31:0]  period_cur,
  output reg  [31:0]  duty_cur,
  output reg          step_rise,
  output reg          step_fall,
  output reg  [31:0]  bursts_done
);
  reg         run;
  reg [31:0]  pc;           // position in the period
  reg [31:0]  np;           // periods done in this burst
  reg [31:0]  sw_left;
  reg [7:0]   lo_cur;
  assign running = run;

  function [G-1:0] therm(input [7:0] n);
    integer j;
    begin
      therm = {G{1'b0}};
      for (j = 0; j < G; j = j + 1) if (j < n) therm[j] = 1'b1;
    end
  endfunction
  function [7:0] clampg(input [7:0] n);
    clampg = (n > SAFE_GROUPS) ? SAFE_GROUPS : n;
  endfunction

  // Derived values, registered every clock (they settle within 4 cycles of a change; a sweep changes them once per
  // burst, so the comparisons below ignore the first 4 positions of a period, and period >= 8, duty >= 5 clocks):
  reg [31:0] p_eff, d_eff, p_m1, d_m1;
  reg        burst_end;
  always @(posedge clk) begin
    p_eff <= (period_cur < 32'd8) ? 32'd8 : period_cur;
    d_eff <= (duty_cur < 32'd5) ? 32'd5 : ((duty_cur >= p_eff) ? (p_eff - 32'd1) : duty_cur);
    p_m1  <= p_eff - 32'd1;
    d_m1  <= d_eff - 32'd1;
    burst_end <= (nper_cfg != 32'd0) && (np + 32'd1 >= nper_cfg);
  end
  wire        last_cycle = (pc == p_m1) && (pc >= 32'd7);
  wire        fall_now   = (pc == d_m1) && (pc >= 32'd4);

  always @(posedge clk) begin
    step_rise <= 1'b0; step_fall <= 1'b0;
    if (!rst_n || !allow || stop) begin
      run <= 1'b0; wave <= 1'b0; grp_en <= {G{1'b0}}; pc <= 32'd0; np <= 32'd0; sweeping <= 1'b0;
      if (!rst_n) begin hi_cur <= 8'd0; period_cur <= 32'd1000; duty_cur <= 32'd500; lo_cur <= 8'd0; sw_left <= 32'd0; bursts_done <= 32'd0; end
      if (wave && rst_n) step_fall <= 1'b1;
    end else if (!run) begin
      if (start) begin
        run <= 1'b1; pc <= 32'd0; np <= 32'd0; sweeping <= (sweep_mode != 2'd0) && (sweep_count != 32'd0);
        hi_cur <= clampg(hi_cfg); lo_cur <= clampg(lo_cfg);
        period_cur <= period_cfg; duty_cur <= duty_cfg; sw_left <= sweep_count; bursts_done <= 32'd0;
        wave <= 1'b1; grp_en <= therm(clampg(hi_cfg)); step_rise <= 1'b1;   // starts high
      end
    end else begin
      // advance one cycle
      if (last_cycle) begin
        pc <= 32'd0;
        if (burst_end) begin
          // burst done
          np <= 32'd0; bursts_done <= bursts_done + 32'd1;
          if (sw_left != 32'd0) begin
            sw_left <= sw_left - 32'd1;
            case (sweep_mode)
              2'd1: hi_cur <= clampg(hi_cur + sweep_step[7:0]);
              2'd2: period_cur <= period_cur + sweep_step;
              2'd3: duty_cur <= duty_cur + sweep_step;
              default: ;
            endcase
            wave <= 1'b1; grp_en <= therm((sweep_mode == 2'd1) ? clampg(hi_cur + sweep_step[7:0]) : hi_cur);
            if (!wave) step_rise <= 1'b1;
          end else begin
            run <= 1'b0; sweeping <= 1'b0;
            wave <= 1'b0; grp_en <= {G{1'b0}}; if (wave) step_fall <= 1'b1;
          end
        end else begin
          np <= np + 32'd1;
          wave <= 1'b1; grp_en <= therm(hi_cur); if (!wave) step_rise <= 1'b1;
        end
      end else begin
        pc <= pc + 32'd1;
        if (wave && fall_now) begin wave <= 1'b0; grp_en <= therm(lo_cur); step_fall <= 1'b1; end
      end
    end
  end
endmodule
