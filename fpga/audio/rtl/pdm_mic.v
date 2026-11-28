// pdm_mic.v - PDM microphone clock and sampler for the Nexys A7 (ADMP421).
//
// m_clk = clk / (2 * HALF) = 2.5 MHz for a 100 MHz clock and HALF = 20
// (the part wants 1.0 - 3.25 MHz at 40 - 60 % duty; this is exactly 50 %).
// m_lrsel is held low, so the mic drives DATA while m_clk is high, and the
// FPGA samples it on the rising edge: the strobe pdm_valid pulses for one
// clk, in the cycle m_clk rises, with pdm_bit the (synchronised) DATA.
// While enable is low m_clk is held low (the mic sleeps below 1 kHz); after
// enable rises, the mic needs 20 ms to wake, so the strobes are suppressed
// for WAKE clocks (2 000 000 at 100 MHz).
module pdm_mic #(
  parameter HALF = 20,
  parameter WAKE = 2000000
) (
  input  wire clk,
  input  wire rst_n,
  input  wire enable,
  output reg  m_clk,
  output wire m_lrsel,
  input  wire m_data,
  output reg  pdm_valid,
  output reg  pdm_bit
);
  assign m_lrsel = 1'b0;

  reg [7:0]  div;
  reg [31:0] wake_cnt;
  reg        d_sync0, d_sync1;
  wire       awake = (wake_cnt == 0);

  always @(posedge clk) begin
    if (!rst_n) begin
      div <= 0; m_clk <= 1'b0; wake_cnt <= WAKE;
      d_sync0 <= 1'b0; d_sync1 <= 1'b0; pdm_valid <= 1'b0; pdm_bit <= 1'b0;
    end else begin
      d_sync0 <= m_data;
      d_sync1 <= d_sync0;
      pdm_valid <= 1'b0;
      if (!enable) begin
        div <= 0; m_clk <= 1'b0; wake_cnt <= WAKE;
      end else begin
        if (!awake) wake_cnt <= wake_cnt - 1;
        if (div == HALF - 1) begin
          div <= 0;
          m_clk <= ~m_clk;
          if (!m_clk && awake) begin   // rising edge: sample (data is the one the mic drove before this edge)
            pdm_valid <= 1'b1;
            pdm_bit <= d_sync0;
          end
        end else
          div <= div + 1;
      end
    end
  end
endmodule
