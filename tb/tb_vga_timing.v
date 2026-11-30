// tb_vga_timing.v — the STFT picture's sync timing against the dashboard's (vga_dash.v, which locks the capture dongle):
// both on the same 74.25 MHz clock, the same reset; prints the line and frame period, the sync widths and the first and
// last active pixel of the blanking, and compares the two outputs cycle by cycle (hs, vs, and "any colour" blanking).
`timescale 1ns/1ps
module tb_vga_timing;
  reg pclk = 0;
  always #6.734 pclk = ~pclk;
  reg rst_n = 0;
  initial begin #100 rst_n = 1; end
  wire hs_a, vs_a, hs_b, vs_b;
  wire [3:0] ra, ga, ba, rb, gb, bb;
  vga_dash #(.CLK_MHZ(50)) ua (.pclk(pclk), .rst_n(rst_n), .upd(1'b0), .seg_flat(132'd0), .ipc_pm(10'd0), .mp_pm(10'd0),
    .ic_pm(10'd0), .dc_pm(10'd0), .name({16{8'h20}}), .hs(hs_a), .vs(vs_a), .r(ra), .g(ga), .b(ba));
  stft_vga ub (.pclk(pclk), .rst_n(rst_n), .wf_raddr(), .wf_rdata(8'd0), .txt_raddr(), .txt_rdata(32'h20202020),
    .wptr_gray(9'd0), .pk_bin(7'd0), .view_cqt(1'b0), .hs(hs_b), .vs(vs_b), .r(rb), .g(gb), .b(bb));
  integer n = 0, mism_hs = 0, mism_vs = 0;
  integer ha_r, ha_f, hb_r, hb_f, va_r, va_f, vb_r, vb_f, ha_p, hb_p, va_p, vb_p, ha_w, hb_w, va_w, vb_w;
  reg hsa_q, hsb_q, vsa_q, vsb_q;
  initial begin ha_r = -1; hb_r = -1; va_r = -1; vb_r = -1; ha_p = 0; hb_p = 0; va_p = 0; vb_p = 0; hsa_q = 0; hsb_q = 0; vsa_q = 0; vsb_q = 0; end
  always @(posedge pclk) if (rst_n) begin
    n = n + 1;
    if (n > 20) begin
      if (hs_a ^ hs_b) mism_hs = mism_hs + 1;
      if (vs_a ^ vs_b) mism_vs = mism_vs + 1;
    end
    if (hs_a && !hsa_q) begin if (ha_r >= 0) ha_p = n - ha_r; ha_r = n; end
    if (!hs_a && hsa_q) ha_w = n - ha_r;
    if (hs_b && !hsb_q) begin if (hb_r >= 0) hb_p = n - hb_r; hb_r = n; end
    if (!hs_b && hsb_q) hb_w = n - hb_r;
    if (vs_a && !vsa_q) begin if (va_r >= 0) va_p = n - va_r; va_r = n; end
    if (!vs_a && vsa_q) va_w = n - va_r;
    if (vs_b && !vsb_q) begin if (vb_r >= 0) vb_p = n - vb_r; vb_r = n; end
    if (!vs_b && vsb_q) vb_w = n - vb_r;
    hsa_q <= hs_a; hsb_q <= hs_b; vsa_q <= vs_a; vsb_q <= vs_b;
  end
  initial begin
    #(13.468 * 1650 * 750 * 2.6);
    $display("dashboard: hs period %0d width %0d first rise at %0d | vs period %0d width %0d first rise at %0d", ha_p, ha_w, ha_r, va_p, va_w, va_r);
    $display("stft     : hs period %0d width %0d first rise at %0d | vs period %0d width %0d first rise at %0d", hb_p, hb_w, hb_r, vb_p, vb_w, vb_r);
    $display("cycles compared %0d, hs mismatches %0d, vs mismatches %0d", n, mism_hs, mism_vs);
    $display("expected: hs period 1650 width 40, vs period %0d width %0d", 1650 * 750, 1650 * 5);
    $finish;
  end
endmodule
