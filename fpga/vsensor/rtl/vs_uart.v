// ============================================================================
// vs_uart.v — 8N1 transmitter and receiver, one bit = CLKS_PER_BIT clk cycles
// (109 at 100 MHz is 917 kbaud, 0.45 % from 921600; 868 is 115200 baud, 0.01 %).
// ============================================================================
module vs_uart_tx #(parameter CLKS_PER_BIT = 109)(
  input  wire       clk, rst_n,
  input  wire       valid,
  input  wire [7:0] data,
  output wire       ready,
  output reg        txd
);
  reg [15:0] cnt;
  reg [3:0]  nb;
  reg [9:0]  sh;
  reg        busy;
  assign ready = !busy;
  always @(posedge clk) begin
    if (!rst_n) begin busy <= 1'b0; txd <= 1'b1; cnt <= 16'd0; nb <= 4'd0; sh <= 10'h3FF; end
    else if (!busy) begin
      if (valid) begin sh <= {1'b1, data, 1'b0}; busy <= 1'b1; cnt <= 16'd0; nb <= 4'd0; end
    end else begin
      txd <= sh[0];
      if (cnt == CLKS_PER_BIT - 1) begin
        cnt <= 16'd0;
        sh <= {1'b1, sh[9:1]};
        if (nb == 4'd9) begin busy <= 1'b0; txd <= 1'b1; end else nb <= nb + 4'd1;
      end else cnt <= cnt + 16'd1;
    end
  end
endmodule

module vs_uart_rx #(parameter CLKS_PER_BIT = 109)(
  input  wire       clk, rst_n,
  input  wire       rxd,
  output reg        valid,
  output reg  [7:0] data
);
  (* ASYNC_REG = "TRUE" *) reg r1 = 1'b1, r2 = 1'b1;
  always @(posedge clk) begin r1 <= rxd; r2 <= r1; end
  reg [15:0] cnt;
  reg [3:0]  nb;
  reg        busy;
  reg [7:0]  sh;
  always @(posedge clk) begin
    valid <= 1'b0;
    if (!rst_n) begin busy <= 1'b0; cnt <= 16'd0; nb <= 4'd0; sh <= 8'd0; end
    else if (!busy) begin
      if (!r2) begin busy <= 1'b1; cnt <= CLKS_PER_BIT / 2; nb <= 4'd0; end   // start bit: wait to its middle
    end else if (cnt == CLKS_PER_BIT - 1) begin
      cnt <= 16'd0;
      if (nb == 4'd0) begin
        if (r2) busy <= 1'b0;                // false start
        else nb <= 4'd1;
      end else if (nb <= 4'd8) begin
        sh <= {r2, sh[7:1]}; nb <= nb + 4'd1;
      end else begin                          // stop bit
        busy <= 1'b0;
        if (r2) begin valid <= 1'b1; data <= sh; end
      end
    end else cnt <= cnt + 16'd1;
  end
endmodule
