// ============================================================================
// vsensor_top.v — on-die supply sensor and load-step bench on the Nexys A7-100T (brief D9-pre)
//
//   three CARRY4 delay-line sensors (near the load, in the next clock region, far)
//     -> counts (clk_cap) -> clk0 -> triggered BRAM capture + free-running window statistics
//   ring-oscillator counter (slow cross-check), XADC VCCINT and die temperature
//   load generator: G groups of toggling flip-flops and LUTs, square-wave switched
//   UART frame engine (vs_ctrl.v) for control and read-out; STEP and TRIG pins to the Pmod JD
//
// Not the BRV32P core: this top is self-contained. A later build (phase 4) instantiates
// the sensors beside the core; vs_sensor, vs_capture, vs_stream and vs_ctrl are written to be reused.
// Pins: STEP = JD3 (G1), TRIG = JD1 (H4), both from IOB flip-flops (rp_instrument_interface_target_side.md).
// SW0 is the load interlock (the load runs only while it is up); BTNC is a manual soft trigger.
// MODEL = 1 replaces the delay line, ring, MMCM and XADC with behavioural models (simulation only).
// ============================================================================
`timescale 1ns/1ps
module vsensor_top #(
  parameter MODEL        = 0,
  parameter G            = 32,
  parameter SAFE_GROUPS  = 16,       // hard cap on groups: half the groups for the first board visit (power allows all 32, doc/vsensor.md)
  parameter LEV          = 3,        // 125 flip-flops per group (4: 625)
  parameter N            = 128,      // taps per delay line
  parameter PRE          = 0,
  parameter CLKS_PER_BIT = 109,      // 917 kbaud at 100 MHz; 868 gives 115200
  parameter INTERLOCK    = 1,
  parameter AW           = 12,
  parameter AMP_K        = 0         // leakage amplifier copies (0 = none; 1, 2, 4, 8): vs_leak_amp.v
)(
  input  wire        CLK100MHZ,
  input  wire        CPU_RESETN,
  input  wire        SW0,
  input  wire        BTNC,
  output wire [15:0] LED,
  input  wire        UART_TXD_IN,
  output wire        UART_RXD_OUT,
  output wire        TRIG,
  output wire        STEP,
  // simulation only (tie off in hardware; the constraints leave them unplaced because MODEL = 0 drops them)
  input  wire [8:0]  m_pos0, m_pos1, m_pos2,
  input  wire        m_bubble,
  input  wire        m_roclk,
  input  wire [15:0] m_vccint, m_temp
);
  wire clk, clk_cap, locked, rst_n;
  wire ps_inc, ps_dec, ps_busy;
  wire signed [15:0] ps_pos;
  vs_clk #(.MODEL(MODEL)) u_clk (
    .clk_in(CLK100MHZ), .btn_rst_n(CPU_RESETN), .ps_inc(ps_inc), .ps_dec(ps_dec),
    .clk0(clk), .clk_cap(clk_cap), .locked(locked), .rst_n(rst_n), .ps_pos(ps_pos), .ps_busy(ps_busy));

  // ---- sensors ----
  wire [7:0] cnt0, cnt1, cnt2; wire sat0, sat1, sat2;
  (* DONT_TOUCH = "TRUE" *) vs_sensor #(.N(N), .PRE(PRE), .MODEL(MODEL)) u_s0 (   // near the load
    .clk_launch(clk), .clk_cap(clk_cap), .model_pos(m_pos0), .model_bubble(m_bubble), .count(cnt0), .sat(sat0));
  (* DONT_TOUCH = "TRUE" *) vs_sensor #(.N(N), .PRE(PRE), .MODEL(MODEL)) u_s1 (   // next clock region
    .clk_launch(clk), .clk_cap(clk_cap), .model_pos(m_pos1), .model_bubble(m_bubble), .count(cnt1), .sat(sat1));
  (* DONT_TOUCH = "TRUE" *) vs_sensor #(.N(N), .PRE(PRE), .MODEL(MODEL)) u_s2 (   // far
    .clk_launch(clk), .clk_cap(clk_cap), .model_pos(m_pos2), .model_bubble(m_bubble), .count(cnt2), .sat(sat2));

  // clk_cap -> clk0: one register stage, then one for the pipeline. The data change 3.125 ns after the clk0 edge
  // and are read 6.875 ns later (timed as an ordinary path: the two clocks are one MMCM's 0 and 112.5 degrees).
  reg [7:0] c0, c1, c2; reg [2:0] sat_q;
  reg [7:0] d0, d1, d2; reg [2:0] sat_d;
  always @(posedge clk) begin
    c0 <= cnt0; c1 <= cnt1; c2 <= cnt2; sat_q <= {sat2, sat1, sat0};
    d0 <= c0;   d1 <= c1;   d2 <= c2;   sat_d <= sat_q;
  end

  // ---- ring oscillator, XADC ----
  wire        ro_en; wire [4:0] ro_win; wire [31:0] ro_count;
  vs_ro #(.MODEL(MODEL)) u_ro (.clk(clk), .rst_n(rst_n), .en(ro_en), .win_log2(ro_win), .model_clk(m_roclk), .ro_count(ro_count));
  wire [15:0] x_vccint, x_temp, x_upd; wire x_valid;
  vs_xadc #(.MODEL(MODEL)) u_xadc (.clk(clk), .rst_n(rst_n), .model_vccint(m_vccint), .model_temp(m_temp),
    .vccint(x_vccint), .temp(x_temp), .valid(x_valid), .updates(x_upd));

  // ---- control ----
  wire p_arm, p_soft, p_lstart, p_lstop, p_clear;
  wire [4:0] cap_dec; wire [15:0] pre, post; wire [1:0] trig_src;
  wire stream_en; wire [4:0] stream_win;
  wire [7:0] load_hi, load_lo, hi_cur; wire [31:0] load_period, load_duty, load_nper, sweep_step, sweep_count;
  wire [31:0] period_cur, duty_cur, bursts_done; wire [1:0] sweep_mode;
  wire [AW-1:0] cap_start, rd_addr; wire [AW:0] cap_len; wire [31:0] rd_data;
  wire armed, done, trig_hit, load_run, sweeping, wave, step_rise, step_fall;
  wire snap; wire [399:0] snap_vec;
  wire [G-1:0] grp_en;
  wire allow = rst_n & (INTERLOCK ? SW0 : 1'b1);
  wire any_sat = |sat_d;

  vs_ctrl #(.CLKS_PER_BIT(CLKS_PER_BIT), .AW(AW), .G(G), .SAFE_GROUPS(SAFE_GROUPS), .TAPS(N)) u_ctrl (
    .clk(clk), .rst_n(rst_n), .rxd(UART_TXD_IN), .txd(UART_RXD_OUT),
    .locked(locked), .armed(armed), .done(done), .load_run(load_run), .sweeping(sweeping), .xadc_valid(x_valid),
    .allow(allow), .ps_busy(ps_busy), .sat_seen(any_sat), .ps_pos(ps_pos),
    .xadc_vccint(x_vccint), .xadc_temp(x_temp), .xadc_updates(x_upd), .ro_count(ro_count),
    .cap_start(cap_start), .cap_len(cap_len), .hi_cur(hi_cur), .period_cur(period_cur), .duty_cur(duty_cur),
    .bursts_done(bursts_done), .rd_addr(rd_addr), .rd_data(rd_data), .snap(snap), .snap_vec(snap_vec),
    .p_arm(p_arm), .p_soft(p_soft), .p_lstart(p_lstart), .p_lstop(p_lstop), .p_psinc(ps_inc), .p_psdec(ps_dec),
    .p_clear(p_clear), .cap_dec(cap_dec), .pre(pre), .post(post), .trig_src(trig_src),
    .stream_en(stream_en), .stream_win(stream_win), .load_hi(load_hi), .load_lo(load_lo),
    .load_period(load_period), .load_duty(load_duty), .load_nper(load_nper), .sweep_mode(sweep_mode),
    .sweep_step(sweep_step), .sweep_count(sweep_count), .ro_en(ro_en), .ro_win(ro_win));

  // ---- load bench ----
  reg btn_q, btn_s;
  always @(posedge clk) begin btn_q <= BTNC; btn_s <= btn_q; end
  wire soft_btn = btn_q & ~btn_s;
  vs_loadseq #(.G(G), .SAFE_GROUPS(SAFE_GROUPS)) u_seq (
    .clk(clk), .rst_n(rst_n), .allow(allow), .start(p_lstart), .stop(p_lstop),
    .hi_cfg(load_hi), .lo_cfg(load_lo), .period_cfg(load_period), .duty_cfg(load_duty), .nper_cfg(load_nper),
    .sweep_mode(sweep_mode), .sweep_step(sweep_step), .sweep_count(sweep_count),
    .grp_en(grp_en), .wave(wave), .running(load_run), .sweeping(sweeping), .hi_cur(hi_cur),
    .period_cur(period_cur), .duty_cur(duty_cur), .step_rise(step_rise), .step_fall(step_fall), .bursts_done(bursts_done));
  wire load_sink;
  (* DONT_TOUCH = "TRUE" *) vs_load #(.G(G), .LEV(LEV)) u_load (.clk(clk), .grp_en(grp_en), .sink(load_sink));

  // ---- leakage amplifier (build option) ----
  wire amp_sink;
  generate
    if (AMP_K > 0) begin : g_amp
      reg [31:0] lfsr = 32'hACE1_2468;
      always @(posedge clk) if (load_run) lfsr <= {lfsr[30:0], lfsr[31] ^ lfsr[21] ^ lfsr[1] ^ lfsr[0]};
      (* DONT_TOUCH = "TRUE" *) vs_leak_amp #(.W(32), .K(AMP_K)) u_amp (.clk(clk), .d(lfsr), .sink(amp_sink));
    end else begin : g_noamp
      assign amp_sink = 1'b0;
    end
  endgenerate

  // ---- sampling, capture, window statistics ----
  reg [31:0] dcnt;
  reg [3:0]  sidx;
  wire [31:0] dmask = (32'd1 << cap_dec) - 32'd1;
  wire sample_v = ((dcnt & dmask) == 32'd0);
  wire trig_ev = (trig_src == 2'd1 && step_rise) || (trig_src == 2'd2 && step_fall) || (trig_src == 2'd3 && (step_rise || step_fall));
  always @(posedge clk) begin
    if (!rst_n) begin dcnt <= 32'd0; sidx <= 4'd0; end
    else begin dcnt <= dcnt + 32'd1; if (sample_v) sidx <= sidx + 4'd1; end
  end
  wire [31:0] sample_d = {sidx, 1'b0, any_sat, trig_ev, wave, d2, d1, d0};   // [31:28] index, [26] out of range, [25] trigger event, [24] STEP level
  vs_capture #(.AW(AW)) u_cap (
    .clk(clk), .rst_n(rst_n), .arm(p_arm), .abort(p_clear), .sample_v(sample_v), .sample_d(sample_d),
    .trig_ev(trig_ev), .soft_trig(p_soft | soft_btn), .pre(pre[AW:0]), .post(post[AW:0]), .rd_addr(rd_addr), .rd_data(rd_data),
    .armed(armed), .done(done), .trig_hit(trig_hit), .start_addr(cap_start), .total_len(cap_len));

  vs_stream u_str (.clk(clk), .rst_n(rst_n), .win_log2(stream_win), .c0(d0), .c1(d1), .c2(d2), .sat(sat_d), .wave(wave),
    .vccint(x_vccint), .temp(x_temp), .ro(ro_count), .snap(snap), .snap_vec(snap_vec));

  // ---- pins: STEP edge marker and TRIG, from output flip-flops ----
  (* IOB = "TRUE" *) reg step_o = 1'b0;
  (* IOB = "TRUE" *) reg trig_o = 1'b0;
  reg [5:0] tw;
  always @(posedge clk) begin
    step_o <= wave;
    if (!rst_n) begin tw <= 6'd0; trig_o <= 1'b0; end
    else begin
      if (trig_hit) tw <= 6'd32;
      else if (tw != 6'd0) tw <= tw - 6'd1;
      trig_o <= (tw != 6'd0);
    end
  end
  assign STEP = step_o;
  assign TRIG = trig_o;

  // the load's parity sink toggles every clock; the LED shows it sampled about every 168 ms, so the pin itself stays quiet
  // (the first build drove it directly: the pin's output buffer added about 10 mW to the power report, with the parity of the enabled group count)
  reg [24:0] led_cnt = 25'd0;
  reg        led_s   = 1'b0;
  always @(posedge clk) begin
    led_cnt <= led_cnt + 25'd1;
    if (led_cnt == 25'd0) led_s <= load_sink ^ amp_sink;
  end
  assign LED = {led_s, 8'b0, ~allow, x_valid, any_sat, load_run, done, armed, locked};
endmodule
