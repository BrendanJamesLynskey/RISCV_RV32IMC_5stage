// tb_dash_unit.v — the dashboard on its own (dash_core + vga_dash), fed counters that behave like four
// benchmarks in turn, so a whole frame can be simulated in a minute: the full system's simulation
// (board/sim_dash.sh) is too slow in Icarus to reach a frame. What this checks: the cycle-to-pixel
// conversion, the permille figures and their digits, the bar boundaries, the history graph, the text, and
// the 1280x720@60 timing. Build: board/sim_dash_unit.sh.
`timescale 1ns/1ps
module tb_dash_unit;
  localparam LOG2 = 10;
  reg clk = 0, pclk = 0;
  always #10 clk = ~clk;          // 50 MHz
  always #6.734 pclk = ~pclk;     // 74.25 MHz
  reg rst_n = 0;
  initial begin #100 rst_n = 1; end

  // counters: each "benchmark" adds, once per interval, a fixed mix. index 0 minstret, 1..10 the causes,
  // 11 branches, 12 mispredicts, 13 I-cache stalls begun, 14 D-cache stalls begun.
  reg [479:0] perf_cnt;
  reg [31:0]  cyc;
  integer k;
  reg [10:0] mix [0:3][0:10];
  integer ph_len = 30;            // intervals per phase
  reg [31:0] interval;
  initial begin
    perf_cnt = 0; cyc = 0; interval = 0;
    // each row sums to 1024: retired, load-use, mul-use, csr-use, mul/div, mispredict, trap, I-cache, D-cache, straddle, other
    // FIR-like: busy multiplier, few misses
    mix[0][0]=700; mix[0][1]=60;  mix[0][2]=120; mix[0][3]=0; mix[0][4]=0;   mix[0][5]=40; mix[0][6]=0; mix[0][7]=10; mix[0][8]=30;  mix[0][9]=64; mix[0][10]=0;
    // FFT-like: D-cache bound
    mix[1][0]=520; mix[1][1]=90;  mix[1][2]=60;  mix[1][3]=0; mix[1][4]=0;   mix[1][5]=60; mix[1][6]=0; mix[1][7]=20; mix[1][8]=220; mix[1][9]=54; mix[1][10]=0;
    // AES-like: load-use and table misses
    mix[2][0]=610; mix[2][1]=200; mix[2][2]=0;   mix[2][3]=0; mix[2][4]=0;   mix[2][5]=50; mix[2][6]=0; mix[2][7]=10; mix[2][8]=90;  mix[2][9]=64; mix[2][10]=0;
    // polymul-like: divider and multiply
    mix[3][0]=380; mix[3][1]=40;  mix[3][2]=100; mix[3][3]=0; mix[3][4]=350; mix[3][5]=70; mix[3][6]=0; mix[3][7]=4;  mix[3][8]=20;  mix[3][9]=60; mix[3][10]=0;
  end
  wire [1:0] ph = (interval / ph_len) & 3;
  always @(posedge clk) begin
    cyc <= cyc + 1;
    if (cyc[LOG2-1:0] == {LOG2{1'b1}}) interval <= interval + 1;
    if (cyc[LOG2-1:0] == 0) begin
      for (k = 0; k <= 10; k = k + 1) perf_cnt[k*32 +: 32] <= perf_cnt[k*32 +: 32] + mix[ph][k];
      perf_cnt[11*32 +: 32] <= perf_cnt[11*32 +: 32] + mix[ph][0] / 6;
      perf_cnt[12*32 +: 32] <= perf_cnt[12*32 +: 32] + mix[ph][5] / 12;
      perf_cnt[13*32 +: 32] <= perf_cnt[13*32 +: 32] + mix[ph][7] / 5;
      perf_cnt[14*32 +: 32] <= perf_cnt[14*32 +: 32] + mix[ph][8] / 11;
    end
  end

  wire [131:0] seg; wire [9:0] ipc, mp, ic, dc; wire upd;
  dash_core #(.LOG2(LOG2)) u_core (.clk(clk), .rst_n(rst_n), .perf_cnt(perf_cnt), .seg_flat(seg), .ipc_pm(ipc), .mp_pm(mp), .ic_pm(ic), .dc_pm(dc), .upd(upd));
  reg prst_n = 0; initial begin #200 prst_n = 1; end
  wire hs, vs; wire [3:0] r, g, b;
  vga_dash #(.CLK_MHZ(50)) u_vga (.pclk(pclk), .rst_n(prst_n), .upd(upd), .seg_flat(seg), .ipc_pm(ipc), .mp_pm(mp), .ic_pm(ic), .dc_pm(dc),
                                  .name("FFT 64 POINT    "), .hs(hs), .vs(vs), .r(r), .g(g), .b(b));

  reg [10:0] hc1, hc2; reg [9:0] vc1, vc2;
  reg [11:0] fb [0:921599];
  integer frame, want, fd, i;
  reg [8*256-1:0] ppm; reg vs_q, hs_q;
  integer hsc, hs_w, vsl, vs_w, hs_period, hs_last, clkn;
  initial begin
    frame = 0; hsc = 0; hs_w = 0; vsl = 0; vs_w = 0; hs_period = 0; hs_last = 0; clkn = 0;
    if (!$value$plusargs("frame=%d", want)) want = 3;
    if (!$value$plusargs("ppm=%s", ppm)) ppm = "frame.ppm";
  end
  always @(posedge pclk) begin
    clkn = clkn + 1;
    hc1 <= u_vga.hc; vc1 <= u_vga.vc; hc2 <= hc1; vc2 <= vc1;
    if (hc2 < 1280 && vc2 < 720) fb[vc2 * 1280 + hc2] <= {r, g, b};
    hs_q <= hs; vs_q <= vs;
    if (hs) hsc = hsc + 1;
    if (!hs && hs_q) hs_w = hsc;
    if (!hs) hsc = 0;
    if (hs && !hs_q) begin hs_period = clkn - hs_last; hs_last = clkn; if (vs) vsl = vsl + 1; end
    if (!vs && vs_q) vs_w = vsl;
    if (vs && !vs_q) begin
      vsl = 0;
      frame = frame + 1;
      if (frame == want + 1) begin
        fd = $fopen(ppm, "w");
        $fwrite(fd, "P3\n1280 720\n15\n");
        for (i = 0; i < 921600; i = i + 1) $fwrite(fd, "%0d %0d %0d\n", fb[i][11:8], fb[i][7:4], fb[i][3:0]);
        $fclose(fd);
        $display("[tb] timing: hsync %0d pixels, line %0d pixels, vsync %0d lines; ipc %0d mp %0d ic %0d dc %0d permille; seg0 %0d",
                 hs_w, hs_period, vs_w, ipc, mp, ic, dc, seg[10:0]);
        $finish;
      end
    end
  end
endmodule
