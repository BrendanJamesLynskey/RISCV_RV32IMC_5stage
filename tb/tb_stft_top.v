// tb_stft_top.v — the Nexys A7 top level with STFT = 1 in simulation: the PDM microphone driven from a bit file (a
// sigma-delta tone), or the on-chip tone (a switch), the firmware running on the core, the USB stream captured byte by
// byte, and one complete 1280x720 picture dumped as a PPM.
//   -DHEX=<firmware image> -DWAKE=<mic wake-up clocks>
//   +bits=<file>    the PDM bit stream, one 0/1 per line ($readmemb); "[tb] k0" is the bit the first strobe used
//   +sw=<hex>       the 16 switches (default 0)    +nfr=<n>  stream frames to capture (default 8)    +out=<prefix>
// Writes <OUT>_stream.txt (one byte per line, hex, with the time in ns), <OUT>_picture.ppm. Ends with "TB DONE".
`timescale 1ns/1ps
`ifndef WAKE
`define WAKE 4000
`endif
module tb_stft_top;
  reg clk100 = 0;
  always #5 clk100 = ~clk100;
  reg rst_btn_n = 1;
  reg [15:0] sw = 16'h0000;
  integer nfr;
  reg [8*200-1:0] outp;
  reg [8*260-1:0] fname;
  wire [15:0] led;
  wire [7:0] an;
  wire ca, cb, cc, cd, ce, cf, cg, dp;
  wire uart_tx;
  wire [3:0] vr, vg, vb;
  wire vhs, vvs;
  wire m_clk, m_lrsel, aud_pwm, aud_sd;
  reg  m_data = 1'b0;

  nexys_a7_top #(.USE_MMCM(0), .STFT(1), .MEM_DEPTH(32768), .INIT_FILE(`HEX), .STFT_WAKE(`WAKE)) dut (
    .CLK100MHZ(clk100), .CPU_RESETN(rst_btn_n), .SW(sw),
    .BTNC(1'b0), .BTNU(1'b0), .BTNL(1'b0), .BTNR(1'b0), .BTND(1'b0),
    .LED(led), .CA(ca), .CB(cb), .CC(cc), .CD(cd), .CE(ce), .CF(cf), .CG(cg), .DP(dp), .AN(an),
    .UART_TXD_IN(1'b1), .UART_RXD_OUT(uart_tx),
    .VGA_R(vr), .VGA_G(vg), .VGA_B(vb), .VGA_HS(vhs), .VGA_VS(vvs),
    .M_CLK(m_clk), .M_LRSEL(m_lrsel), .M_DATA(m_data), .AUD_PWM(aud_pwm), .AUD_SD(aud_sd));

  // ---- the microphone: a new bit on every falling edge of M_CLK; the bit file may be absent (the on-chip tone) ----
  reg [0:0] bits [0:262143];
  integer nb, k, k0;
  reg have_bits, seen;
  reg [1023:0] bits_file;
  initial begin
    have_bits = 0; k = 0; k0 = -1; seen = 0;
    if ($value$plusargs("sw=%h", sw)) ;
    if (!$value$plusargs("nfr=%d", nfr)) nfr = 8;
    if (!$value$plusargs("out=%s", outp)) outp = "stft_sim";
    if ($value$plusargs("bits=%s", bits_file)) begin $readmemb(bits_file, bits); have_bits = 1; end
  end
  always @(negedge m_clk) begin
    if (have_bits) m_data <= bits[k % 262144];
    k <= k + 1;
  end
  always @(posedge dut.clk) if (dut.g_stft.u_stft.u_audio.pdm_valid && !seen) begin
    seen = 1; k0 = k - 1; $display("[tb] k0 %0d at %0t ns", k0, $time);
  end

  // ---- the USB stream: 1 Mbaud, 8N1, a byte per line ----
  integer fd, nbytes;
  reg [7:0] b; integer j;
  initial begin
    nbytes = 0;
    $sformat(fname, "%0s_stream.txt", outp);
    fd = $fopen(fname, "w");
  end
  always begin
    @(negedge uart_tx);
    #1500;
    for (j = 0; j < 8; j = j + 1) begin b[j] = uart_tx; #1000; end
    $fwrite(fd, "%02x %0t\n", b, $time / 1000);
    nbytes = nbytes + 1;
  end

  // ---- the picture: coordinates delayed to match the three-stage pipeline of stft_vga ----
  reg [11:0] img [0:921599];
  reg [10:0] h1, h2, h3;  reg [9:0] v1, v2, v3;
  integer x, y, pi, grab;
  reg [11:0] px;
  reg vs_q;
  integer vs_edges;
  initial begin grab = 0; vs_edges = 0; vs_q = 0; end
  always @(posedge dut.g_stft.pclk) begin
    h1 <= dut.g_stft.u_stft.u_vga.hc; v1 <= dut.g_stft.u_stft.u_vga.vc; h2 <= h1; v2 <= v1; h3 <= h2; v3 <= v2;
    // the output register shows the pixel of three clocks ago
    if (h3 < 1280 && v3 < 720) img[v3 * 1280 + h3] <= {vr, vg, vb};
    vs_q <= vvs;
    if (vvs && !vs_q) begin
      vs_edges = vs_edges + 1;
    end
  end

  initial begin
    #1000 rst_btn_n = 0;
    #2000 rst_btn_n = 1;
    wait (nbytes >= nfr * 143);
    @(posedge vvs);                          // at the vertical sync every active line of this picture has been written
    #1000;
    $sformat(fname, "%0s_picture.ppm", outp);
    fd = $fopen(fname, "wb");
    $fwrite(fd, "P6\n1280 720\n255\n");
    for (pi = 0; pi < 921600; pi = pi + 1) begin
      px = img[pi];
      $fwrite(fd, "%c%c%c", {px[11:8], px[11:8]}, {px[7:4], px[7:4]}, {px[3:0], px[3:0]});
    end
    $fclose(fd);
    $display("[tb] LED=%h display=%h", led, dut.u_soc.gpio_out[31:16]);
    $display("TB DONE");
    $finish;
  end
  initial begin #400000000 $display("TB TIMEOUT bytes=%0d", nbytes); $finish; end
endmodule
