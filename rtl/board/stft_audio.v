// ============================================================================
// stft_audio.v — the audio front end of the STFT demo (core clock domain; slots 5 and 6 of the peripheral bus)
//
//   PDM mic (pdm_mic) or the on-chip test tone (tone_src) -> CIC decimator (cic_decim, 39.0625 kHz) -> sample ring
//   (1024 samples; the core reads it, the hardware never waits) and, optionally, the capped PWM out (audio_pwm).
//   Reuses the D2 blocks unchanged (fpga/audio/rtl): the register file audio_regs supplies mic/amp enable, the
//   capped gain and the PWM sample register; its FIFO is not used (a 16-sample FIFO is 410 us of slack, a frame
//   takes milliseconds, so the ring replaces it).
//
// Slot 5 (0x2000_0500), word index = addr[4:2]:
//   0 CTRL   R/W  [0] mic enable, [1] amp enable (AUD_SD)
//   1 TONE   R/W  [0] tone source in place of the mic, [3:1] amplitude shift (0 = 0.5 full scale), [4] echo the
//                 CIC output to the PWM, [5] click marker to the PWM (a 32-sample burst after a sample over CLICK_THR)
//   2 FTW    R/W  tone frequency word: f / 2.5 MHz * 2^32 (the firmware writes it again between frames for a chirp)
//   3 GAIN   R/W  PWM gain (audio_regs: capped at 64/256 = -12 dBFS, whatever is written)
//   4 THR    R/W  click threshold (16-bit magnitude), reset 8192
//   5 PWMVAL W    PWM sample (when neither echo nor marker is on)
// Slot 6 (0x2000_0600):
//   0 PTR    R/W  the ring's read pointer, in words (a word is two samples, the first in [15:0])
//   1 DATA   R    the word at PTR; the read then adds 1 to PTR
//   2 COUNT  R    sample pairs written so far (wraps at 2^32); the ring holds the last 512 pairs
//   3 CLIP   R/W  samples beyond +-32000 (within 0.2 dB of full scale) since the last write; a write clears
// Reads are combinational in the cycle of rd (as the other peripherals on this bridge).
// ============================================================================
module stft_audio #(
  parameter HALF = 10,            // mic clock = clk / (2 HALF): 2.5 MHz from the 50 MHz core clock
  parameter WAKE = 1100000        // the mic's wake-up time at 50 MHz clocks: 22 ms
)(
  input  wire        clk,
  input  wire        rst_n,
  input  wire [7:0]  s5_addr, input wire s5_wr, input wire [31:0] s5_wdata, output reg [31:0] s5_rdata,
  input  wire [7:0]  s6_addr, input wire s6_wr, input wire [31:0] s6_wdata, input wire s6_rd, output reg [31:0] s6_rdata,
  output wire        m_clk, m_lrsel,
  input  wire        m_data,
  output wire        aud_pwm_low,
  output wire        aud_sd
);
  // ---- shadows of the slot 5 registers, and the D2 register file ----
  reg        tone_en, echo_en, marker_en;
  reg [2:0]  amp_sh;
  reg [31:0] ftw;
  reg [15:0] thr;
  wire       mic_en, amp_en;
  wire [7:0] gain;
  wire signed [15:0] out_sample;
  wire [2:0] w5 = s5_addr[4:2];
  wire       ar_wr = s5_wr && (w5 == 3'd0 || w5 == 3'd3 || w5 == 3'd5);
  wire [1:0] ar_addr = (w5 == 3'd0) ? 2'd3 : (w5 == 3'd3) ? 2'd2 : 2'd0;
  always @(posedge clk) begin
    if (!rst_n) begin
      tone_en <= 1'b0; echo_en <= 1'b0; marker_en <= 1'b0; amp_sh <= 3'd0; ftw <= 32'd0; thr <= 16'd8192;
    end else if (s5_wr) case (w5)
      3'd1: begin tone_en <= s5_wdata[0]; amp_sh <= s5_wdata[3:1]; echo_en <= s5_wdata[4]; marker_en <= s5_wdata[5]; end
      3'd2: ftw <= s5_wdata;
      3'd4: thr <= s5_wdata[15:0];
      default: ;
    endcase
  end
  always @(*) case (w5)
    3'd0: s5_rdata = {30'd0, amp_en, mic_en};
    3'd1: s5_rdata = {26'd0, marker_en, echo_en, amp_sh, tone_en};
    3'd2: s5_rdata = ftw;
    3'd3: s5_rdata = {24'd0, gain};
    3'd4: s5_rdata = {16'd0, thr};
    default: s5_rdata = 32'd0;
  endcase

  // ---- microphone, tone source, decimator ----
  wire pdm_valid, pdm_bit, tone_bit, cic_valid;
  wire signed [15:0] sample;
  pdm_mic #(.HALF(HALF), .WAKE(WAKE)) u_mic (
    .clk(clk), .rst_n(rst_n), .enable(mic_en), .m_clk(m_clk), .m_lrsel(m_lrsel), .m_data(m_data),
    .pdm_valid(pdm_valid), .pdm_bit(pdm_bit));
  tone_src u_tone (.clk(clk), .rst_n(rst_n), .strobe(pdm_valid), .ftw(ftw), .amp_sh(amp_sh), .bit_out(tone_bit));
  cic_decim u_cic (.clk(clk), .rst_n(rst_n), .in_valid(pdm_valid), .in_bit(tone_en ? tone_bit : pdm_bit),
                   .out(sample), .out_valid(cic_valid));

  // ---- the D2 register file (mic/amp enable, gain cap, PWM sample), and the PWM ----
  wire [31:0] ar_rdata_unused;
  audio_regs u_regs (
    .clk(clk), .rst_n(rst_n), .addr(ar_addr), .wr(ar_wr), .wdata(s5_wdata), .rd(1'b0), .rdata(ar_rdata_unused),
    .in_sample(sample), .in_valid(cic_valid), .mic_en(mic_en), .amp_en(amp_en), .gain(gain), .out_sample(out_sample));

  // click marker: after a sample at or over the threshold, 32 samples of a square wave (4 samples per half period,
  // about 4.9 kHz) at 3/4 full scale, then no new marker for 4096 samples (105 ms)
  wire [15:0] mag = sample[15] ? (~sample + 16'd1) : sample;
  reg [5:0]  mk_cnt;
  reg [12:0] lock;
  always @(posedge clk) begin
    if (!rst_n) begin mk_cnt <= 6'd0; lock <= 13'd0; end
    else if (cic_valid) begin
      if (mk_cnt != 0) mk_cnt <= mk_cnt - 1'b1;
      if (lock != 0) lock <= lock - 1'b1;
      else if (marker_en && mag >= thr) begin mk_cnt <= 6'd32; lock <= 13'd4095; end
    end
  end
  wire signed [15:0] mk_val = mk_cnt[2] ? 16'sd24000 : -16'sd24000;
  wire signed [15:0] pwm_sample = echo_en ? sample : (marker_en && mk_cnt != 0) ? mk_val : out_sample;
  audio_pwm u_pwm (.clk(clk), .rst_n(rst_n), .enable(amp_en), .sample(pwm_sample), .gain(gain), .drive_low(aud_pwm_low));
  assign aud_sd = amp_en;

  // ---- clip counter ----
  reg [15:0] clip;
  always @(posedge clk) begin
    if (!rst_n || (s6_wr && s6_addr[4:2] == 3'd3)) clip <= 16'd0;
    else if (cic_valid && (sample > 16'sd32000 || sample < -16'sd32000)) clip <= clip + 1'b1;
  end

  // ---- the sample ring: 512 words of two samples; the core reads at its own pace ----
  reg [31:0] ring [0:511];
  reg [15:0] hold;
  reg        odd;
  reg [8:0]  wp;
  reg [31:0] pairs;
  reg [8:0]  ptr;
  reg [31:0] rd_word;
  always @(posedge clk) begin
    if (!rst_n) begin hold <= 16'd0; odd <= 1'b0; wp <= 9'd0; pairs <= 32'd0; end
    else if (cic_valid) begin
      odd <= ~odd;
      if (!odd) hold <= sample;
      else begin ring[wp] <= {sample, hold}; wp <= wp + 1'b1; pairs <= pairs + 1'b1; end
    end
    rd_word <= ring[ptr];
  end
  wire w6 = s6_addr[4:2] == 3'd0;
  always @(posedge clk) begin
    if (!rst_n) ptr <= 9'd0;
    else if (s6_wr && w6) ptr <= s6_wdata[8:0];
    else if (s6_rd && s6_addr[4:2] == 3'd1) ptr <= ptr + 1'b1;
  end
  always @(*) case (s6_addr[4:2])
    3'd0: s6_rdata = {23'd0, ptr};
    3'd1: s6_rdata = rd_word;
    3'd2: s6_rdata = pairs;
    3'd3: s6_rdata = {16'd0, clip};
    default: s6_rdata = 32'd0;
  endcase
endmodule
