// audio_subsystem.v - the audio path: PDM mic -> CIC decimator -> FIFO -> bus,
// and bus -> capped PWM -> audio jack. Pin-level ports are named as on the
// Nexys A7 (see boards/nexys_a7_100t in FPGA_Design_Agent); the top level
// does the open-drain pin: assign AUD_PWM = aud_pwm_low ? 1'b0 : 1'bz;
//
// Sample rate = 100 MHz / 40 / 64 = 39.0625 kHz.
module audio_subsystem #(
  parameter HALF = 20,
  parameter WAKE = 2000000
) (
  input  wire        clk,
  input  wire        rst_n,
  // register bus (see audio_regs.v)
  input  wire [1:0]  addr,
  input  wire        wr,
  input  wire [31:0] wdata,
  input  wire        rd,
  output wire [31:0] rdata,
  // pins
  output wire        m_clk,
  output wire        m_lrsel,
  input  wire        m_data,
  output wire        aud_pwm_low,   // 1: pull AUD_PWM to 0; 0: release (never drive 1)
  output wire        aud_sd,        // active-low shutdown: high enables the amp
  // for tests
  output wire        dbg_valid,
  output wire signed [15:0] dbg_sample
);
  wire pdm_valid, pdm_bit, mic_en, amp_en;
  wire signed [15:0] sample, out_sample;
  wire [7:0] gain;

  pdm_mic #(.HALF(HALF), .WAKE(WAKE)) u_mic (
    .clk(clk), .rst_n(rst_n), .enable(mic_en), .m_clk(m_clk), .m_lrsel(m_lrsel),
    .m_data(m_data), .pdm_valid(pdm_valid), .pdm_bit(pdm_bit));
  cic_decim u_cic (
    .clk(clk), .rst_n(rst_n), .in_valid(pdm_valid), .in_bit(pdm_bit),
    .out(sample), .out_valid(dbg_valid));
  assign dbg_sample = sample;
  audio_regs u_regs (
    .clk(clk), .rst_n(rst_n), .addr(addr), .wr(wr), .wdata(wdata), .rd(rd), .rdata(rdata),
    .in_sample(sample), .in_valid(dbg_valid), .mic_en(mic_en), .amp_en(amp_en),
    .gain(gain), .out_sample(out_sample));
  audio_pwm u_pwm (
    .clk(clk), .rst_n(rst_n), .enable(amp_en), .sample(out_sample), .gain(gain),
    .drive_low(aud_pwm_low));
  assign aud_sd = amp_en;
endmodule
