// tb_kem_uart.v — the Nexys A7 top level with the host on the other end of the UART, played by host.py.
//
// The board's UART RX pin is driven from a file the host appends to (+rx=<file>, raw bytes), and the board's
// TX pin is decoded into a file the host reads (+tx=<file>, one two-digit hex byte per line, flushed per byte),
// at the board's own baud rate (-DDIV, as board/sim.sh: 433 is 115200 baud at 50 MHz). The real UART RTL
// (rtl/periph/uart.v) does the serial framing on both sides of the exchange; nothing in this file knows the
// protocol. The input file is polled (never blocked on) while the UART is idle, so the board keeps running
// whatever the host is doing. The run ends when the host stops it, or at +maxcycles=<n> core clocks.
// Build and run: fpga/kem/sim.sh (host.py --sim does it).
`timescale 1ns/1ps
`ifndef DIV
`define DIV 15
`endif
module tb_kem_uart;
  reg clk100 = 0;
  always #5 clk100 = ~clk100;
  reg        rst_btn_n = 1;
  wire [15:0] led;
  wire [7:0] an;
  wire ca, cb, cc, cd, ce, cf, cg, dp;
  wire uart_tx;
  reg  uart_rx = 1'b1;

  nexys_a7_top #(.USE_MMCM(0), .MEM_DEPTH(32768), .INIT_FILE(`HEX), .UART_CLK_DIV(`DIV)) dut (
    .CLK100MHZ(clk100), .CPU_RESETN(rst_btn_n), .SW(16'h0000),
    .BTNC(1'b0), .BTNU(1'b0), .BTNL(1'b0), .BTNR(1'b0), .BTND(1'b0),
    .LED(led), .CA(ca), .CB(cb), .CC(cc), .CD(cd), .CE(ce), .CF(cf), .CG(cg), .DP(dp), .AN(an),
    .UART_TXD_IN(uart_rx), .UART_RXD_OUT(uart_tx));

  localparam real BIT = (`DIV + 1) * 20.0;     // 50 MHz core clock: DIV = 433 is 115200 baud
  integer ntx = 0, maxlat = 0, t_set = 0;
  integer ftx, frx, pos, c, k, kr;
  reg [7:0] b;
  reg [1023:0] rxname, txname;

  initial begin
    if (!$value$plusargs("rx=%s", rxname) || !$value$plusargs("tx=%s", txname)) begin
      $display("[tb] need +rx=<file> and +tx=<file>"); $finish;
    end
    ftx = $fopen(txname, "w");
    pos = 0;
    #1000 rst_btn_n = 0;
    #2000 rst_btn_n = 1;
  end

  // Board -> host: decode the board's TX line as a UART receiver would.
  always begin
    wait (dut.rst_n === 1'b1 && uart_tx === 1'b1);   // not on the X before reset
    @(negedge uart_tx);
    #(BIT * 1.5);
    for (k = 0; k < 8; k = k + 1) begin b[k] = uart_tx; #BIT; end
    $fwrite(ftx, "%02x\n", b); $fflush(ftx); ntx = ntx + 1;
  end

  // Host -> board: poll the input file; when it has a byte beyond the ones sent, send it as one 8N1 frame.
  reg got = 0;
  always begin
    #(BIT * (got ? 4 : 32));      // poll quickly after a byte (a burst), lazily when the file is idle
    got = 0;
    if (dut.rst_n === 1'b1 && ntx >= 8) begin
    frx = $fopen(rxname, "rb");
    if (frx != 0) begin
      c = $fseek(frx, pos, 0);
      c = $fgetc(frx);
      $fclose(frx);
      if (c >= 0 && c <= 255) begin
        pos = pos + 1;
        got = 1;
        uart_rx = 1'b0; #BIT;
        for (kr = 0; kr < 8; kr = kr + 1) begin uart_rx = c[kr]; #BIT; end
        uart_rx = 1'b1; #BIT;
      end
    end
    end
  end

  // how long a received byte waits before the core reads it (it must stay under one byte time)
  always @(posedge dut.u_soc.u_uart.rx_valid) t_set = $time;
  always @(negedge dut.u_soc.u_uart.rx_valid) if (($time - t_set) / 20 > maxlat) maxlat = ($time - t_set) / 20;
  integer maxcyc;
  initial begin
    if (!$value$plusargs("maxcycles=%d", maxcyc)) maxcyc = 100000000;
    #(maxcyc * 20.0);
    $display("[tb] maxcycles reached; bytes sent to board %0d, longest wait for the core to read a byte %0d cycles, UART rx_overrun %b", pos, maxlat, dut.u_soc.u_uart.rx_overrun); $fflush; $finish;
  end
endmodule
