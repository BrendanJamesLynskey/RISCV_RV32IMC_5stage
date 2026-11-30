// tone_src.v - an on-chip test source for the audio path: a numerically controlled oscillator and a 2nd-order
// sigma-delta modulator, giving a 1-bit PDM stream like the microphone's, to be fed to the CIC decimator in place of
// the mic's bit (the strobe is the mic's sample strobe, 2.5 MHz).
//
//   phase += ftw on every strobe (ftw = f / 2.5 MHz * 2^32); the sine comes from a quarter-wave ROM addressed by
//   phase[29:20] (12 bits of phase: spurs below about -70 dBc), scaled by 2^-(1+amp_sh): amp_sh = 0 gives 0.5 full scale.
//   The modulator is fpga/audio/model/cic_model.py's sigma_delta in integers (unit = 32768):
//     i1 += v - y;  i2 += i1 - y;  y = (i2 >= 0) ? +32768 : -32768   (y starts at +32768; bit = y > 0)
// fpga/audio/model/tone_model.py is the bit-exact model.
module tone_src (
  input  wire        clk,
  input  wire        rst_n,
  input  wire        strobe,
  input  wire [31:0] ftw,
  input  wire [2:0]  amp_sh,
  output reg         bit_out
);
  reg [31:0] phase;
  wire [9:0] qi = phase[30] ? ~phase[29:20] : phase[29:20];
  wire [14:0] q;
  tone_rom u_rom (.idx(qi), .q(q));
  wire signed [17:0] mag = {3'b0, q} >>> (1 + amp_sh);
  wire signed [17:0] v   = phase[31] ? -mag : mag;
  reg signed [23:0] i1, i2;
  reg signed [17:0] y;
  wire signed [23:0] n1 = i1 + v - y;
  wire signed [23:0] n2 = i2 + n1 - y;
  always @(posedge clk) begin
    if (!rst_n) begin
      phase <= 32'd0; i1 <= 24'sd0; i2 <= 24'sd0; y <= 18'sd32768; bit_out <= 1'b1;
    end else if (strobe) begin
      phase <= phase + ftw;
      i1 <= n1; i2 <= n2;
      y <= (n2 >= 0) ? 18'sd32768 : -18'sd32768;
      bit_out <= (n2 >= 0);
    end
  end
endmodule
