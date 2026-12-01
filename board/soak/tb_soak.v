// tb_soak.v — the Nexys A7 top level in simulation with the host on the other end of the UART, played by soak.py --sim.
//
// Like fpga/kem/tb_kem_uart.v: the UART RX pin is driven from a file the host appends to (+rx=<file>, raw bytes), the
// TX pin is decoded into a file the host reads (+tx=<file>, one two-digit hex byte per line). The soak build's
// switches are set (SW14 up = the loader), the ROM is the SRAM's image (+HEX), the dashboard is left out (DASH_EN = 0:
// the picture is what makes the board top slow in Icarus) and the BREAK reset is in (SOAK_BREAK_RESET = 1).
// +brk=<file>: while that file's first byte is "1", the RX line is held low (a serial BREAK), so the host can reset the SoC.
// The run ends when the host stops it, or at +maxcycles=<n> core clocks.
`timescale 1ns/1ps
`ifndef DIV
`define DIV 15
`endif
`ifndef SW
`define SW 16'h4000
`endif
// HARNESS (-DHARNESS -DHICLK=<clocks>): the top level is built with HARNESS_EN = 1 and the idle gap HICLK (default 3000, shorter than the
// board's 100000 so the simulation is quick). +ctl=<file>: "<SW hex> <buttons hex>" sets the physical switches and buttons while
// the simulation runs. +idle=<file>: lines "<byte index> <microseconds>": before sending that byte of the host's stream, wait (the
// quiet time that arms the harness' decoder).
module tb_soak;
  reg clk100 = 0;
  always #5 clk100 = ~clk100;
  reg        rst_btn_n = 1;
  wire [15:0] led;
  wire [7:0] an;
  wire ca, cb, cc, cd, ce, cf, cg, dp;
  wire uart_tx;
  reg  uart_rx = 1'b1;
  reg  brk_hold = 1'b0;
  reg [15:0] sw_r = `SW;
  reg [4:0]  btn_r = 5'd0;
`ifdef HARNESS
`ifndef HICLK
`define HICLK 3000
`endif
  localparam HEN = 1'b1;
`else
  localparam HEN = 1'b0;
`define HICLK 100000
`endif

  nexys_a7_top #(.USE_MMCM(0), .MEM_DEPTH(32768), .INIT_FILE(`HEX), .UART_CLK_DIV(`DIV),
                 .RESET_PC(32'h8000_0000), .SOAK_BREAK_RESET(1'b1), .DASH_EN(1'b0),
                 .HARNESS_EN(HEN), .HARNESS_IDLE_CLKS(`HICLK)) dut (
    .CLK100MHZ(clk100), .CPU_RESETN(rst_btn_n), .SW(sw_r),
    .BTNC(btn_r[0]), .BTNU(btn_r[1]), .BTNL(btn_r[2]), .BTNR(btn_r[3]), .BTND(btn_r[4]),
    .LED(led), .CA(ca), .CB(cb), .CC(cc), .CD(cd), .CE(ce), .CF(cf), .CG(cg), .DP(dp), .AN(an),
    .UART_TXD_IN(uart_rx & ~brk_hold), .UART_RXD_OUT(uart_tx));

  // the UART's bit time follows the divisor the ROM sets (T_BAUD): read it from the peripheral
  integer bitns = (`DIV + 1) * 20;
  always @(dut.u_soc.u_uart.clk_div) if (^dut.u_soc.u_uart.clk_div !== 1'bx) bitns = (dut.u_soc.u_uart.clk_div + 1) * 20;
  integer ntx = 0, pos = 0, ftx, frx, c, k, kr, fbk;
  reg [7:0] b;
  reg [1023:0] rxname, txname, brkname, ctlname, idlename;
  integer fid, fct, lno, idle_done, ipos, ius, swv, btv;

  initial begin
    if (!$value$plusargs("rx=%s", rxname) || !$value$plusargs("tx=%s", txname)) begin
      $display("[tb] need +rx=<file> and +tx=<file>"); $finish;
    end
    if (!$value$plusargs("brk=%s", brkname)) brkname = "";
    if (!$value$plusargs("ctl=%s", ctlname)) ctlname = "";
    if (!$value$plusargs("idle=%s", idlename)) idlename = "";
    idle_done = 0;
    ftx = $fopen(txname, "w");
    #1000 rst_btn_n = 0;
    #2000 rst_btn_n = 1;
  end

  // Board -> host
  always begin
    wait (dut.u_soc.rst_n === 1'b1 && uart_tx === 1'b1);
    @(negedge uart_tx);
    #(bitns * 1.5);
    for (k = 0; k < 8; k = k + 1) begin b[k] = uart_tx; #(bitns); end
    $fwrite(ftx, "%02x\n", b); $fflush(ftx); ntx = ntx + 1;
  end

  // Host -> board: one 8N1 frame per byte beyond the ones sent; poll quickly after a byte, lazily when idle
  reg got = 0;
  always begin
    #((bitns) * (got ? 2 : 24));
    got = 0;
    if (ctlname != "") begin
      fct = $fopen(ctlname, "r");
      if (fct != 0) begin
        if ($fscanf(fct, "%h %h", swv, btv) == 2) begin sw_r = swv[15:0]; btn_r = btv[4:0]; end
        $fclose(fct);
      end
    end
    if (idlename != "") begin
      fid = $fopen(idlename, "r");
      if (fid != 0) begin
        lno = 0;
        while ($fscanf(fid, "%d %d\n", ipos, ius) == 2) begin
          lno = lno + 1;
          if (lno > idle_done) begin idle_done = lno; if (ipos == pos) #(ius * 1000.0); end
        end
        $fclose(fid);
      end
    end
    if (brkname != "") begin
      fbk = $fopen(brkname, "rb");
      if (fbk != 0) begin c = $fgetc(fbk); $fclose(fbk); brk_hold = (c == "1"); end
    end
    if (!brk_hold && dut.u_soc.rst_n === 1'b1) begin
      frx = $fopen(rxname, "rb");
      if (frx != 0) begin
        c = $fseek(frx, pos, 0);
        c = $fgetc(frx);
        $fclose(frx);
        if (c >= 0 && c <= 255) begin
          pos = pos + 1;
          got = 1;
          uart_rx = 1'b0; #(bitns);
          for (kr = 0; kr < 8; kr = kr + 1) begin uart_rx = c[kr]; #(bitns); end
          uart_rx = 1'b1; #(bitns);
        end
      end
    end
  end

`ifdef DBG
  integer npc = 0;
  always @(posedge dut.u_soc.clk) if (dut.u_soc.u_core.valid_wb && npc < `DBG) begin
    $display("pc %h", dut.u_soc.u_core.pc_wb); npc = npc + 1; end
  always @(dut.u_soc.gpio_out) $display("[tb] t=%0t gpio_out=%h", $time, dut.u_soc.gpio_out);
`endif
`ifdef TRACE
  // +TRACE: divides finished and bus writes to one word (-DTRACE_ADDR=<word address>), with the cycle count
  integer cyc = 0;
  always @(posedge dut.u_soc.clk) begin
    cyc <= cyc + 1;
    if (dut.u_soc.u_core.u_muldiv.div_done)
      $display("T %0d div a=%h b=%h res=%h op=%0d", cyc, dut.u_soc.u_core.u_muldiv.dividend, dut.u_soc.u_core.u_muldiv.divisor_reg,
               dut.u_soc.u_core.u_muldiv.div_result, dut.u_soc.u_core.u_muldiv.div_rem);
    if (dut.u_soc.u_dcache.mem_wr && dut.u_soc.u_dcache.mem_wr_done && dut.u_soc.u_dcache.mem_addr[31:2] == (`TRACE_ADDR >> 2))
      $display("T %0d wr addr=%h data=%h strb=%b", cyc, dut.u_soc.u_dcache.mem_addr, dut.u_soc.u_dcache.mem_wdata, dut.u_soc.u_dcache.mem_wstrb);
