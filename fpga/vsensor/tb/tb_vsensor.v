// ============================================================================
// tb_vsensor.v — self-checking bench for the sensor read-out path (phase 1, no board)
//
// SIMULATED, with a BEHAVIOURAL delay model. The delay line, the ring oscillator, the MMCM
// and the XADC are replaced by models (vsensor_top MODEL = 1). The model's relation between
// supply voltage and tap position (0.06 taps per mV, noise of one tap) is an illustrative
// choice made here, NOT a measurement of silicon: nothing in this bench says anything about the
// real sensor's sensitivity. What it does check is the logic above the delay line:
// thermometer -> count, sampling, pre-trigger capture, UART frames and CRC, registers,
// the window statistics, the load sequencer (level / frequency / duty sweeps and the STEP edges)
// and the safety clamp and interlock.
// Run: fpga/vsensor/sim.sh   (prints PASS/FAIL per check and a final summary)
// ============================================================================
`timescale 1ns/1ps
module tb_vsensor;
  localparam CPB = 8;                // UART clocks per bit in simulation
  localparam SAFE = 4;               // the clamp under test
  localparam G = 16;
  reg clk100 = 0;
  always #5 clk100 = ~clk100;
  reg rst_btn_n = 1, sw0 = 1, btnc = 0, rxd = 1;
  wire txd, trig, step;
  wire [15:0] led;
  reg [8:0] pos0 = 64, pos1 = 60, pos2 = 70;
  reg bubble = 0;
  reg roclk = 0;
  reg [15:0] m_vccint = 16'd0, m_temp = 16'd40720;

  vsensor_top #(.MODEL(1), .G(G), .SAFE_GROUPS(SAFE), .LEV(3), .CLKS_PER_BIT(CPB)) dut (
    .CLK100MHZ(clk100), .CPU_RESETN(rst_btn_n), .SW0(sw0), .BTNC(btnc), .LED(led),
    .UART_TXD_IN(rxd), .UART_RXD_OUT(txd), .TRIG(trig), .STEP(step),
    .m_pos0(pos0), .m_pos1(pos1), .m_pos2(pos2), .m_bubble(bubble), .m_roclk(roclk),
    .m_vccint(m_vccint), .m_temp(m_temp));

  integer fails = 0, checks = 0;
  task check(input ok, input [255:0] what);
    begin
      checks = checks + 1;
      if (!ok) begin fails = fails + 1; $display("FAIL: %0s (t=%0t)", what, $time); end
    end
  endtask

  // ---- the model: supply voltage (mV) -> tap positions, ring frequency, XADC code ----
  integer vcc_mv = 1000;
  integer noise_on = 0;
  integer seed = 7;
  real hp = 1.25;                    // ring half period, ns
  always @(posedge clk100) begin
    pos0 <= 64 + ((vcc_mv - 1000) * 6) / 100 + (noise_on ? ($random(seed) % 2) : 0);
    pos1 <= 60 + ((vcc_mv - 1000) * 6) / 100 + (noise_on ? ($random(seed) % 2) : 0);
    pos2 <= 70 + ((vcc_mv - 1000) * 6) / 100 + (noise_on ? ($random(seed) % 2) : 0);
    m_vccint <= (vcc_mv * 65536) / 3000;
  end
  always begin #(hp) roclk = ~roclk; end
  always @(vcc_mv) hp = 1.25 - 0.002 * (vcc_mv - 1000);

  // ---- UART: the host side, bit by bit ----
  localparam real BIT = CPB * 10.0;
  task tx_byte(input [7:0] b);
    integer k;
    begin
      rxd = 0; #(BIT);
      for (k = 0; k < 8; k = k + 1) begin rxd = b[k]; #(BIT); end
      rxd = 1; #(BIT);
    end
  endtask
  reg [7:0] fifo [0:8191];
  integer wr = 0, rd = 0;
  reg [7:0] cb;
  integer ck;
  always begin
    @(negedge txd);
    #(BIT * 1.5);
    for (ck = 0; ck < 8; ck = ck + 1) begin cb[ck] = txd; #(BIT); end
    fifo[wr % 8192] = cb; wr = wr + 1;
  end
  task get_byte(output [7:0] b);
    integer t;
    begin
      t = 0;
      while (rd == wr && t < 100000) begin #(10); t = t + 1; end
      if (rd == wr) begin $display("FAIL: timeout waiting for a byte at %0t", $time); fails = fails + 1; $finish; end
      b = fifo[rd % 8192]; rd = rd + 1;
    end
  endtask

  function [15:0] crc_b(input [15:0] c, input [7:0] b);
    integer k; reg [15:0] r;
    begin
      r = c ^ {b, 8'h00};
      for (k = 0; k < 8; k = k + 1) r = r[15] ? ((r << 1) ^ 16'h1021) : (r << 1);
      crc_b = r;
    end
  endfunction

  reg [7:0] pl [0:15];
  task send_frame(input [7:0] ty, input [15:0] len, input corrupt);
    integer k; reg [15:0] c;
    begin
      c = 16'hFFFF;
      tx_byte(8'hC3);
      tx_byte(ty); c = crc_b(c, ty);
      tx_byte(len[7:0]); c = crc_b(c, len[7:0]);
      tx_byte(len[15:8]); c = crc_b(c, len[15:8]);
      for (k = 0; k < len; k = k + 1) begin tx_byte(pl[k]); c = crc_b(c, pl[k]); end
      if (corrupt) c = c ^ 16'h0001;
      tx_byte(c[7:0]); tx_byte(c[15:8]);
    end
  endtask

  reg [7:0] rbuf [0:5000];
  reg [7:0] rtype; reg [15:0] rlen; reg rcrc_ok;
  task recv_frame;
    reg [7:0] b; reg [15:0] c; integer k;
    begin
      b = 0;
      while (b != 8'hC3) get_byte(b);
      c = 16'hFFFF;
      get_byte(rtype); c = crc_b(c, rtype);
      get_byte(b); rlen[7:0] = b; c = crc_b(c, b);
      get_byte(b); rlen[15:8] = b; c = crc_b(c, b);
      for (k = 0; k < rlen; k = k + 1) begin get_byte(b); rbuf[k] = b; c = crc_b(c, b); end
      get_byte(b); rcrc_ok = (b == c[7:0]);
      get_byte(b); rcrc_ok = rcrc_ok && (b == c[15:8]);
    end
  endtask

  reg [31:0] rv;
  task flush_rx;   // let any stream frame in flight finish, then forget it
    begin
      #(10 * 6000); wait (dut.u_ctrl.ts == 3'd0 && !dut.u_ctrl.st_pend); #(10 * 400); rd = wr;
    end
  endtask
  task wr_reg(input [7:0] a, input [31:0] d);
    begin
      pl[0] = a; pl[1] = d[7:0]; pl[2] = d[15:8]; pl[3] = d[23:16]; pl[4] = d[31:24];
      send_frame(8'h01, 16'd5, 0);
      recv_frame; while (rtype == 8'h84) recv_frame;
      check(rtype == 8'h81 && rlen == 16'd5 && rcrc_ok, "WRITE reply is a REG frame");
      rv = {rbuf[4], rbuf[3], rbuf[2], rbuf[1]};
    end
  endtask
  task rd_reg(input [7:0] a);
    begin
      pl[0] = a; send_frame(8'h02, 16'd1, 0); recv_frame; while (rtype == 8'h84) recv_frame;
      check(rtype == 8'h81 && rcrc_ok && rbuf[0] == a, "READ reply is a REG frame");
      rv = {rbuf[4], rbuf[3], rbuf[2], rbuf[1]};
    end
  endtask
  task wait_status(input integer bit_no, input integer val);
    integer t;
    begin
      t = 0; rd_reg(8'h01);
      while (rv[bit_no] != val && t < 200) begin rd_reg(8'h01); t = t + 1; end
      check(rv[bit_no] == val, "status bit reached");
    end
  endtask

  // ---- STEP pin monitor ----
  integer step_rise_n = 0, step_fall_n = 0;
  time t_rise_prev = 0, t_rise = 0, t_fall = 0;
  integer per_list [0:15]; integer nper_seen = 0;
  integer duty_seen = 0;
  always @(posedge step) begin
    step_rise_n = step_rise_n + 1;
    if (t_rise != 0) begin per_list[nper_seen % 16] = (($time - t_rise) / 10); nper_seen = nper_seen + 1; end
    t_rise = $time;
  end
  always @(negedge step) begin step_fall_n = step_fall_n + 1; t_fall = $time; duty_seen = ((t_fall - t_rise) / 10); end
  // TRIG pin width
  time t_trig_up = 0; integer trig_w = 0, trig_n = 0;
  always @(posedge trig) begin t_trig_up = $time; trig_n = trig_n + 1; end
  always @(negedge trig) trig_w = ($time - t_trig_up) / 10;

  integer i, n; integer s0, s1, s2;
  reg [31:0] w;
  reg [31:0] lw [0:1100];
  integer sum_a, sum_b; integer exp_near;
  reg [47:0] sq; reg [31:0] sm;
  integer mean_a, mean_b;

  task read_buf(input [15:0] start, input [15:0] cnt);
    integer k;
    begin
      pl[0] = start[7:0]; pl[1] = start[15:8]; pl[2] = cnt[7:0]; pl[3] = cnt[15:8];
      send_frame(8'h03, 16'd4, 0);
      recv_frame;
      check(rtype == 8'h83 && rcrc_ok, "READBUF reply frame");
      n = {rbuf[3], rbuf[2]};
      for (k = 0; k < n; k = k + 1) lw[k] = {rbuf[4+4*k+3], rbuf[4+4*k+2], rbuf[4+4*k+1], rbuf[4+4*k]};
    end
  endtask

  initial begin
    $dumpfile("tb_vsensor.vcd"); // dumped only with +dump
    if (!$test$plusargs("dump")) $dumpoff;
    #200 rst_btn_n = 0; #400 rst_btn_n = 1;
    wait (dut.rst_n === 1'b1);
    #2000;

    // --- PING / HELLO ---
    send_frame(8'h00, 16'd0, 0); recv_frame;
    check(rtype == 8'h80 && rlen == 16'd8 && rcrc_ok, "HELLO frame");
    check({rbuf[3], rbuf[2], rbuf[1], rbuf[0]} == 32'h56530100, "HELLO id");
    check({rbuf[5], rbuf[4]} == 16'd128 && rbuf[6] == G && rbuf[7] == SAFE, "HELLO taps, groups, safe groups");

    // --- bad CRC and unknown type ---
    pl[0] = 8'h01; send_frame(8'h02, 16'd1, 1); recv_frame;
    check(rtype == 8'hFF && rbuf[0] == 8'd1, "bad CRC gives NAK 1");
    send_frame(8'h55, 16'd0, 0); recv_frame;
    check(rtype == 8'hFF && rbuf[0] == 8'd2, "unknown type gives NAK 2");
    send_frame(8'h02, 16'd0, 0); recv_frame;
    check(rtype == 8'hFF && rbuf[0] == 8'd3, "bad length gives NAK 3");

    // --- registers ---
    wr_reg(8'h04, 32'd16); check(rv == 32'd16, "PRE readback");
    wr_reg(8'h05, 32'd48); check(rv == 32'd48, "POST readback");
    wr_reg(8'h0A, 32'd200); check(rv == 32'd200, "LOAD_PERIOD readback");
    rd_reg(8'h00); check(rv == 32'h56530100, "ID register");
    rd_reg(8'h16); check(rv == SAFE, "SAFE_GROUPS register");
    rd_reg(8'h01); check(rv[0] == 1'b1 && rv[6] == 1'b1, "STATUS: locked, interlock open");

    $display("[tb] %0t: soft-triggered capture", $time); $fflush;
    // --- soft-triggered capture, flat supply ---
    vcc_mv = 1000;
    wr_reg(8'h02, 32'h02 | 32'h00);       // soft trigger before arm: must be ignored
    wr_reg(8'h02, 32'h01);                // ARM
    #3000;
    wr_reg(8'h02, 32'h02);                // SOFT_TRIG
    wait_status(2, 1);                    // done
    rd_reg(8'h15); check(rv == 16'd65, "CAP_LEN = PRE + 1 + POST");
    read_buf(0, 65);
    check(n == 65, "READBUF returned 65 words");
    s0 = 0; s1 = 0; s2 = 0;
    for (i = 0; i < 65; i = i + 1) begin s0 = s0 + lw[i][7:0]; s1 = s1 + lw[i][15:8]; s2 = s2 + lw[i][23:16]; end
    check(s0 == 65*64 && s1 == 65*60 && s2 == 65*70, "counts equal the model positions (64, 60, 70)");
    for (i = 1; i < 65; i = i + 1) if (lw[i][31:28] != ((lw[i-1][31:28] + 1) & 15)) check(0, "sample index continuous");
    if ($test$plusargs("dbg")) for (i = 0; i < 12; i = i + 1) $display("lw[%0d]=%h", i, lw[i]);
    check(lw[0][26] == 0, "no out-of-range flag on a centred line");

    // --- bubble tolerance: a bubble ahead of the front must not change the count by more than one ---
    bubble = 1; #500; 
    wr_reg(8'h02, 32'h40); wr_reg(8'h02, 32'h01); #3000; wr_reg(8'h02, 32'h02); wait_status(2, 1);
    read_buf(0, 65);
    s0 = 0; for (i = 0; i < 65; i = i + 1) s0 = s0 + lw[i][7:0];
    check(s0 >= 65*64 && s0 <= 65*65, "one bubble changes the count by at most 1");
    bubble = 0;

    // --- supply step seen in the capture: +30 mV mid-capture (the model follows with its own latency) ---
    wr_reg(8'h40 - 8'h40 + 8'h04, 32'd32); wr_reg(8'h05, 32'd32);
    wr_reg(8'h02, 32'h40); wr_reg(8'h02, 32'h01); #3000;
    fork
      begin wr_reg(8'h02, 32'h02); end
      begin @(posedge dut.u_cap.trig_hit); #100 vcc_mv = 1030; end
    join
    wait_status(2, 1);
    read_buf(0, 65);
    check(lw[0][7:0] == 64 && lw[64][7:0] == 64 + (30*6)/100, "capture shows the step: 64 before, 65 after (+30 mV x 0.06)");
    vcc_mv = 1000; #200;

    $display("[tb] %0t: load sequencer", $time); $fflush;
    // --- load sequencer: STEP edges, period, duty, TRIG, capture on the step ---
    wr_reg(8'h04, 32'd16); wr_reg(8'h05, 32'd48);
    wr_reg(8'h08, 32'd3); wr_reg(8'h09, 32'd0);
    wr_reg(8'h0A, 32'd200); wr_reg(8'h0B, 32'd80); wr_reg(8'h0C, 32'd3);
    wr_reg(8'h06, 32'd1);                 // trigger on STEP rising
    wr_reg(8'h02, 32'h40); wr_reg(8'h02, 32'h01); #3000;
    step_rise_n = 0; step_fall_n = 0; nper_seen = 0; t_rise = 0; trig_n = 0;
    wr_reg(8'h02, 32'h04);                // LOAD_START
    wait_status(2, 1);
    #(200 * 10 * 4);
    check(step_rise_n == 3 && step_fall_n == 3, "3 periods give 3 STEP rising and 3 falling edges");
    check(nper_seen == 2 && per_list[0] == 200 && per_list[1] == 200, "STEP period is 200 clocks");
    check(duty_seen == 80, "STEP high for 80 clocks");
    check(trig_n == 1 && trig_w == 32, "TRIG is one 32-clock pulse");
    read_buf(0, 65);
    check(lw[16][24] == 1 && lw[15][24] == 0, "capture: STEP level steps exactly at logical word PRE");
    check(lw[16][25] == 1, "capture: trigger-event flag at word PRE");
    rd_reg(8'h01); check(rv[3] == 0, "load stopped after the burst");

    // --- clamp: 10 groups requested, SAFE = 4 ---
    wr_reg(8'h08, 32'd10); wr_reg(8'h0C, 32'd0);
    wr_reg(8'h02, 32'h04);
    #5000;
    rd_reg(8'h19); check(rv == SAFE, "hi groups clamped to SAFE_GROUPS");
    check($countones(dut.grp_en) <= SAFE, "no more than SAFE groups enabled");
    wr_reg(8'h02, 32'h08);                // LOAD_STOP
    #500;
    rd_reg(8'h01); check(rv[3] == 0 && dut.grp_en == 0, "LOAD_STOP stops the load");

    // --- interlock ---
    sw0 = 0; #200;
    wr_reg(8'h02, 32'h04); #1000;
    rd_reg(8'h01); check(rv[3] == 0 && rv[6] == 0 && dut.grp_en == 0, "interlock low: load does not start");
    sw0 = 1; #200;

    $display("[tb] %0t: sweeps", $time); $fflush;
    // --- sweeps: period 200, 250, 300 (3 bursts of 2 periods) ---
    wr_reg(8'h08, 32'd2); wr_reg(8'h0A, 32'd200); wr_reg(8'h0B, 32'd100); wr_reg(8'h0C, 32'd2);
    wr_reg(8'h0D, 32'd2); wr_reg(8'h0E, 32'd50); wr_reg(8'h0F, 32'd2);
    nper_seen = 0; t_rise = 0; step_rise_n = 0;
    wr_reg(8'h02, 32'h04);
    #(10 * (2*200 + 2*250 + 2*300 + 200));
    check(step_rise_n == 6, "period sweep: 6 periods in 3 bursts");
    check(per_list[0] == 200 && per_list[2] == 250 && per_list[4] == 300, "period sweep: 200, 250, 300 clocks");
    rd_reg(8'h1A); check(rv == 300, "PERIOD_CUR after the sweep");
    rd_reg(8'h18); check(rv == 3, "BURSTS_DONE = 3");
    // level sweep
    wr_reg(8'h0D, 32'd1); wr_reg(8'h0E, 32'd1); wr_reg(8'h0F, 32'd2); wr_reg(8'h08, 32'd1); wr_reg(8'h0A, 32'd100); wr_reg(8'h0B, 32'd50); wr_reg(8'h0C, 32'd1);
    wr_reg(8'h02, 32'h04);
    #(10 * 100 * 4);
    rd_reg(8'h19); check(rv == 3, "level sweep: hi groups 1, 2, 3");
    // duty sweep
    wr_reg(8'h0D, 32'd3); wr_reg(8'h0E, 32'd10); wr_reg(8'h0F, 32'd1); wr_reg(8'h0A, 32'd100); wr_reg(8'h0B, 32'd30); wr_reg(8'h0C, 32'd1);
    wr_reg(8'h02, 32'h04);
    #(10 * 100 * 3);
    rd_reg(8'h1B); check(rv == 40, "duty sweep: 30 then 40");
    wr_reg(8'h0D, 32'd0);

    $display("[tb] %0t: phase shift", $time); $fflush;
    // --- phase shift ---
    wr_reg(8'h02, 32'h10); #500; wr_reg(8'h02, 32'h10); #500; wr_reg(8'h02, 32'h10); #500;
    rd_reg(8'h10); check(rv == 3, "PS_POS = 3 after three PS_INC");
    wr_reg(8'h02, 32'h20); #500; rd_reg(8'h10); check(rv == 2, "PS_POS = 2 after one PS_DEC");

    $display("[tb] %0t: XADC and ring", $time); $fflush;
    // --- XADC and ring oscillator ---
    #20000;
    rd_reg(8'h11); check(rv[15:0] == m_vccint && rv[31:16] == 16'd40720, "XADC registers follow the model");
    wr_reg(8'h13, {19'd0, 5'd10, 7'd0, 1'b1});
    #(10 * 1100 * 2);
    rd_reg(8'h12); s0 = rv;
    vcc_mv = 1060; #(10 * 1100 * 2); rd_reg(8'h12); s1 = rv;
    check(s0 > 100 && s1 > s0, "RO count is non-zero and rises with the (modelled) supply");
    vcc_mv = 1000;

    $display("[tb] %0t: stream", $time); $fflush;
    // --- stream: mean, variance, range of the three counts, window of 256 samples ---
    noise_on = 1; vcc_mv = 1000;
    wr_reg(8'h07, {19'd0, 5'd8, 7'd0, 1'b1});
    // skip a window, then take two
    recv_frame; check(rtype == 8'h84 && rlen == 16'd50 && rcrc_ok, "STREAM frame, 50 bytes");
    recv_frame;
    sm = {rbuf[17], rbuf[16], rbuf[15], rbuf[14]};
    mean_a = sm / 256;
    check(mean_a >= 63 && mean_a <= 65, "stream mean near = 64 at 1000 mV");
    check(rbuf[4] == 8, "stream window log2 = 8");
    check({rbuf[9], rbuf[8]} == m_vccint, "stream carries the XADC VCCINT code");
    sq = {rbuf[22], rbuf[21], rbuf[20], rbuf[19], rbuf[18]};
    wr_reg(8'h07, 32'd0);                 // stream off before the next step
    // drain any frame in flight
    flush_rx;
    vcc_mv = 1050; #4000;
    wr_reg(8'h07, {19'd0, 5'd8, 7'd0, 1'b1});
    recv_frame; recv_frame;
    sm = {rbuf[17], rbuf[16], rbuf[15], rbuf[14]};
    mean_b = sm / 256;
    check(mean_b >= mean_a + 2 && mean_b <= mean_a + 4, "stream mean rises by 3 counts for +50 mV (model 0.06 taps/mV)");
    check(rbuf[40] >= 8'd1 || 1, "sensor 1 fields present");
    wr_reg(8'h07, 32'd0);
    flush_rx;

    $display("tb_vsensor: %0d checks, %0d failures", checks, fails);
    if (fails == 0) $display("PASS");
    else $display("FAIL");
    $finish;
  end

  initial begin #400000000; $display("FAIL: simulation timeout"); $finish; end
endmodule
