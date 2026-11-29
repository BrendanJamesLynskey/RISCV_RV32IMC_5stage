// tb_dash_frame.v — the board top level with the dashboard, in simulation: run a program, then save one
// frame of the VGA output (the pixels the monitor would receive) as a PPM, and check the sync timing.
// Build: board/sim_dash.sh. Plusargs: +frame=<n> (which frame to save, default 3), +ppm=<file>.
`timescale 1ns/1ps
`ifndef DIV
`define DIV 15
`endif
module tb_dash_frame;
  reg clk100 = 0;
  always #5 clk100 = ~clk100;
  reg rst_btn_n = 1;
  wire [15:0] led; wire [7:0] an; wire ca, cb, cc, cd, ce, cf, cg, dp, uart_tx;
  wire [3:0] vr, vg, vb; wire vhs, vvs;
  nexys_a7_top #(.USE_MMCM(0), .MEM_DEPTH(32768), .INIT_FILE(`HEX), .UART_CLK_DIV(`DIV), .DASH_LOG2(`LOG2)) dut (
    .CLK100MHZ(clk100), .CPU_RESETN(rst_btn_n), .SW(16'h0),
    .BTNC(1'b0), .BTNU(1'b0), .BTNL(1'b0), .BTNR(1'b0), .BTND(1'b0),
    .LED(led), .CA(ca), .CB(cb), .CC(cc), .CD(cd), .CE(ce), .CF(cf), .CG(cg), .DP(dp), .AN(an),
    .UART_TXD_IN(1'b1), .UART_RXD_OUT(uart_tx),
    .VGA_R(vr), .VGA_G(vg), .VGA_B(vb), .VGA_HS(vhs), .VGA_VS(vvs));

  initial begin #1000 rst_btn_n = 0; #2000 rst_btn_n = 1; end

  // the pixel at (hc, vc) appears on the outputs two pixel clocks later
  reg [10:0] hc1, hc2, hc3; reg [9:0] vc1, vc2, vc3;
  wire pclk = dut.pclk;
  reg [11:0] fb [0:921599];
  integer frame, want, fd, i, hs_pulses, last_hs_hc;
  reg [8*256-1:0] ppm;
  reg vs_q;
  integer vs_width, hs_width, hs_pos, f_start_hc;
  initial begin
    frame = 0; hs_pulses = 0;
    if (!$value$plusargs("frame=%d", want)) want = 3;
    if (!$value$plusargs("ppm=%s", ppm)) ppm = "frame.ppm";
  end
  always @(posedge pclk) begin
    hc1 <= dut.u_vga.hc; vc1 <= dut.u_vga.vc; hc2 <= hc1; vc2 <= vc1; hc3 <= hc2; vc3 <= vc2;
    if (hc2 < 1280 && vc2 < 720) fb[vc2 * 1280 + hc2] <= {vr, vg, vb};
    vs_q <= vvs;
    if (vvs && !vs_q) begin
      frame = frame + 1;
      if (frame == want + 1) begin
        fd = $fopen(ppm, "w");
        $fwrite(fd, "P3\n1280 720\n15\n");
        for (i = 0; i < 921600; i = i + 1) $fwrite(fd, "%0d %0d %0d\n", fb[i][11:8], fb[i][7:4], fb[i][3:0]);
        $fclose(fd);
        $display("[tb] frame %0d saved; core cycles so far %0d; hsync high for %0d clocks, vsync width %0d lines",
                 want, dut.u_soc.u_core.u_csr.mcycle, hs_width, vs_width);
        $finish;
      end
    end
  end
  // sync widths (checked on the registered outputs)
  integer hsc, vsc, hsl; reg hs_q;
  initial begin hsc = 0; vsc = 0; hs_width = 0; vs_width = 0; hs_q = 0; end
  always @(posedge pclk) begin
    hs_q <= vhs;
    if (vhs) hsc = hsc + 1; else if (hs_q) hs_width = hsc; if (!vhs) hsc = 0;
    if (vhs && !hs_q && vvs) vsc = vsc + 1;
    if (!vvs && vs_q) begin vs_width = vsc; vsc = 0; end
  end
endmodule
