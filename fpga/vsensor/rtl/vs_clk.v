// ============================================================================
// vs_clk.v — clocks and reset for the sensor build
//
// One MMCM, VCO = 100 MHz x 10 = 1000 MHz:
//   CLKOUT0 = 100 MHz  -> clk0, the launch clock and every control register
//   CLKOUT1 = 100 MHz, +112.5 degrees (3.125 ns) static, dynamic fine phase shift
//             enabled -> clk_cap, samples the delay line's taps
// Fine phase shift moves clk_cap by one VCO/56 step (17.86 ps) per PS_INC/PS_DEC
// pulse; ps_pos counts the steps taken since reset (the host limits itself to
// +-56, one VCO period, so the clk_cap -> clk0 crossing keeps its margin).
// The reset the design sees is released only after LOCKED, on a clk0 edge (the
// pattern of board_clk.v).
// MODEL = 1 (simulation): clk0 = clk_in, clk_cap = clk0 delayed by 3.125 ns plus
// ps_pos x 17.86 ps; locked comes after 64 cycles.
// ============================================================================
`timescale 1ns/1ps
module vs_clk #(
  parameter MODEL = 0
)(
  input  wire        clk_in,        // 100 MHz
  input  wire        btn_rst_n,
  input  wire        ps_inc,        // one-cycle pulses (clk0)
  input  wire        ps_dec,
  output wire        clk0,
  output wire        clk_cap,
  output wire        locked,
  output wire        rst_n,
  output reg  signed [15:0] ps_pos,
  output reg         ps_busy
);
  wire clk0_i, cap_i, locked_i;
  reg  psen = 1'b0, psincdec = 1'b0;
  wire psdone;

  generate
    if (MODEL) begin : g_m
      reg [6:0] cnt = 7'd0;
      always @(posedge clk_in) if (cnt != 7'd64) cnt <= cnt + 7'd1;
      assign locked_i = (cnt == 7'd64);
      assign clk0_i = clk_in;
      reg cap_r = 1'b0;
      real dly;
      always @(clk_in) begin
        dly = 3.125 + $itor(ps_pos) * 0.01786;
        cap_r <= #(dly) clk_in;
      end
      assign cap_i = cap_r;
      reg pd = 1'b0;
      assign psdone = pd;
      always @(posedge clk0_i) pd <= psen;
    end else begin : g_h
      wire clkfb, clkfb_buf, c0, c1;
      MMCME2_ADV #(
        .BANDWIDTH        ("OPTIMIZED"),
        .CLKIN1_PERIOD    (10.0),
        .DIVCLK_DIVIDE    (1),
        .CLKFBOUT_MULT_F  (10.0),
        .CLKOUT0_DIVIDE_F (10.0),
        .CLKOUT1_DIVIDE   (10),
        .CLKOUT1_PHASE    (112.5),
        .CLKOUT1_USE_FINE_PS ("TRUE")
      ) u_mmcm (
        .CLKIN1(clk_in), .CLKIN2(1'b0), .CLKINSEL(1'b1),
        .CLKFBIN(clkfb_buf), .CLKFBOUT(clkfb),
        .CLKOUT0(c0), .CLKOUT1(c1),
        .LOCKED(locked_i), .PWRDWN(1'b0), .RST(1'b0),
        .DADDR(7'd0), .DCLK(1'b0), .DEN(1'b0), .DI(16'd0), .DWE(1'b0), .DO(), .DRDY(),
        .PSCLK(clk0_i), .PSEN(psen), .PSINCDEC(psincdec), .PSDONE(psdone),
        .CLKFBOUTB(), .CLKOUT0B(), .CLKOUT1B(), .CLKOUT2(), .CLKOUT2B(), .CLKOUT3(), .CLKOUT3B(),
        .CLKOUT4(), .CLKOUT5(), .CLKOUT6(), .CLKFBSTOPPED(), .CLKINSTOPPED());
      BUFG u_fb (.I(clkfb), .O(clkfb_buf));
      BUFG u_b0 (.I(c0), .O(clk0_i));
      BUFG u_b1 (.I(c1), .O(cap_i));
    end
  endgenerate

  assign clk0 = clk0_i;
  assign clk_cap = cap_i;
  assign locked = locked_i;

  // fine phase shift: one step per request, wait for PSDONE
  always @(posedge clk0_i) begin
    psen <= 1'b0;
    if (!rst_n) begin ps_pos <= 16'sd0; ps_busy <= 1'b0; end
    else if (!ps_busy) begin
      if (ps_inc || ps_dec) begin
        psen <= 1'b1; psincdec <= ps_inc; ps_busy <= 1'b1;
      end
    end else if (psdone) begin
      ps_busy <= 1'b0;
      ps_pos <= psincdec ? ps_pos + 16'sd1 : ps_pos - 16'sd1;
    end
  end

  (* ASYNC_REG = "TRUE" *) reg [1:0] rst_sync;
  always @(posedge clk0_i or negedge btn_rst_n or negedge locked_i) begin
    if (!btn_rst_n || !locked_i) rst_sync <= 2'b00;
    else                         rst_sync <= {rst_sync[0], 1'b1};
  end
  assign rst_n = rst_sync[1];
endmodule
