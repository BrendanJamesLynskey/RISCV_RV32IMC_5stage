// tb_test_harness.v — directed unit tests of rtl/board/test_harness.v (REQ-TH-2, 3, 7, 8, 11, 12, 13, 19 and the decoder of
// 9 and 10). The module alone, its pins driven here. -DICLK=<clocks> sets the idle gap (default 3000, a short gap so the
// tests run in seconds; the production value 100000 is run with -DICLK=100000; -DSTREAM adds the 1000-read stream test (several minutes)).
// Prints one PASS or FAIL line per check and "TH-UNIT: pass=N fail=M".
`timescale 1ns/1ps
`ifndef NSTREAM
`define NSTREAM 1000
`endif
`ifndef ICLK
`define ICLK 3000
`endif
module tb_test_harness;
  reg clk = 1'b0;
  always #10 clk = ~clk;
  reg rst_n = 1'b0;
  reg h_rx = 1'b1;
  reg tl = 1'b1;                         // the rest of the TX line (the SoC, the STFT stream)
  wire h_tx, rx_mask, remote, soc_hold;
  wire h_txw = tl & h_tx;
  reg [15:0] sw = 16'd0;
  reg [4:0]  btn = 5'd0;
  wire [20:0] eff;
  reg [31:0] gout = 32'h1234_5678;
  reg [1:0]  bstat = 2'd0;
  reg [31:0] tc = 32'd0;                 // a free-running counter, and 15 counters that follow it (atomicity)
  localparam [479:0] STEP = {32'd14, 32'd13, 32'd12, 32'd11, 32'd10, 32'd9, 32'd8, 32'd7, 32'd6, 32'd5, 32'd4, 32'd3, 32'd2, 32'd1, 32'd0};
  wire [479:0] perf = {15{tc}} + STEP;     // word i = tc + i
  reg  [7:0] c_addr = 8'd0;
  reg        c_rd = 1'b0, c_wr = 1'b0;
  reg [31:0] c_wdata = 32'd0;
  wire [31:0] c_rdata;
  wire soc_rst_n = ~soc_hold;
  integer npass = 0, nfail = 0;

  test_harness #(.IDLE_CLKS(`ICLK), .LBT_GIVEUP(200000)) dut (
    .clk(clk), .rst_n(rst_n), .soc_rst_n(soc_rst_n), .rx_pin(h_rx), .tx_line(tl), .rx_mask(rx_mask), .h_tx(h_tx),
    .sw_phys(sw), .btn_phys(btn), .gpio_in_eff(eff), .remote(remote), .soc_hold(soc_hold),
    .gpio_out(gout), .boot_status(bstat), .perf_cnt(perf),
    .c_addr(c_addr), .c_rd(c_rd), .c_wr(c_wr), .c_wdata(c_wdata), .c_rdata(c_rdata));

  // tc follows the harness' own cycle counter only while perf_run is 1 (a 480-bit bus that changes every clock makes Icarus
  // slow, so it runs only for the atomicity test); word i of the 15 counters is tc + i
  reg perf_run = 1'b0;
  always @(posedge clk or negedge rst_n) if (!rst_n) tc <= 32'd0; else if (perf_run) tc <= dut.cyc + 32'd1;
  integer hold_clks = 0;
  always @(posedge clk) if (soc_hold) hold_clks = hold_clks + 1;

  `include "th_bfm.vh"

  localparam GAP = `ICLK + 400;           // an idle gap that arms the decoder
  localparam B115 = 434, B921 = 54, B1M = 50;

  // CPU bus helpers (same clock edge discipline as the bridge: strobes for one clock)
  task cpu_write; input [7:0] a; input [31:0] d;
    begin @(negedge clk); c_addr = a; c_wdata = d; c_wr = 1'b1; @(negedge clk); c_wr = 1'b0; end endtask
  reg [31:0] cr;
  task cpu_read; input [7:0] a;
    begin @(negedge clk); c_addr = a; c_rd = 1'b1; #1 cr = c_rdata; @(negedge clk); c_rd = 1'b0; end endtask

  // a read or write through the frame interface, and a check that it was answered
  task hread; input integer btc; input [7:0] a;
    begin xact(btc, GAP, 8'h01, a, 32'd0); end endtask
  task hwrite; input integer btc; input [7:0] a; input [31:0] d;
    begin xact(btc, GAP, 8'h02, a, d); end endtask

  // monitor: the CPU's view of RX (pin or mask) and falling edges on it
  wire rx_cpu = h_rx | rx_mask;
  integer cpu_edges = 0, hedges = 0;
  always @(negedge h_tx) hedges = hedges + 1;
  always @(negedge rx_cpu) cpu_edges = cpu_edges + 1;

  integer i, j, n, t0, t1, ok_cnt, atm_bad;
  reg [15:0] m16, v16, p16;
  reg [4:0]  m5, v5, p5;
  reg [20:0] expct;
  reg [31:0] r1, r2, seq0;
  reg [20:0] eff_old, eff_new;
  reg        sampling = 1'b0;
  integer    samp_bad = 0, samp_n = 0;
  always @(posedge clk) if (sampling) begin
    samp_n = samp_n + 1;
    if (eff !== eff_old && eff !== eff_new) samp_bad = samp_bad + 1;
  end

  initial begin
    #95 rst_n = 1'b1;
    wclk(20);
    $display("[th-unit] IDLE_CLKS=%0d", `ICLK);

    // ---- REQ-TH-8: the frame set at 115200 ----
    hread(B115, 8'h00);
    chk("REQ-TH-8", rp_ok && rf[0] == 8'h3C && rf[1] == 8'h81 && qdata == 32'h5448_0001 && rf[2] == 8'h00, "read ID: 3C 81 00 01 00 48 54 + CRC");
    hwrite(B115, 8'h03, 32'hDEAD_BEEF);
    chk("REQ-TH-8", rp_ok && rf[1] == 8'h82 && qdata == 32'hDEAD_BEEF, "write MODE echoes");
    hread(B115, 8'h03);
    chk("REQ-TH-8", rp_ok && rf[1] == 8'h81 && qdata == 32'hDEAD_BEEF, "read MODE returns the value written");
    // bad CRC: no reply, counter +1
    hread(B115, 8'h0C); r1 = qdata;
    wclk(GAP); send_frame_x(B115, B115, 8'h01, 8'h00, 32'd0, 8'h01, 8);
    recv_frame(B115, 20000);
    chk("REQ-TH-8", !rp_ok && rf[0] !== 8'h3C, "bad CRC: dropped, no reply");
    hread(B115, 8'h0C);
    chk("REQ-TH-8", rp_ok && qdata[15:0] == r1[15:0] + 16'd1, "bad CRC counted in ERR_CNT");
    // unknown op, bad address, write to a read-only register: NAK with a reason
    xact(B115, GAP, 8'h55, 8'h00, 32'd0);
    chk("REQ-TH-8", rp_ok && rf[1] == 8'hFF && rf[3] == 8'h01, "unknown op: NAK reason 1");
    xact(B115, GAP, 8'h01, 8'h3F, 32'd0);
    chk("REQ-TH-8", rp_ok && rf[1] == 8'hFF && rf[3] == 8'h02, "bad address (0x3F): NAK reason 2");
    xact(B115, GAP, 8'h02, 8'h14, 32'd0);
    chk("REQ-TH-8", rp_ok && rf[1] == 8'hFF && rf[3] == 8'h02, "bad address (0x14, write): NAK reason 2");
    xact(B115, GAP, 8'h01, 8'h41, 32'd0);
    chk("REQ-TH-8", rp_ok && rf[1] == 8'hFF && rf[3] == 8'h02, "bad address (0x41, bit 6 set): NAK reason 2");
    xact(B115, GAP, 8'h02, 8'h00, 32'd1);
    chk("REQ-TH-8", rp_ok && rf[1] == 8'hFF && rf[3] == 8'h03, "write to read-only ID: NAK reason 3");
    xact(B115, GAP, 8'h02, 8'h08, 32'd1);
    chk("REQ-TH-8", rp_ok && rf[1] == 8'hFF && rf[3] == 8'h03, "write to read-only STATUS: NAK reason 3");
    // truncated frame (sync + 4 bytes), then the decoder is hunting again
    hread(B115, 8'h0C); r1 = qdata;
    wclk(GAP); send_frame_x(B115, B115, 8'h01, 8'h00, 32'd0, 8'h00, 4);
    recv_frame(B115, 20000);
    chk("REQ-TH-8", !rp_ok && rf[0] !== 8'h3C, "truncated frame: no reply");
    hread(B115, 8'h00);
    chk("REQ-TH-8", rp_ok && qdata == 32'h5448_0001, "after a truncated frame the decoder answers the next frame");
    hread(B115, 8'h0C);
    chk("REQ-TH-8", rp_ok && qdata[31:16] == r1[31:16] + 16'd1, "truncated frame counted (ERR_CNT high half)");
    // a 2 ms stall mid-frame (here 40 bit times, over the 20 allowed): the frame is abandoned, the rest is not a frame
    wclk(GAP); send_frame_x(B115, B115, 8'h01, 8'h00, 32'd0, 8'h00, 3);
    wclk(40 * B115); send_byte(B115, 8'h00); send_byte(B115, 8'h00); send_byte(B115, 8'h00); send_byte(B115, 8'h00); send_byte(B115, 8'h00);
    recv_frame(B115, 20000);
    chk("REQ-TH-8", !rp_ok && rf[0] !== 8'h3C, "stall mid-frame: no reply");
    hread(B115, 8'h00);
    chk("REQ-TH-8", rp_ok && qdata == 32'h5448_0001, "after a stall the decoder answers the next frame");
    // the line held low (a BREAK-like pulse): the decoder returns to hunting, and still arms afterwards
    h_rx = 1'b0; wclk(20000); h_rx = 1'b1;
    hread(B115, 8'h00);
    chk("REQ-TH-8", rp_ok && qdata == 32'h5448_0001, "after the line held low the decoder answers the next frame");
    // arming: a frame without an idle gap before it is not decoded, and does not even trigger
    hread(B115, 8'h0E); r1 = qdata;
    wclk(GAP); send_frame(B115, 8'h01, 8'h00, 32'd0);
    wclk(`ICLK / 2);                         // shorter than the arming gap
    fork
      send_frame(B115, 8'h01, 8'h00, 32'd0);
      recv_frame(B115, 20000);               // the reply to the first frame arrives while the second goes in
    join
    chk("REQ-TH-8", rp_ok, "the armed frame is answered");
    recv_frame(B115, 20000);
    chk("REQ-TH-8", !rp_ok && rf[0] !== 8'h3C, "no idle gap before the second frame: not decoded, no reply");
    hread(B115, 8'h0E);
    chk("REQ-TH-8", rp_ok && qdata == r1 + 32'd2, "no idle gap: TRIG_CNT counted the armed frame only (+1, plus this read)");

    // ---- REQ-TH-12: three baud rates ----
    begin : bauds
      integer bl [0:2];
      integer bi;
      bl[0] = B115; bl[1] = B921; bl[2] = B1M;
      for (bi = 0; bi < 3; bi = bi + 1) begin
        hread(bl[bi], 8'h00);
        chk("REQ-TH-12", rp_ok && qdata == 32'h5448_0001, "read ID at this bit time");
        hwrite(bl[bi], 8'h13, 32'hA5A5_0000 + bi);
        chk("REQ-TH-12", rp_ok && rf[1] == 8'h82, "write MBOX3 at this bit time");
        hread(bl[bi], 8'h13);
        chk("REQ-TH-12", rp_ok && qdata == 32'hA5A5_0000 + bi, "read back; the reply is at the same rate");
        hread(bl[bi], 8'h0F);
        chk("REQ-TH-12", rp_ok && (qdata > bl[bi] - 2) && (qdata < bl[bi] + 2), "RULER within a clock of the real bit time");
      end
    end
    // rate error: sync byte at the nominal rate, the rest 3 % fast or slow
    wclk(GAP); send_frame_x(B921, B921 * 103 / 100, 8'h01, 8'h00, 32'd0, 8'h00, 8); recv_frame(B921, 20000);
    chk("REQ-TH-12", rp_ok, "frame bytes 3 % slow after the sync byte (921600) decode");
    wclk(GAP); send_frame_x(B115, B115 * 97 / 100, 8'h01, 8'h00, 32'd0, 8'h00, 8); recv_frame(B115, 20000);
    chk("REQ-TH-12", rp_ok, "frame bytes 3 % fast after the sync byte (115200) decode");

    // ---- REQ-TH-10 (decoder side): the CPU sees at most the sync byte ----
    cpu_edges = 0;
    wclk(GAP);
    send_frame(B115, 8'h01, 8'h00, 32'd0);
    j = cpu_edges;
    recv_frame(B115, 20000);
    chk("REQ-TH-10", rp_ok && j == 2, "a full frame: the CPU sees two falling edges only (the sync byte 0x3C: its start bit and bit 6) and none for the other 8 bytes");

    // ---- REQ-TH-2: the override, per bit, atomic ----
    sw = 16'h0000; btn = 5'd0;
    n = 0;
    for (i = 0; i < 100; i = i + 1) begin
      sw = {1'b0, $random} & 16'h7FFF;      // SW15 down = REMOTE
      btn = $random;
      m16 = $random; v16 = $random; m5 = $random; v5 = $random;
      cpu_write(8'h10, {v16, m16});
      cpu_write(8'h14, {11'd0, v5, 11'd0, m5});
      wclk(6);
      expct = {(btn & ~m5) | (v5 & m5), sw[15], (sw[14:0] & ~m16[14:0]) | (v16[14:0] & m16[14:0])};
      if (eff !== expct) begin n = n + 1; $display("   mismatch sw=%h btn=%h m=%h v=%h -> %h want %h", sw, btn, m16, v16, eff, expct); end
      cpu_read(8'h18);
      if (cr[20:0] !== expct) n = n + 1;
    end
    chk("REQ-TH-2", n == 0, "100 random mask/value/physical: gpio_in and SW_EFF equal (phys & ~mask) | (val & mask)");
    // the same write over the frame interface
    n = 0;
    for (i = 0; i < 12; i = i + 1) begin
      sw = {1'b0, $random} & 16'h7FFF; m16 = $random; v16 = $random;
      hwrite(B1M, 8'h04, {v16, m16});
      wclk(6);
      expct = {5'd0, sw[15], (sw[14:0] & ~m16[14:0]) | (v16[14:0] & m16[14:0])};
      if (!rp_ok || eff[15:0] !== expct[15:0]) n = n + 1;
    end
    chk("REQ-TH-2", n == 0, "12 random writes of SW_OVR through frames: the effective inputs follow");
    // atomic: between two clock edges no mixed value appears
    cpu_write(8'h10, 32'h0); cpu_write(8'h14, 32'h0); btn = 5'd0;
    sw = 16'h0A5A; wclk(8);
    eff_old = eff;
    sampling = 1'b1; samp_bad = 0; samp_n = 0;
    eff_new = 21'h001555;
    cpu_write(8'h10, {16'h5555, 16'h3FFF});
    wclk(8);
    sampling = 1'b0;
    chk("REQ-TH-2", samp_bad == 0 && eff == eff_new && eff_new != eff_old && samp_n > 4, "a multi-bit change appears in one clock: every sample is the old or the new value");
    // SW15 is never overridden
    cpu_write(8'h10, 32'h0000_FFFF); sw[15] = 1'b0; wclk(6);
    chk("REQ-TH-2", eff[15] == 1'b0, "SW15 stays physical with its mask bit set (down)");
    cpu_write(8'h10, 32'h0000_0000); wclk(2);

    // ---- REQ-TH-19: LOCAL / REMOTE ----
    sw = 16'h0000; cpu_write(8'h10, 32'h0006_0006); wclk(6);
    chk("REQ-TH-19", remote && eff[2:1] == 2'b11, "SW15 down = REMOTE: override applies, LD15 signal on");
    hread(B1M, 8'h02);
    chk("REQ-TH-19", rp_ok && rf[2][7] == 1'b0 && qdata[5] == 1'b0, "REMOTE: reply addr bit 7 and STATUS.LOCAL are 0");
    sw[15] = 1'b1; wclk(6);
    chk("REQ-TH-19", !remote && eff[2:1] == 2'b00 && eff[15] == 1'b1, "SW15 up = LOCAL: gpio_in is the physical inputs, whatever the mask");
    hwrite(B1M, 8'h04, 32'h0018_0018);        // accepted and stored while LOCAL, no effect
    chk("REQ-TH-19", rp_ok && rf[1] == 8'h82 && rf[2][7] == 1'b1, "LOCAL: a write is accepted, the reply carries LOCAL=1");
    wclk(6);
    chk("REQ-TH-19", eff[4:3] == 2'b00, "LOCAL: the stored override has no effect");
    hread(B1M, 8'h02);
    chk("REQ-TH-19", rp_ok && qdata[5] == 1'b1 && rf[2][7] == 1'b1, "LOCAL: STATUS.LOCAL=1 and reply bit 7 set");
    hwrite(B1M, 8'h07, 32'd1); hread(B1M, 8'h0B);
    chk("REQ-TH-19", rp_ok && qdata[5] == 1'b1, "snapshot taken in LOCAL carries the LOCAL bit");
    // toggling SW15 with an override stored switches gpio_in within 3 clocks
    cpu_write(8'h10, 32'h0018_0018); sw[15] = 1'b1; wclk(8);
    @(negedge clk); sw[15] = 1'b0;
    n = 0; while (eff[4:3] !== 2'b11 && n < 10) begin @(posedge clk); #1; n = n + 1; end
    chk("REQ-TH-19", n <= 3, "SW15 down: the override reaches gpio_in within 3 clocks");
    @(negedge clk); sw[15] = 1'b1;
    n = 0; while (eff[4:3] !== 2'b00 && n < 10) begin @(posedge clk); #1; n = n + 1; end
    chk("REQ-TH-19", n <= 3, "SW15 up: the physical inputs return within 3 clocks");
    sw[15] = 1'b0; cpu_write(8'h10, 32'h0); wclk(6);

    // ---- REQ-TH-7: the snapshot is atomic ----
    perf_run = 1'b1; wclk(3);
    cpu_write(8'h1C, 32'd1);                  // capture while the counters run
    perf_run = 1'b0; wclk(2);
    seq0 = qdata;
    n = 0;
    r1 = 0;
    for (i = 0; i < 15; i = i + 1) begin
      hread(B1M, 8'h20 + i);
      if (!rp_ok) n = n + 1;
      if (i == 0) r1 = qdata; else if (qdata - i != r1) n = n + 1;
    end
    hread(B1M, 8'h0A);
    chk("REQ-TH-7", n == 0 && qdata == r1, "15 counters read in 15 frames, long after the capture: all one instant (word i = base + i), same instant as SNAP_CYCLE");
    hread(B1M, 8'h08);
    chk("REQ-TH-7", rp_ok && qdata == 32'h1234_5678, "SNAP_GPIO_OUT holds gpio_out at the capture");
    gout = 32'h8765_4321; hread(B1M, 8'h08);
    chk("REQ-TH-7", rp_ok && qdata == 32'h1234_5678, "reads return the shadow set, not the live value");
    hread(B1M, 8'h07); r2 = qdata;
    hwrite(B1M, 8'h07, 32'd1); hread(B1M, 8'h07);
    chk("REQ-TH-7", rp_ok && qdata == r2 + 1, "SNAP_SEQ increments per capture");
    hread(B1M, 8'h08);
    chk("REQ-TH-7", rp_ok && qdata == 32'h8765_4321, "the second capture sees the new gpio_out");
    bstat = 2'd1; hwrite(B1M, 8'h07, 32'd1); hread(B1M, 8'h0B);
    chk("REQ-TH-7", rp_ok && qdata[3:2] == 2'd1, "SNAP_STATUS carries boot_status");
    bstat = 2'd0;
    cpu_write(8'h1C, 32'd1); cpu_read(8'h80);
    chk("REQ-TH-7", cr + 0 !== 32'dx, "the CPU can capture and read through the bus");

    // ---- REQ-TH-3 and REQ-TH-6: reset behaviour ----
    cpu_write(8'h10, 32'h0006_0006); cpu_write(8'h0C, 32'hCAFE_0001); cpu_write(8'h40, 32'h1111_1111);
    hold_clks = 0;
    hwrite(B1M, 8'h01, 32'h0000_0003);        // UART_EN kept, SOFT_RESET
    chk("REQ-TH-6", hold_clks == 16 && !soc_hold, "SOFT_RESET held the SoC in reset for exactly 16 clocks and self-cleared");
    hread(B1M, 8'h01);
    chk("REQ-TH-6", rp_ok && qdata == 32'h1, "CTRL reads back 1: SOFT_RESET self-cleared, UART_EN still set");
    cpu_read(8'h10);
    chk("REQ-TH-3", cr == 32'h0006_0006, "a soft reset does not clear the override");
    cpu_read(8'h0C);
    chk("REQ-TH-6", cr == 32'hCAFE_0001, "MODE survives a soft reset");
    cpu_read(8'h40);
    chk("REQ-TH-6", cr == 32'h0, "MBOX is cleared by a soft reset");
    hwrite(B1M, 8'h01, 32'h0000_0005);        // HOLD
    wclk(4);
    chk("REQ-TH-6", soc_hold, "HOLD holds the SoC in reset while 1");
    hread(B1M, 8'h02);
    chk("REQ-TH-6", rp_ok && qdata[0] == 1'b1, "STATUS.IN_RESET is 1 under HOLD, and the harness answers");
    hwrite(B1M, 8'h01, 32'h0000_0001);
    wclk(4);
    chk("REQ-TH-6", !soc_hold, "HOLD cleared releases the SoC");
    // the override is cleared by a board reset only
    @(negedge clk); rst_n = 1'b0; #25 rst_n = 1'b1; wclk(6);
    cpu_read(8'h10);
    chk("REQ-TH-3", cr == 32'h0 && eff[15:0] == sw, "after a board reset the mask is 0 and every effective bit equals the physical one");
    // UART_EN: a frame can clear it, only the CPU or a board reset sets it again
    hwrite(B1M, 8'h01, 32'h0000_0000);
    chk("REQ-TH-8", rp_ok && rf[1] == 8'h82, "CTRL = 0 is answered (the echo), then the decoder is off");
    wclk(GAP); send_frame(B1M, 8'h01, 8'h00, 32'd0); recv_frame(B1M, 20000);
    chk("REQ-TH-8", !rp_ok && rf[0] !== 8'h3C, "UART_EN = 0: no frame is decoded");
    cpu_read(8'h04);
    chk("REQ-TH-8", cr[0] == 1'b0, "UART_EN reads 0");
    cpu_write(8'h04, 32'h1);
    hread(B1M, 8'h00);
    chk("REQ-TH-8", rp_ok && qdata == 32'h5448_0001, "the CPU sets UART_EN again; the decoder answers");

    // ---- REQ-TH-13: the CPU writes first when both write in the same clock ----
    begin : conflict
      reg [31:0] seen;
      fork
        begin
          wclk(GAP); send_frame(B1M, 8'h02, 8'h03, 32'h0000_2222);
        end
        begin
          wait (dut.st == 4'd10);             // the host's request is about to execute
          @(negedge clk); c_addr = 8'h0C; c_wdata = 32'h0000_1111; c_wr = 1'b1;
          @(posedge clk); #1 seen = dut.mode_r;
          @(negedge clk); c_wr = 1'b0;
          wclk(2);
        end
      join
      chk("REQ-TH-13", seen == 32'h0000_1111 && dut.mode_r == 32'h0000_2222, "same-clock writes: the CPU's write applied first, the host's one clock later");
      recv_frame(B1M, 20000);
      chk("REQ-TH-13", rp_ok && rf[1] == 8'h82, "the host's write is still answered");
    end
    cpu_write(8'h40, 32'h0BAD_CAFE); hread(B1M, 8'h10);
    chk("REQ-TH-13", rp_ok && qdata == 32'h0BAD_CAFE, "MBOX0 written by the CPU is read by the host");
    hwrite(B1M, 8'h11, 32'h600D_F00D); cpu_read(8'h44);
    chk("REQ-TH-13", cr == 32'h600D_F00D, "MBOX1 written by the host is read by the CPU");

    // ---- REQ-TH-11: listen before talk ----
    // a busy line: the reply waits for 20 bit times of idle after the line is released
    begin : lbt
      integer t_rel, t_start;
      wclk(GAP);
      tl = 1'b0;                                // the line is held busy (low) while the request goes in and after
      send_frame(B1M, 8'h01, 8'h00, 32'd0);
      wclk(2000);
      tl = 1'b1; t_rel = $time;
      t_start = 0;
      @(negedge h_txw);
      t_start = $time;
      chk("REQ-TH-11", (t_start - t_rel) >= 20 * B1M * 20 && (t_start - t_rel) < (20 * B1M + 100) * 20, "a reply waits 20 bit times of idle line, then starts");
      recv_byte(B1M, 10);                       // (consumed the start: resynchronise by reading the rest as a frame is not needed)
      wclk(20000);
    end
    // a line that stays busy: the reply is dropped (no corrupted byte), REPLY_DROPPED is set, cleared on read
    begin : giveup
      wclk(GAP);
      hedges = 0;
      tl = 1'b0;
      send_frame(B1M, 8'h01, 8'h00, 32'd0);
      wclk(210000);
      tl = 1'b1; wclk(200);
      chk("REQ-TH-11", hedges == 0, "a line busy for more than the give-up time: the harness never drives the line");
      hread(B1M, 8'h02);
      chk("REQ-TH-11", rp_ok && qdata[4] == 1'b1, "REPLY_DROPPED is set");
      hread(B1M, 8'h02);
      chk("REQ-TH-11", rp_ok && qdata[4] == 1'b0, "REPLY_DROPPED is cleared by reading STATUS");
    end

`ifdef STREAM
    // a stream like the STFT build's: 143-byte frames at 1 Mbaud, one every 3.28 ms; 1000 reads, each answered intact within 3 tries
    begin : stream
      integer attempts, worst, tot, k;
      reg run;
      run = 1'b1; attempts = 0; worst = 0; tot = 0; ok_cnt = 0;
      fork
        begin : sgen
          integer q, b;
          reg [7:0] d;
          while (run) begin
            for (q = 0; q < 143; q = q + 1) begin
              d = (q == 0) ? 8'hA5 : (q == 1) ? 8'h5A : $random;
              tl = 1'b0; #(B1M * 20);
              for (b = 0; b < 8; b = b + 1) begin tl = d[b]; #(B1M * 20); end
              tl = 1'b1; #(B1M * 20);
            end
            wclk(164000 - 143 * 10 * B1M);
          end
        end
        begin
          wclk(5000);
          for (k = 0; k < `NSTREAM; k = k + 1) begin
            attempts = 0; rp_ok = 1'b0;
            while (!rp_ok && attempts < 6) begin
              wclk(GAP);
              send_frame(B1M, 8'h01, 8'h00, 32'd0);
              recv_frame_scan(B1M, 300000);
              if (rp_ok && {rf[6], rf[5], rf[4], rf[3]} != 32'h5448_0001) rp_ok = 1'b0;
              attempts = attempts + 1;
            end
            tot = tot + attempts;
            if (k % 100 == 99) $display("   [th-unit] stream: %0d reads done, %0d attempts so far (t=%0t)", k + 1, tot, $time);
            if (attempts > worst) worst = attempts;
            if (rp_ok && attempts <= 3) ok_cnt = ok_cnt + 1;
          end
          run = 1'b0;
        end
      join
      $display("   [th-unit] stream: %0d reads, %0d answered intact within 3 attempts, worst %0d attempts, %0d attempts in all", `NSTREAM, ok_cnt, worst, tot);
      chk("REQ-TH-11", ok_cnt == `NSTREAM, "all reads with the STFT-like stream running: all answered intact within 3 attempts");
    end
`endif

    $display("TH-UNIT: pass=%0d fail=%0d", npass, nfail);
    $finish;
  end

  initial begin #2000000000; $display("TH-UNIT: TIMEOUT pass=%0d fail=%0d", npass, nfail); $finish; end
endmodule
