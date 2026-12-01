// tb_harness_top.v — the board top level (nexys_a7_top, HARNESS_EN = 1, the real CPU, UART and harness) driven through its pins.
//   -DT_PROG   the program fw/th_prog.c: MMIO (REQ-TH-13), the override seen by the core (REQ-TH-2, 19), soft reset and hold
//              (REQ-TH-6), three baud rates at the top level (REQ-TH-12)
//   -DT_HUNG   the program fw/th_hung.c, a CPU hung with interrupts off: the harness still answers (REQ-TH-9)
//   -DT_LOADER the soak build's ROM: the loader protocol next to harness frames (REQ-TH-10), override + soft reset in place of a
//              switch flip and BREAK reset (REQ-TH-3, 6)
// -DHEX="<hex>" the SRAM image; -DICLK=<n> the idle gap (default 3000). Prints PASS/FAIL lines and "TH-TOP: pass=N fail=M".
`timescale 1ns/1ps
`ifndef ICLK
`define ICLK 3000
`endif
module tb_harness_top;
  reg clk100 = 1'b0;
  always #5 clk100 = ~clk100;
  reg rst_btn_n = 1'b1;
  reg [15:0] sw = 16'h0000;
  reg [4:0]  btn = 5'd0;
  wire [15:0] led;
  wire [7:0] an;
  wire ca, cb, cc, cd, ce, cf, cg, dp;
  wire led16r, led16g, led16b, led17r, led17g, led17b;
  wire [3:0] vr, vg, vb;
  wire vhs, vvs, mclk, mlrsel, audpwm, audsd;
  reg  h_rx = 1'b1;
  wire h_txw;
  integer npass = 0, nfail = 0;

`ifdef T_LOADER
  localparam [31:0] RPC = 32'h8000_0000;
  localparam        SOAKB = 1'b1;
`else
  localparam [31:0] RPC = 32'h0000_0000;
  localparam        SOAKB = 1'b0;
