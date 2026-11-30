// ============================================================================
// vs_xadc.v — XADC die temperature and VCCINT, read over the DRP port
//
// The XADC runs in continuous sequence mode on calibration, temperature and
// VCCINT with 256-sample averaging (DCLK = clk0 / 8 as ADCCLK, 12.5 MHz), so each
// result is a 256-sample average updated about once a millisecond. This block
// reads status registers 0x00 (temperature) and 0x01 (VCCINT) in turn through
// DRP and holds them as the raw 16-bit codes (12-bit result left-justified):
//   temperature (C)  = code x 503.975 / 65536 - 273.15
//   VCCINT (V)       = code x 3.0 / 65536
// (UG480). The VCCINT channel is on-die and averaged: it is the calibration
// reference for the delay line, not a view of cycle-scale noise.
// MODEL = 1: the codes come from the testbench (xadc_vccint_in / xadc_temp_in).
// ============================================================================
module vs_xadc #(
  parameter MODEL = 0
)(
  input  wire        clk,
  input  wire        rst_n,
  input  wire [15:0] model_vccint,   // simulation only
  input  wire [15:0] model_temp,     // simulation only
  output reg  [15:0] vccint,
  output reg  [15:0] temp,
  output reg         valid,
  output reg  [15:0] updates         // result updates since reset (the host can see it move)
);
  generate
    if (MODEL) begin : g_m
      reg [15:0] c = 16'd0;
      always @(posedge clk) begin
        if (!rst_n) begin vccint <= 16'd0; temp <= 16'd0; valid <= 1'b0; updates <= 16'd0; c <= 16'd0; end
        else begin
          c <= c + 16'd1;
          if (c == 16'd999) begin c <= 16'd0; vccint <= model_vccint; temp <= model_temp; valid <= 1'b1; updates <= updates + 16'd1; end
        end
      end
    end else begin : g_h
      reg  [6:0]  daddr;
      reg         den;
      wire [15:0] dout;
      wire        drdy;
      XADC #(
        .INIT_40(16'h3000),   // averaging 256, no other options
        .INIT_41(16'h2FF0),   // continuous sequence, alarms off
        .INIT_42(16'h0800),   // ADCCLK = DCLK / 8
        .INIT_48(16'h0301),   // sequence: calibration, temperature, VCCINT
        .INIT_49(16'h0000),
        .INIT_4A(16'h0000), .INIT_4B(16'h0000), .INIT_4C(16'h0000), .INIT_4D(16'h0000),
        .INIT_4E(16'h0000), .INIT_4F(16'h0000),
        .SIM_MONITOR_FILE("design.txt")
      ) u_xadc (
        .DCLK(clk), .RESET(!rst_n), .DADDR(daddr), .DEN(den), .DI(16'd0), .DWE(1'b0),
        .DO(dout), .DRDY(drdy),
        .CONVST(1'b0), .CONVSTCLK(1'b0), .VP(1'b0), .VN(1'b0),
        .VAUXP(16'd0), .VAUXN(16'd0),
        .ALM(), .BUSY(), .CHANNEL(), .EOC(), .EOS(), .JTAGBUSY(), .JTAGLOCKED(), .JTAGMODIFIED(), .MUXADDR(), .OT());
      // poll: every 2^16 cycles read temperature then VCCINT
      reg [15:0] t;
      reg [1:0]  st;
      reg        which;
      always @(posedge clk) begin
        den <= 1'b0;
        if (!rst_n) begin t <= 16'd0; st <= 2'd0; which <= 1'b0; valid <= 1'b0; updates <= 16'd0; vccint <= 16'd0; temp <= 16'd0; end
        else case (st)
          2'd0: begin t <= t + 16'd1; if (t == 16'hFFFF) begin daddr <= which ? 7'h01 : 7'h00; den <= 1'b1; st <= 2'd1; end end
          2'd1: if (drdy) begin
                  if (which) begin vccint <= dout; valid <= 1'b1; updates <= updates + 16'd1; end
                  else temp <= dout;
                  which <= ~which; st <= 2'd0;
                  if (!which) t <= 16'hFFF0;   // read VCCINT right after the temperature
                end
          default: st <= 2'd0;
        endcase
      end
    end
  endgenerate
endmodule
