// tb_nexys_a7_secboot.v — the Nexys A7 top level with secure boot (SECBOOT_GATE = 1, the ROM at 0x8000_0000, reset
// PC in the ROM): records boot_status, the RGB LEDs, the LEDs, the 7-segment digits and the UART lines.
// Build: see board/sim_secboot.sh (-DHEX image.hex  -DFUSE 256'h<digest>  -DDIV=15).
`timescale 1ns/1ps
`ifndef DBG
`define DBG 0
`endif
`ifndef SW15
`define SW15 0
`endif
`ifndef DIV
`define DIV 433
`endif
module tb_nexys_a7_secboot;
  reg clk100 = 0;
  always #5 clk100 = ~clk100;
  reg        rst_btn_n = 1;
  reg [15:0] sw = 16'h0000;
  initial if (`SW15) sw[15] = 1;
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

  localparam real BIT = (`DIV + 1) * 20.0;
  reg [7:0] b; integer k; integer lines;
  initial lines = 0;
  always begin
    @(negedge uart_tx);
    #(BIT * 1.5);
    for (k = 0; k < 8; k = k + 1) begin b[k] = uart_tx; #BIT; end
    if (b == "\n") lines = lines + 1;
    if (b != 8'h0d) $write("%c", b);
    if (`DBG) $display(" [%0t b=%h]", $time, b);
    $fflush;
  end

  // the display: decode the multiplexed segments back into the four hex digits
  function [3:0] dec(input [6:0] s);   // s = {g,f,e,d,c,b,a}, 1 = lit
    case (s)
      7'b0111111: dec = 0;  7'b0000110: dec = 1;  7'b1011011: dec = 2;  7'b1001111: dec = 3;
      7'b1100110: dec = 4;  7'b1101101: dec = 5;  7'b1111101: dec = 6;  7'b0000111: dec = 7;
      7'b1111111: dec = 8;  7'b1101111: dec = 9;  7'b1110111: dec = 10; 7'b1111100: dec = 11;
      7'b0111001: dec = 12; 7'b1011110: dec = 13; 7'b1111001: dec = 14; default: dec = 15;
    endcase
  endfunction
  // raw segment pattern seen on each digit (banner check)
  reg [6:0] raw [0:7]; integer q;
  always @(posedge dut.clk) for (q = 0; q < 8; q = q + 1) if (an[q] == 1'b0) raw[q] <= ~{cg, cf, ce, cd, cc, cb, ca};
  // expected patterns. The application of the genuine image writes the running-demo code "d6" (0x2000_0410); the
  // tampered image never runs it, so there is no code. Banner without a code: " 8AU32P "; with it: "8AU32Pd6".
  // Hex mode without a code: digits 7..4 are not scanned; with it: 7..6 = "d6", 5..4 blank.
  localparam [6:0] G_D = 7'b1011110, G_6 = 7'b1111101;
  reg [6:0] exp [0:7]; integer bad; reg has_code;
  task set_expect;
    begin
      has_code = (dut.boot_status == 2'd1);
      if (`SW15) begin
        if (has_code) begin
          exp[7] = 7'b1111111; exp[6] = 7'b1110111; exp[5] = 7'b0111110; exp[4] = 7'b1001111;
          exp[3] = 7'b1011011; exp[2] = 7'b1110011; exp[1] = G_D;        exp[0] = G_6;
        end else begin
          exp[7] = 7'b0000000; exp[6] = 7'b1111111; exp[5] = 7'b1110111; exp[4] = 7'b0111110;
          exp[3] = 7'b1001111; exp[2] = 7'b1011011; exp[1] = 7'b1110011; exp[0] = 7'b0000000;
        end
      end else begin
        exp[7] = G_D; exp[6] = G_6; exp[5] = 7'b0000000; exp[4] = 7'b0000000;
      end
    end
  endtask
  reg [15:0] shown;
  always @(posedge dut.clk) case (an[3:0])
    4'b1110: shown[3:0]   <= dec(~{cg, cf, ce, cd, cc, cb, ca});
    4'b1101: shown[7:4]   <= dec(~{cg, cf, ce, cd, cc, cb, ca});
    4'b1011: shown[11:8]  <= dec(~{cg, cf, ce, cd, cc, cb, ca});
    4'b0111: shown[15:12] <= dec(~{cg, cf, ce, cd, cc, cb, ca});
    default: ;
  endcase

  initial begin
    #1000 rst_btn_n = 0;
    #2000 rst_btn_n = 1;
  end
  initial begin
    wait (dut.rst_n === 1'b1);
    $display("[tb] reset released; boot_status=%0d", dut.boot_status);
    wait (lines >= 1);                         // the ROM's line (BOOT or REFUSED)
    #(BIT * 10 * 40);                          // time for the application's two lines, if it runs
    #2000000;                                  // and for the display to be scanned
    if (`SW15) #6000000;                       // the banner takes 2^18 clocks (5.2 ms) to visit all eight digits
    $display("[tb] boot_status=%0d  LD16 R/G/B=%b%b%b  LD17 R/G/B=%b%b%b  LED[15:0]=%h  display=%h  uart_lines=%0d",
             dut.boot_status, r16, g16, b16, r17, g17, b17, led, shown, lines);
    set_expect;
    bad = 0;
    if (`SW15) begin
      for (q = 0; q < 8; q = q + 1) if (raw[q] !== exp[q]) bad = bad + 1;
      $display("[tb] banner SW15=1: AN/segments per digit 7..0 = %b %b %b %b %b %b %b %b  -> %s",
               raw[7], raw[6], raw[5], raw[4], raw[3], raw[2], raw[1], raw[0],
               bad == 0 ? (has_code ? "MATCH \"8AU32Pd6\"" : "MATCH \" 8AU32P \"") : "MISMATCH");
      $display("[tb] AN now %b", an);
    end else begin
      if (has_code) begin
        for (q = 4; q < 8; q = q + 1) if (raw[q] !== exp[q]) bad = bad + 1;
        $display("[tb] hex mode SW15=0: digits 7..4 = %b %b %b %b, digits 3..0 = %h  -> %s", raw[7], raw[6], raw[5], raw[4],
                 shown, bad == 0 ? "MATCH \"d6  \" + hex" : "MISMATCH");
      end else begin
        if (an[7:4] !== 4'b1111) bad = 1;
        $display("[tb] hex mode SW15=0, no code: digits 7..4 off (AN[7:4]=%b)  -> %s", an[7:4], bad == 0 ? "MATCH" : "MISMATCH");
      end
    end
    $finish;
  end
  initial begin #400000000 $display("[tb] TIMEOUT boot_status=%0d lines=%0d", dut.boot_status, lines); $finish; end
endmodule
