// tb_nexys_a7_top.v — the Nexys A7 top level in simulation: the board's reset gating, the UART at
// 115200 baud (decoded here as the host would), the LEDs and the 7-segment display.
// Build: iverilog -g2005 -DHEX=\"board/sw/build/bringup.hex\" ... ; the run ends at the UART line "DONE".
`timescale 1ns/1ps
`ifndef DIV
`define DIV 433
`endif
module tb_nexys_a7_top;
  reg clk100 = 0;
  always #5 clk100 = ~clk100;
  reg        rst_btn_n = 1;
  reg [15:0] sw = 16'h0000;
  wire [15:0] led;
  wire [7:0] an;
  wire ca, cb, cc, cd, ce, cf, cg, dp;
  wire uart_tx;

  nexys_a7_top #(.USE_MMCM(0), .MEM_DEPTH(32768), .INIT_FILE(`HEX), .UART_CLK_DIV(`DIV)) dut (
    .CLK100MHZ(clk100), .CPU_RESETN(rst_btn_n), .SW(sw),
    .BTNC(1'b0), .BTNU(1'b0), .BTNL(1'b0), .BTNR(1'b0), .BTND(1'b0),
    .LED(led), .CA(ca), .CB(cb), .CC(cc), .CD(cd), .CE(ce), .CF(cf), .CG(cg), .DP(dp), .AN(an),
    .UART_TXD_IN(1'b1), .UART_RXD_OUT(uart_tx));

  // UART receiver. The default divisor (433) is 115200 baud at 50 MHz; the simulation uses a faster one
  // (-DDIV=15) to keep the run short: the kernels' cycle counts do not depend on it.
  localparam real BIT = (`DIV + 1) * 20.0;     // 50 MHz core clock: DIV = 433 is 115200 baud
  reg [7:0] b; integer k; reg [8*80-1:0] line; integer n; reg done;
  initial begin n = 0; done = 0; line = 0; end
  always begin
    @(negedge uart_tx);
    #(BIT * 1.5);
    for (k = 0; k < 8; k = k + 1) begin b[k] = uart_tx; #BIT; end
    $write("%c", b); $fflush;
    if (b == "\n") begin
      if (line[39:0] == 40'h444F4E450D) done = 1;
      line = 0;
    end else line = {line[8*79-1:0], b};
  end

  initial begin
    #1000 rst_btn_n = 0;
    #2000 rst_btn_n = 1;
  end
  reg [63:0] t0;
  initial begin
    wait (dut.rst_n === 1'b1);
    t0 = $time;
    $display("[tb] reset released at %0t ns", t0); $fflush;
    wait (done);
    #20000;
    $display("[tb] DONE seen; LED=%h  display digits=%h", led, dut.u_soc.gpio_out[31:16]);
    $finish;
  end
  initial begin #200000000 $display("[tb] TIMEOUT"); $finish; end
endmodule
