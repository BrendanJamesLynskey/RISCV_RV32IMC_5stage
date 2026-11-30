// ============================================================================
// vs_delay_line.v — the CARRY4 delay line (the sensor's analogue part)
//
// A flip-flop (clk_launch) toggles every cycle. Its output enters the carry
// chain at CYINIT of the first CARRY4. With DI = 0 and S = 1111 every CO output
// equals the carry input, so a transition on `launch` ripples up the chain at
// the carry delay per tap (tens of picoseconds, falling as VCCINT rises). One
// flip-flop per tap samples CO on clk_cap, a fixed phase after clk_launch (the
// MMCM's CLKOUT1, phase 112.5 degrees by default plus the fine phase shift). The
// taps behind the transition hold the new value, those ahead of it the old one:
// a thermometer code whose length is the distance travelled in the sampling
// time. The first PRE CARRY4s are not tapped; they only delay the launch.
//
// The launch-to-tap paths are deliberately not met by the clock constraint (the
// line is the measurement); constraints/vsensor_timing.xdc bounds them with
// set_max_delay -datapath_only and documents each exception. Everything here is
// DONT_TOUCH so the tools keep the chain and every tap; the placement (one
// column, one clock region) is in constraints/vsensor_place.xdc.
//
// Hardware only: vs_delay_model.v (simulation) replaces this module.
// ============================================================================
module vs_delay_line #(
  parameter N   = 128,           // taps, multiple of 4
  parameter PRE = 0              // untapped CARRY4s before the first tap
)(
  input  wire         clk_launch,
  input  wire         clk_cap,
  output wire [N-1:0] taps,      // registered on clk_cap
  output wire         launch_q   // the launch level as seen on clk_cap (the polarity of "new")
);
  localparam NB = N / 4;

  (* DONT_TOUCH = "TRUE" *) reg launch = 1'b0;
  always @(posedge clk_launch) launch <= ~launch;

  (* DONT_TOUCH = "TRUE" *) wire [4*(PRE+NB)-1:0] co;

  genvar i;
  generate
    for (i = 0; i < PRE + NB; i = i + 1) begin : g_c
      (* DONT_TOUCH = "TRUE" *)
      CARRY4 u_c4 (
        .CO    (co[4*i +: 4]),
        .O     (),
        .CI    (i == 0 ? 1'b0 : co[4*i-1]),
        .CYINIT(i == 0 ? launch : 1'b0),
        .DI    (4'b0000),
        .S     (4'b1111)
      );
    end
  endgenerate

  (* DONT_TOUCH = "TRUE" *) reg [N-1:0] tap_q;
  (* DONT_TOUCH = "TRUE" *) reg         lq;
  always @(posedge clk_cap) begin
    tap_q <= co[4*PRE +: N];
    lq    <= launch;
  end
  assign taps     = tap_q;
  assign launch_q = lq;
endmodule
