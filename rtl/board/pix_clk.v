`timescale 1ns/1ps
// ============================================================================
// pix_clk.v — the 74.25 MHz pixel clock for 1280x720 at 60 Hz
//
// USE_MMCM = 1 (the board): VCO = 100 MHz / 5 x 37.125 = 742.5 MHz, divided by 10. A second MMCM, so the
//   core's 50 MHz clock is untouched. The pixel domain's reset is held until this MMCM has locked and is
//   released on a pixel-clock edge.
// USE_MMCM = 0 (simulation): a behavioural clock, period 13.468 ns.
// ============================================================================
module pix_clk #(
  parameter USE_MMCM = 1
)(
  input  wire clk_in,        // 100 MHz
  output wire pclk,
  output wire rst_n
);
  wire locked;
  generate
    if (USE_MMCM) begin : g_mmcm
      wire fb, fb_buf, c0;
      MMCME2_BASE #(
        .CLKIN1_PERIOD(10.0), .DIVCLK_DIVIDE(5), .CLKFBOUT_MULT_F(37.125), .CLKOUT0_DIVIDE_F(10.0)
      ) u_mmcm (
        .CLKIN1(clk_in), .CLKFBIN(fb_buf), .CLKFBOUT(fb), .CLKOUT0(c0), .LOCKED(locked),
        .PWRDWN(1'b0), .RST(1'b0),
        .CLKFBOUTB(), .CLKOUT0B(), .CLKOUT1(), .CLKOUT1B(), .CLKOUT2(), .CLKOUT2B(),
        .CLKOUT3(), .CLKOUT3B(), .CLKOUT4(), .CLKOUT5(), .CLKOUT6()
      );
      BUFG u_fb (.I(fb), .O(fb_buf));
      BUFG u_bg (.I(c0), .O(pclk));
    end else begin : g_sim
      reg c = 1'b0;
      reg [6:0] n = 7'd0;
      always #6.734 c = ~c;
      always @(posedge clk_in) if (n != 7'd64) n <= n + 7'd1;
      assign pclk = c;
      assign locked = (n == 7'd64);
    end
  endgenerate
  (* ASYNC_REG = "TRUE" *) reg [1:0] rs;
  always @(posedge pclk or negedge locked) begin
    if (!locked) rs <= 2'b00; else rs <= {rs[0], 1'b1};
  end
  assign rst_n = rs[1];
endmodule
