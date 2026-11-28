`timescale 1ns / 1ps
// ============================================================================
// uart_feed.v - types characters into the SoC's UART RX pin (rtos/run_rtl.sh)
// ============================================================================
// A second top-level module compiled beside tests/isa/tb_isa.v, which holds the
// pin as the reg uart_rx. Plusargs:
//   +feed=<text>        the characters to send (default none: the pin stays idle)
//   +feed_start=<cyc>   clock cycle of the first start bit (default 250000)
//   +feed_gap=<cyc>     cycles from one start bit to the next (default 60000)
// 8N1 at the UART's own divider: a bit lasts (clk_div + 1) clocks of 10 ns.
// ============================================================================
module uart_feed;

  reg [8*32-1:0] text;
  integer start, gap, n, i, j, period;
  reg [7:0] b;

  initial begin
    if (!$value$plusargs("feed=%s", text)) text = 0;
    if (!$value$plusargs("feed_start=%d", start)) start = 250000;
    if (!$value$plusargs("feed_gap=%d", gap)) gap = 60000;
    n = 0;
    for (i = 0; i < 32; i = i + 1) if (text[8*i +: 8] != 0) n = i + 1;
    #(10.0 * start);
    for (j = n - 1; j >= 0; j = j - 1) begin       // $value$plusargs %s packs the first character in the high byte
      b = text[8*j +: 8];
      period = (tb_isa.dut.u_uart.clk_div + 1) * 10;
      tb_isa.uart_rx = 1'b0;                       // start bit
      #(period);
      for (i = 0; i < 8; i = i + 1) begin
        tb_isa.uart_rx = b[i];
        #(period);
      end
      tb_isa.uart_rx = 1'b1;                       // stop bit, then idle until the next character
      #(10.0 * gap - 10.0 * period);
    end
  end

endmodule
