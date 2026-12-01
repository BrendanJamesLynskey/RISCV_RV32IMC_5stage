// ============================================================================
// stft_hw.v — the STFT demo's hardware: audio front end, display memory, USB stream and the 720p picture, behind the
// SoC's extension bus (slots 5, 6, 7 at 0x2000_0500, 0600, 0700). See doc/stft_demo.md; the register maps are in
// stft_audio.v and stft_wf.v.
// ============================================================================
module stft_hw #(
  parameter [15:0] STREAM_DIV = 16'd49,      // 50 MHz / 50 = 1 Mbaud
  parameter        HALF = 10,
  parameter        WAKE = 1100000
)(
  input  wire        clk,
  input  wire        rst_n,
  input  wire [2:0]  x_slot,
  input  wire [7:0]  x_addr,
  input  wire        x_rd, x_wr,
  input  wire [31:0] x_wdata,
  output reg  [31:0] x_rdata,
  output wire        m_clk, m_lrsel,
  input  wire        m_data,
  output wire        aud_pwm_low, aud_sd,
  output wire        stream_tx,
  input  wire        pclk,
  input  wire        prst_n,
  output wire        hs, vs,
  output wire [3:0]  r, g, b
);
  wire [31:0] r5, r6, r7;
  stft_audio #(.HALF(HALF), .WAKE(WAKE)) u_audio (
    .clk(clk), .rst_n(rst_n),
    .s5_addr(x_addr), .s5_wr(x_wr && x_slot == 3'd5), .s5_wdata(x_wdata), .s5_rdata(r5),
    .s6_addr(x_addr), .s6_wr(x_wr && x_slot == 3'd6), .s6_wdata(x_wdata), .s6_rd(x_rd && x_slot == 3'd6), .s6_rdata(r6),
    .m_clk(m_clk), .m_lrsel(m_lrsel), .m_data(m_data), .aud_pwm_low(aud_pwm_low), .aud_sd(aud_sd));

  wire [8:0]  wptr_gray;
  wire [6:0]  pk_bin;
  wire        view_cqt, testpat;
  wire [15:0] wf_raddr;
  wire [7:0]  wf_rdata;
  wire [8:0]  txt_raddr;
  wire [31:0] txt_rdata;
  stft_wf #(.STREAM_DIV(STREAM_DIV)) u_wf (
    .clk(clk), .rst_n(rst_n),
    .s7_addr(x_addr), .s7_wr(x_wr && x_slot == 3'd7), .s7_wdata(x_wdata), .s7_rdata(r7),
    .stream_tx(stream_tx), .wptr_gray(wptr_gray), .pk_bin(pk_bin), .view_cqt(view_cqt), .testpat(testpat),
    .pclk(pclk), .wf_raddr(wf_raddr), .wf_rdata(wf_rdata), .txt_raddr(txt_raddr), .txt_rdata(txt_rdata));

  stft_vga u_vga (
    .pclk(pclk), .rst_n(prst_n), .wf_raddr(wf_raddr), .wf_rdata(wf_rdata), .txt_raddr(txt_raddr), .txt_rdata(txt_rdata),
    .wptr_gray(wptr_gray), .pk_bin(pk_bin), .view_cqt(view_cqt), .testpat(testpat), .hs(hs), .vs(vs), .r(r), .g(g), .b(b));

  always @(*) case (x_slot)
    3'd5: x_rdata = r5;
    3'd6: x_rdata = r6;
    3'd7: x_rdata = r7;
    default: x_rdata = 32'd0;
  endcase
endmodule