`ifdef TRACE_LO
    // retire trace and the divider's control in a window of cycles (-DTRACE_LO=<cycle> -DTRACE_HI=<cycle>)
    if (cyc >= `TRACE_LO && cyc < `TRACE_HI) begin
      if (dut.u_soc.u_core.valid_wb)
        $display("R %0d pc=%h insn=%h rd=%0d we=%b wd=%h", cyc, dut.u_soc.u_core.pc_wb, dut.u_soc.u_core.raw_wb,
                 dut.u_soc.u_core.rd_addr_wb, dut.u_soc.u_core.wb_wr_en, dut.u_soc.u_core.wb_rd_data);
      if (dut.u_soc.u_core.u_muldiv.div_active || dut.u_soc.u_core.u_muldiv.start)
        $display("D %0d start=%b op=%0d a=%h b=%h act=%b cnt=%0d hold=%b kill=%b busy=%b valid=%b res=%h pc_ex=%h", cyc,
                 dut.u_soc.u_core.u_muldiv.start, dut.u_soc.u_core.u_muldiv.op, dut.u_soc.u_core.u_muldiv.a, dut.u_soc.u_core.u_muldiv.b,
                 dut.u_soc.u_core.u_muldiv.div_active, dut.u_soc.u_core.u_muldiv.div_count, dut.u_soc.u_core.u_muldiv.hold,
                 dut.u_soc.u_core.u_muldiv.kill, dut.u_soc.u_core.u_muldiv.busy, dut.u_soc.u_core.u_muldiv.valid,
                 dut.u_soc.u_core.u_muldiv.result, dut.u_soc.u_core.pc_ex);
    end
    if (cyc == `TRACE_HI) $fflush;
`endif
  end
`endif
  integer maxcyc;
  initial begin
    if (!$value$plusargs("maxcycles=%d", maxcyc)) maxcyc = 400000000;
    #(maxcyc * 20.0);
    $display("[tb] maxcycles reached; bytes sent to board %0d, UART rx_overrun %b", pos, dut.u_soc.u_uart.rx_overrun); $fflush; $finish;
  end
endmodule