`endif

  nexys_a7_top #(.USE_MMCM(0), .MEM_DEPTH(32768), .INIT_FILE(`HEX), .UART_CLK_DIV(16'd433), .RESET_PC(RPC),
                 .SOAK_BREAK_RESET(SOAKB), .DASH_EN(1'b0), .HARNESS_EN(1'b1), .HARNESS_IDLE_CLKS(`ICLK)) dut (
    .CLK100MHZ(clk100), .CPU_RESETN(rst_btn_n), .SW(sw),
    .BTNC(btn[0]), .BTNU(btn[1]), .BTNL(btn[2]), .BTNR(btn[3]), .BTND(btn[4]),
    .LED(led), .LED16_R(led16r), .LED16_G(led16g), .LED16_B(led16b), .LED17_R(led17r), .LED17_G(led17g), .LED17_B(led17b),
    .CA(ca), .CB(cb), .CC(cc), .CD(cd), .CE(ce), .CF(cf), .CG(cg), .DP(dp), .AN(an),
    .UART_TXD_IN(h_rx), .UART_RXD_OUT(h_txw),
    .VGA_R(vr), .VGA_G(vg), .VGA_B(vb), .VGA_HS(vhs), .VGA_VS(vvs), .M_CLK(mclk), .M_LRSEL(mlrsel), .M_DATA(1'b0),
    .AUD_PWM(audpwm), .AUD_SD(audsd));

  `include "th_bfm.vh"

  localparam GAP = `ICLK + 400;
  localparam B115 = 434, B921 = 54, B1M = 50;
  localparam HB = B1M;                      // the bit time of most host frames in this test (the slow Icarus top level: short frames)
  integer ntx = 0, nrst = 0;
  always @(posedge dut.u_soc.u_uart.tx_busy) ntx = ntx + 1;           // the CPU's own transmissions
  reg [7:0] last_tx = 8'h00;
  always @(posedge dut.u_soc.u_uart.tx_busy) begin #1 last_tx = dut.u_soc.u_uart.tx_shift; end
  always @(negedge dut.u_soc.rst_n) nrst = nrst + 1;
  integer cpu_tx_edges = 0;
  always @(negedge dut.tx_pre) cpu_tx_edges = cpu_tx_edges + 1;

  integer i, n, k, base;
  reg [31:0] r1, r2;

  task hread; input integer btc; input [7:0] a; begin xact(btc, GAP, 8'h01, a, 32'd0); end endtask
  task hwrite; input integer btc; input [7:0] a; input [31:0] d; begin xact(btc, GAP, 8'h02, a, d); end endtask

`ifdef T_LOADER
  // CPU-protocol (0xC3) frames: the soak loader
  task send_c3;                                   // type, payload bytes in pl[0..plen-1]; stall_at: idle for the harness' gap before this payload index (-1: none)
    input [7:0] ftype;
    input integer plen;
    input integer stall_at;
    reg [15:0] c;
    integer q;
    begin
      c = 16'hFFFF;
      c = crc16f(c, ftype); c = crc16f(c, plen[7:0]); c = crc16f(c, plen[15:8]);
      for (q = 0; q < plen; q = q + 1) c = crc16f(c, pl[q]);
      send_byte(B115, 8'hC3); send_byte(B115, ftype); send_byte(B115, plen[7:0]); send_byte(B115, plen[15:8]);
      for (q = 0; q < plen; q = q + 1) begin
        if (q == stall_at) wclk(`ICLK + 600);
        send_byte(B115, pl[q]);
      end
      send_byte(B115, c[7:0]); send_byte(B115, c[15:8]);
    end
  endtask
  reg [7:0] pl [0:127];
  reg [7:0] lf [0:127];
  integer lf_n, lf_ok;
  reg [15:0] got_crc;
  task recv_c3;                                   // a CPU frame: the type in lf[0], lf_n payload bytes in lf[1..]
    input integer tmo;
    integer q, len;
    reg [15:0] c;
    begin
      lf_ok = 0; lf_n = 0;
      recv_byte(B115, tmo);
      while (rok && rb != 8'hC3) recv_byte(B115, tmo);
      if (rok) begin
        recv_byte(B115, 20000); lf[0] = rb; c = crc16f(16'hFFFF, rb);
        recv_byte(B115, 20000); len = rb; c = crc16f(c, rb);
        recv_byte(B115, 20000); len = len + rb * 256; c = crc16f(c, rb);
        for (q = 0; q < len; q = q + 1) begin recv_byte(B115, 20000); lf[1 + q] = rb; c = crc16f(c, rb); end
        lf_n = len;
        recv_byte(B115, 20000); got_crc[7:0] = rb;
        recv_byte(B115, 20000); got_crc[15:8] = rb;
        lf_ok = (got_crc == c);
      end
    end
  endtask
`endif

  initial begin
    #1000 rst_btn_n = 1'b0;
    #2000 rst_btn_n = 1'b1;
    $display("[th-top] IDLE_CLKS=%0d", `ICLK);
`ifdef T_PROG
    // the program prints 'B', counts its starts in MODE, reads the harness by MMIO and copies GPIO_IN into MBOX1
    wait (ntx >= 1);                                // the program's first transmission (the UART's busy flag rose)
    wait (dut.u_soc.u_uart.tx_busy == 1'b0);
    chk("REQ-TH-13", last_tx == 8'h42, "the program's banner 'B' was sent by the CPU's UART (the line is shared with the harness)");
    wclk(2000);
    hread(HB, 8'h10);
    chk("REQ-TH-13", rp_ok && qdata == 32'h5448_0001, "MBOX0: the CPU read ID by MMIO at 0x2000_0800 and the host reads the same value");
    hread(HB, 8'h03);
    chk("REQ-TH-13", rp_ok && qdata == 32'd1, "MODE: written by the CPU (starts counter), read by the host");
    hread(HB, 8'h13);
    chk("REQ-TH-13", rp_ok && qdata == 32'h600D_0001, "MBOX3: the CPU wrote a value computed from MODE");

    // ---- the override as the core sees it (REQ-TH-2) and LOCAL/REMOTE (REQ-TH-19) ----
    sw = 16'h0000;
    hread(HB, 8'h11); chk("REQ-TH-2", rp_ok && qdata[20:0] == 21'd0, "no override: the core reads the physical inputs (all down)");
    hwrite(B921, 8'h04, 32'h0006_0006);
    wclk(2000); hread(HB, 8'h11);
    chk("REQ-TH-2", rp_ok && qdata[20:0] == 21'h000006, "SW1 and SW2 forced high through the harness: the core's GPIO_IN reads 0x6");
    chk("REQ-TH-19", led[15] == 1'b1 && led[2:1] == 2'b11, "REMOTE (SW15 down): LD15 lit, the program's LEDs echo the effective switches");
    hwrite(B921, 8'h05, 32'h0001_0001);            // button C held through BTN_OVR
    wclk(2000); hread(HB, 8'h11);
    chk("REQ-TH-2", rp_ok && qdata[20:0] == 21'h010006, "button C forced: the core reads bit 16");
    hwrite(B921, 8'h05, 32'h0);
    sw = 16'h0040; btn = 5'b00000;
    wclk(2000); hread(HB, 8'h11);
    chk("REQ-TH-2", rp_ok && qdata[20:0] == 21'h000046, "physical SW6 up, SW1 and SW2 forced: 0x46");
    sw = 16'h8040;                                  // SW15 up: LOCAL
    wclk(2000); hread(HB, 8'h11);
    chk("REQ-TH-19", rp_ok && qdata[20:0] == 21'h008040 && rf[2][7] == 1'b1, "SW15 up = LOCAL: the core reads the physical switches (override stored, not applied), reply has LOCAL");
    chk("REQ-TH-19", led[15] == 1'b0, "LOCAL: LD15 dark");
    sw = 16'h0040;
    wclk(2000); hread(HB, 8'h11);
    chk("REQ-TH-19", rp_ok && qdata[20:0] == 21'h000046 && rf[2][7] == 1'b0, "SW15 down again: the stored override applies");
    hwrite(HB, 8'h07, 32'd1);
    hread(HB, 8'h08);
    chk("REQ-TH-7", rp_ok && qdata[31:16] == 16'h00AB && qdata[6:0] == 7'h46, "snapshot: SNAP_GPIO_OUT carries the display value 0x00AB and the LEDs");
    hread(HB, 8'h09);
    chk("REQ-TH-7", rp_ok && qdata == 32'h46, "snapshot: SNAP_GPIO_IN = effective inputs");
    hread(HB, 8'h20);
    chk("REQ-TH-7", rp_ok && qdata > 32'd100, "snapshot: SNAP_PERF0 (minstret) of the running core");
    hwrite(HB, 8'h04, 32'h0);

    // ---- three baud rates at the top level (REQ-TH-12) with the CPU running ----
    hread(B921, 8'h00); chk("REQ-TH-12", rp_ok && qdata == 32'h5448_0001, "read ID at 921600 baud (bit time 54 clocks), CPU running");
    hread(B1M,  8'h00); chk("REQ-TH-12", rp_ok && qdata == 32'h5448_0001, "read ID at 1 Mbaud (bit time 50 clocks), CPU running");
    hread(B115, 8'h00); chk("REQ-TH-12", rp_ok && qdata == 32'h5448_0001, "read ID at 115200 baud, CPU running");

    // ---- soft reset: the core restarts, the harness does not (REQ-TH-6) ----
    hwrite(HB, 8'h04, 32'h0001_0001);            // an override in force across the reset
    base = ntx; r1 = nrst;
    wclk(GAP); send_frame(HB, 8'h02, 8'h01, 32'h3);   // CTRL: UART_EN kept, SOFT_RESET
    wclk(80000);
    chk("REQ-TH-6", nrst == r1 + 1 && ntx == base + 1, "SOFT_RESET: the SoC reset once and the program printed its banner again");
    hread(HB, 8'h03);
    chk("REQ-TH-6", rp_ok && qdata == 32'd2, "MODE survived the soft reset and the program counted its second start");
    hread(HB, 8'h13);
    chk("REQ-TH-6", rp_ok && qdata == 32'h600D_0002, "MBOX3 was cleared by the reset and rewritten by the restarted program");
    hread(HB, 8'h04);
    chk("REQ-TH-3", rp_ok && qdata == 32'h0001_0001, "the override is still in force after the soft reset");
    // HOLD
    base = ntx;
    hwrite(HB, 8'h01, 32'h5);                    // HOLD
    cpu_tx_edges = 0; wclk(30000);
    chk("REQ-TH-6", dut.u_soc.rst_n == 1'b0 && dut.soc_uart_tx == 1'b1, "HOLD: the SoC is in reset and its TX is idle high");
    hread(HB, 8'h02);
    chk("REQ-TH-6", rp_ok && qdata[0] == 1'b1, "HOLD: STATUS.IN_RESET = 1 and the harness answers");
    hread(B921, 8'h00); chk("REQ-TH-9", rp_ok && qdata == 32'h5448_0001, "the SoC held in reset: ID still readable at 921600");
    hwrite(HB, 8'h01, 32'h1);
    wclk(80000);
    chk("REQ-TH-6", dut.u_soc.rst_n == 1'b1 && ntx == base + 1, "HOLD released: the program restarts and prints its banner");
    hread(HB, 8'h03);
    chk("REQ-TH-6", rp_ok && qdata == 32'd3, "MODE counts the third start");
    // a board reset clears the override
    @(negedge clk100); rst_btn_n = 1'b0; #3000 rst_btn_n = 1'b1;
    wclk(60000);
    hread(HB, 8'h04);
    chk("REQ-TH-3", rp_ok && qdata == 32'h0, "a board reset (CPU_RESETN) clears the override mask");
    hread(HB, 8'h03);
    chk("REQ-TH-3", rp_ok && qdata == 32'd1, "and the harness' MODE register");
`endif
`ifdef T_HUNG
    wclk(20000);
    hread(HB, 8'h00);
    chk("REQ-TH-9", rp_ok && qdata == 32'h5448_0001, "CPU hung (interrupts off, infinite loop): read ID answered");
    hwrite(HB, 8'h04, 32'h0042_0042);
    hread(HB, 8'h06);
    chk("REQ-TH-9", rp_ok && qdata[15:0] == 16'h0042, "CPU hung: write SW_OVR and read SW_EFF through frames");
    hwrite(HB, 8'h01, 32'h5);
    hread(B921, 8'h02);
    chk("REQ-TH-9", rp_ok && qdata[0] == 1'b1, "CPU held in reset by HOLD: harness answers, IN_RESET = 1");
    hwrite(HB, 8'h01, 32'h1);
    hread(B1M, 8'h00);
    chk("REQ-TH-9", rp_ok && qdata == 32'h5448_0001, "released: still answering");
`endif
`ifdef T_LOADER
    sw = 16'h0000;                                  // SW14 down: the ROM idles with a text line
    recv_byte(B115, 600000);
    chk("REQ-TH-10", rok && rb == "s", "SW14 down: the ROM prints its idle line, no HELLO");
    wclk(500000);                                   // the rest of the ROM's line (about 80 characters, 7 ms at 115200)
    hread(B115, 8'h00);
    chk("REQ-TH-10", rp_ok && qdata == 32'h5448_0001, "harness frame with the loader ROM running");
    // override SW14 and soft reset: in place of a physical flip and a button press
    hwrite(B115, 8'h04, 32'h4000_4000);
    wclk(GAP); send_frame(B115, 8'h02, 8'h01, 32'h3);     // the reply may be lost against the ROM's HELLO: not waited for
    recv_frame(B115, 200000);                       // the harness' reply to the soft-reset write: it goes out before the ROM (which first hashes itself) says HELLO
    // The reply to the soft-reset write and the restarted ROM's first HELLO may overlap on the line (the ROM starts to talk within the
    // reply's 4 ms), and both are then damaged: not waited for. The host lets the line settle and pings, as soak.py's wait_hello does.
    wclk(400000);
    pl[0] = 0;
    send_c3(8'h00, 0, -1); recv_c3(2000000);
    chk("REQ-TH-6", lf_ok && lf[0] == 8'h80 && lf[4] == 8'h01, "SW14 forced high + soft reset: the ROM answers a PING with HELLO sw14 = 1 (no switch, no button)");
    // PING between harness frames
    hread(B115, 8'h00);
    chk("REQ-TH-10", rp_ok && qdata == 32'h5448_0001, "harness read between loader frames");
    pl[0] = 0;
    send_c3(8'h00, 0, -1); recv_c3(200000);
    chk("REQ-TH-10", lf_ok && lf[0] == 8'h80, "loader PING answered with HELLO as before");
    hread(B115, 8'h0E); r1 = qdata;
    // a LOAD with sync bytes (0x3C) inside the payload, sent continuously: the loader ACKs, the harness does not trigger
    pl[0] = 8'h00; pl[1] = 8'h40; pl[2] = 8'h00; pl[3] = 8'h80;
    for (i = 4; i < 64; i = i + 1) pl[i] = (i % 3 == 0) ? 8'h3C : i;
    send_c3(8'h10, 64, -1); recv_c3(400000);
    chk("REQ-TH-10", lf_ok && lf[0] == 8'h90, "LOAD with 0x3C bytes in the payload, no stall: ACKed by the loader");
    hread(B115, 8'h0E);
    chk("REQ-TH-10", rp_ok && qdata == r1 + 32'd1, "...and the harness did not trigger on them (TRIG_CNT +1 is this read only)");
    // the residual case: a 2 ms stall in the host's stream before a 0x3C payload byte. The harness triggers and eats 8 bytes; its CRC fails
    // (dropped silently, counted, no byte on TX); the loader loses 8 bytes and answers NAK after the host pads with zeros (as fpga/kem/host.py does)
    hread(B115, 8'h0C); r2 = qdata;
    pl[4] = 8'h3C; pl[5] = 8'h11; pl[6] = 8'h22;
    send_c3(8'h10, 64, 4);
    fork
      begin for (i = 0; i < 81; i = i + 1) send_byte(B115, 8'h00); end     // the zeros that finish the frame the loader is still waiting for
      recv_c3(400000);
    join
    chk("REQ-TH-10", lf_ok && lf[0] == 8'hFF && lf[1] == 8'h01, "stall before a 0x3C payload byte: detected, the loader answers NAK (bad CRC), nothing from the harness");
    recv_byte(B115, 20000);
    chk("REQ-TH-10", !rok, "no harness byte followed on TX");
    hread(B115, 8'h0C);
    chk("REQ-TH-10", rp_ok && qdata[15:0] == r2[15:0] + 16'd1, "the false trigger was counted in ERR_CNT (bad CRC, dropped)");
    send_c3(8'h10, 64, -1); recv_c3(400000);
    chk("REQ-TH-10", lf_ok && lf[0] == 8'h90, "the retry (no stall) is ACKed");
    // a BREAK (21 ms low) resets the SoC and does not clear the override
    hread(B115, 8'h04); r2 = qdata;
    h_rx = 1'b0; wclk(1100000); h_rx = 1'b1;
    recv_c3(3000000);
    chk("REQ-TH-3", lf_ok && lf[0] == 8'h80, "a serial BREAK reset the SoC (the ROM said HELLO again)");
    hread(B115, 8'h04);
    chk("REQ-TH-3", rp_ok && qdata == r2 && r2 == 32'h4000_4000, "the override survived the BREAK reset");
`endif
    $display("TH-TOP: pass=%0d fail=%0d", npass, nfail);
    $finish;
  end
  initial begin #3000000000; $display("TH-TOP: TIMEOUT pass=%0d fail=%0d", npass, nfail); $finish; end
endmodule
