// audio_pwm.v - level-capped PWM for the Nexys A7 audio jack (open drain).
//
// AUD_PWM is open drain with a 1.3 k pull-up on the board: the FPGA may only
// DRIVE 0 or RELEASE the pin (high-Z), never drive 1. So this module has no
// "output value": drive_low = 1 means pull the pin to 0 (the top level does
// `assign AUD_PWM = drive_low ? 1'b0 : 1'bz;`), 0 means release.
//
// sample: signed 16-bit. gain: attenuation g/256 (amplitude), reset to
// 16 = -24 dBFS; the register file clamps it to GAIN_MAX = 64 = -12 dBFS.
// level = sample * gain >>> 8, so |level| <= 8192; duty (10-bit PWM, 1024
// clk period = 97.7 kHz carrier) = 512 + level/16, held within 1..1022 so
// the pin is never stuck low or stuck released while the amp is on.
// Not enabled -> released (drive_low = 0).
module audio_pwm (
  input  wire               clk,
  input  wire               rst_n,
  input  wire               enable,
  input  wire signed [15:0] sample,
  input  wire        [7:0]  gain,
  output reg                drive_low
);
  reg [9:0] cnt;
  reg [9:0] duty;
  wire signed [24:0] prod  = sample * $signed({1'b0, gain});
  wire signed [16:0] level = prod >>> 8;
  wire signed [11:0] duty_s = 12'sd512 + (level >>> 4);
  wire [9:0] duty_c = (duty_s < 1) ? 10'd1 : (duty_s > 1022) ? 10'd1022 : duty_s[9:0];

  always @(posedge clk) begin
    if (!rst_n) begin
      cnt <= 0; duty <= 10'd512; drive_low <= 1'b0;
    end else begin
      cnt <= cnt + 1'b1;
      if (cnt == 10'd1023) duty <= duty_c;
      // low for the first (1024 - duty) counts, released for `duty` counts: duty ~ the output's high time
      drive_low <= enable && (cnt >= duty);
    end
  end
endmodule
