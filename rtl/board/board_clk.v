// ============================================================================
// board_clk.v — clock and reset for the Nexys A7 build
//
// USE_MMCM = 1 (the board): an MMCM turns the 100 MHz oscillator into a 50 MHz
//   core clock. VCO = 100 MHz x 10 = 1000 MHz, CLKOUT0 = VCO / 20. The reset
//   the core sees is released only once the MMCM has locked, and then on a
//   clock edge (a 2-flip-flop synchroniser), so it leaves reset in step with
//   the clock it controls.
// USE_MMCM = 0 (simulation): clk_out is the input divided by two, and "locked"
//   comes 64 cycles after start, so the testbench exercises the same gating.
// ============================================================================
module board_clk #(
  parameter USE_MMCM = 1
)(
  input  wire clk_in,        // 100 MHz
  input  wire btn_rst_n,     // CPU_RESET button, active low, asynchronous
  output wire clk_out,       // 50 MHz
  output wire locked,
  output wire rst_n          // active low, synchronous release
);

  wire clk_core;
  wire locked_i;

  generate
    if (USE_MMCM) begin : g_mmcm
      wire clkfb, clkfb_buf, clk0;
      MMCME2_BASE #(
        .CLKIN1_PERIOD   (10.0),
        .DIVCLK_DIVIDE   (1),
        .CLKFBOUT_MULT_F (10.0),
        .CLKOUT0_DIVIDE_F(20.0)
      ) u_mmcm (
        .CLKIN1   (clk_in),
        .CLKFBIN  (clkfb_buf),
        .CLKFBOUT (clkfb),
        .CLKOUT0  (clk0),
        .LOCKED   (locked_i),
        .PWRDWN   (1'b0),
        .RST      (1'b0),
        .CLKFBOUTB(), .CLKOUT0B(), .CLKOUT1(), .CLKOUT1B(), .CLKOUT2(), .CLKOUT2B(),
        .CLKOUT3(), .CLKOUT3B(), .CLKOUT4(), .CLKOUT5(), .CLKOUT6()
      );
      BUFG u_fb  (.I(clkfb), .O(clkfb_buf));
      BUFG u_bg  (.I(clk0),  .O(clk_core));
    end else begin : g_sim
      reg div = 1'b0;
      reg [6:0] cnt = 7'd0;
      always @(posedge clk_in) div <= ~div;
      always @(posedge clk_in) if (cnt != 7'd64) cnt <= cnt + 7'd1;
      assign clk_core = div;
      assign locked_i = (cnt == 7'd64);
    end
  endgenerate

  assign clk_out = clk_core;
  assign locked  = locked_i;

  // Reset: held while the MMCM is unlocked or the button is down; released
  // synchronously. The assertion needs no clock (the clock may not exist yet).
  (* ASYNC_REG = "TRUE" *) reg [1:0] rst_sync;
  always @(posedge clk_core or negedge btn_rst_n or negedge locked_i) begin
    if (!btn_rst_n || !locked_i) rst_sync <= 2'b00;
    else                         rst_sync <= {rst_sync[0], 1'b1};
  end
  assign rst_n = rst_sync[1];

endmodule
