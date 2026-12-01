// tb_nexys_a7_code.v — directed test of the running-demo code on the Nexys A7 7-segment display (rtl/board/nexys_a7_top.v).
// The tampered secure-boot image is only a quiet CPU (the ROM refuses and idles). The testbench drives the dashboard
// write channel by hand (force on dash_addr/dash_wr/dash_wdata) to write the code register at dash address 0x10 and
// checks the segment pattern seen on every digit: banner (SW15 up) and hex mode (SW15 down), with and without a code.
// Build: board/sim_code.sh   (-DHEX image.hex  -DFUSE 256'h<digest>  -DDIV=15)
`timescale 1ns/1ps
`ifndef DIV
`define DIV 15
`endif
module tb_nexys_a7_code;
  reg clk100 = 0;
  always #5 clk100 = ~clk100;
  reg        rst_btn_n = 1;
  reg [15:0] sw = 16'h0000;
  wire [15:0] led;
  wire [7:0] an;
  wire ca, cb, cc, cd, ce, cf, cg, dp;
  wire uart_tx;
  wire r16, g16, b16, r17, g17, b17;

  nexys_a7_top #(.USE_MMCM(0), .MEM_DEPTH(32768), .INIT_FILE(`HEX), .UART_CLK_DIV(`DIV),
                 .SECBOOT_GATE(1'b1), .FUSE_HASH(`FUSE), .RESET_PC(32'h8000_0000)) dut (
    .CLK100MHZ(clk100), .CPU_RESETN(rst_btn_n), .SW(sw),
    .BTNC(1'b0), .BTNU(1'b0), .BTNL(1'b0), .BTNR(1'b0), .BTND(1'b0),
    .LED(led), .LED16_R(r16), .LED16_G(g16), .LED16_B(b16), .LED17_R(r17), .LED17_G(g17), .LED17_B(b17),
    .CA(ca), .CB(cb), .CC(cc), .CD(cd), .CE(ce), .CF(cf), .CG(cg), .DP(dp), .AN(an),
    .UART_TXD_IN(1'b1), .UART_RXD_OUT(uart_tx));

  // raw segment pattern seen on each digit; cleared before each check so a stale digit cannot match
  reg [6:0] raw [0:7]; integer q;
  always @(posedge dut.clk) for (q = 0; q < 8; q = q + 1) if (an[q] == 1'b0) raw[q] <= ~{cg, cf, ce, cd, cc, cb, ca};

  localparam [6:0] BL = 7'b0000000, S8 = 7'b1111111, SA = 7'b1110111, SU = 7'b0111110, S3 = 7'b1001111,
                   S2 = 7'b1011011, SP = 7'b1110011, SD = 7'b1011110, S6 = 7'b1111101, S1 = 7'b0000110,
                   SS = 7'b1101101, SO = 7'b1011100, ST = 7'b1111000, SB = 7'b1111100, SUL = 7'b0011100,
                   DASH = 7'b1000000, S0 = 7'b0111111, S9 = 7'b1101111;
  integer fails = 0, checks = 0;

  task write_code(input [15:0] v);
    begin
      @(posedge dut.clk);
      force dut.dash_addr = 8'h10; force dut.dash_wdata = {16'd0, v}; force dut.dash_wr = 1'b1;
      @(posedge dut.clk);
      release dut.dash_wr; release dut.dash_addr; release dut.dash_wdata;
      @(posedge dut.clk);
    end
  endtask

  // check: wait for a full scan (two periods of 2^18 clocks), then compare the eight digits d7..d0
  task check(input [159:0] name, input sel_hex_off, input [6:0] d7, d6, d5, d4, d3, d2, d1, d0);
    reg [6:0] e [0:7]; integer ok;
    begin
      for (q = 0; q < 8; q = q + 1) raw[q] = 7'bxxxxxxx;
      repeat (2 * 262144 + 100) @(posedge dut.clk);
      e[7] = d7; e[6] = d6; e[5] = d5; e[4] = d4; e[3] = d3; e[2] = d2; e[1] = d1; e[0] = d0;
      ok = 1;
      for (q = 0; q < 8; q = q + 1) if (raw[q] !== e[q]) ok = 0;
      checks = checks + 1;
      if (!ok) fails = fails + 1;
      $display("[tb] %0s: digits 7..0 = %b %b %b %b %b %b %b %b  -> %s", name, raw[7], raw[6], raw[5], raw[4], raw[3],
               raw[2], raw[1], raw[0], ok ? "PASS" : "FAIL");
    end
  endtask

  initial begin
    #1000 rst_btn_n = 0;
    #2000 rst_btn_n = 1;
  end
  initial begin
    wait (dut.rst_n === 1'b1);
    repeat (400000) @(posedge dut.clk);                  // the ROM has refused and idles; the display shows dEAD
    // banner, no code
    sw[15] = 1;
    check("banner, no code      ", 0, BL, S8, SA, SU, S3, S2, SP, BL);
    // banner with codes
    write_code({"d", "6"});
    check("banner, code d6      ", 0, S8, SA, SU, S3, S2, SP, SD, S6);
    write_code({"S", "o"});
    check("banner, code So      ", 0, S8, SA, SU, S3, S2, SP, SS, SO);
    write_code({"S", "t"});
    check("banner, code St      ", 0, S8, SA, SU, S3, S2, SP, SS, ST);
    write_code({"d", "1"});
    check("banner, code d1      ", 0, S8, SA, SU, S3, S2, SP, SD, S1);
    write_code({"b", "u"});
    check("banner, code bu      ", 0, S8, SA, SU, S3, S2, SP, SB, SUL);
    write_code({"d", "0"});
    check("banner, code d0      ", 0, S8, SA, SU, S3, S2, SP, SD, S0);
    write_code({"9", "?"});
    check("banner, code 9 and ? ", 0, S8, SA, SU, S3, S2, SP, S9, DASH);
    write_code({"d", "3"});
    // hex mode with code: the gate shows dEAD on 3..0
    sw[15] = 0;
    check("hex mode, code d3    ", 0, SD, S3, BL, BL, SD, 7'b1111001, SA, SD);
    // code cleared (a write of 0): back to the plain layouts
    write_code(16'd0);
    sw[15] = 1;
    check("banner, code cleared ", 0, BL, S8, SA, SU, S3, S2, SP, BL);
    $display("[tb] %0d checks, %0d failed -> %s", checks, fails, fails == 0 ? "ALL PASS" : "FAIL");
    $finish;
  end
  initial begin #900000000 $display("[tb] TIMEOUT"); $finish; end
endmodule
