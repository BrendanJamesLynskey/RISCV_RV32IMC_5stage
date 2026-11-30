// ============================================================================
// vsensor_board.v — the synthesis top: vsensor_top with the simulation-only model inputs tied off
// ============================================================================
module vsensor_board #(
  parameter G            = 32,
  parameter SAFE_GROUPS  = 16,
  parameter LEV          = 3,
  parameter CLKS_PER_BIT = 109,
  parameter INTERLOCK    = 1,
  parameter AMP_K        = 0
)(
  input  wire        CLK100MHZ,
  input  wire        CPU_RESETN,
  input  wire        SW0,
  input  wire        BTNC,
  output wire [15:0] LED,
  input  wire        UART_TXD_IN,
  output wire        UART_RXD_OUT,
  output wire        TRIG,
  output wire        STEP
);
  vsensor_top #(.MODEL(0), .G(G), .SAFE_GROUPS(SAFE_GROUPS), .LEV(LEV), .CLKS_PER_BIT(CLKS_PER_BIT), .INTERLOCK(INTERLOCK), .AMP_K(AMP_K)) u_top (
    .CLK100MHZ(CLK100MHZ), .CPU_RESETN(CPU_RESETN), .SW0(SW0), .BTNC(BTNC), .LED(LED),
    .UART_TXD_IN(UART_TXD_IN), .UART_RXD_OUT(UART_RXD_OUT), .TRIG(TRIG), .STEP(STEP),
    .m_pos0(9'd0), .m_pos1(9'd0), .m_pos2(9'd0), .m_bubble(1'b0), .m_roclk(1'b0), .m_vccint(16'd0), .m_temp(16'd0));
endmodule
