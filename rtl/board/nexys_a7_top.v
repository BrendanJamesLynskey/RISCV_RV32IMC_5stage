// ============================================================================
// nexys_a7_top.v — BRV32P on the Digilent Nexys A7-100T
//
//   100 MHz oscillator -> MMCM -> 50 MHz core clock (board_clk.v)
//   CPU_RESETN button / MMCM not locked -> reset, released on a clock edge
//   UART  : USB-UART bridge, 115200 8N1 (UART_TXD_IN is the FPGA's RX: the
//           names are from the host's side)
//   GPIO  : bits [15:0]  in = switches,   out = LEDs
//           bits [20:16] in = buttons (debounced; C, U, L, R, D)
//           bits [31:16] out = the four right-hand 7-segment digits, as hex
//   SRAM  : MEM_DEPTH words (32768 = 128 KB on the board; the SoC's 8192 stays
//           the default for CI)
//
// Software sets the GPIO direction register (offset 0x08) to 0xFFFFFFFF to
// drive the LEDs and the display.
// ============================================================================
module nexys_a7_top #(
  parameter USE_MMCM  = 1,
  parameter MEM_DEPTH = 32768,
  parameter INIT_FILE = "firmware.hex",
  parameter [15:0] UART_CLK_DIV = 16'd433      // 50 MHz / 115200 = 434.03 -> bit period 434 cycles
)(
  input  wire        CLK100MHZ,
  input  wire        CPU_RESETN,
  input  wire [15:0] SW,
  input  wire        BTNC, BTNU, BTNL, BTNR, BTND,
  output wire [15:0] LED,
  output wire        CA, CB, CC, CD, CE, CF, CG, DP,
  output wire [7:0]  AN,
  input  wire        UART_TXD_IN,
  output wire        UART_RXD_OUT
);

  // ── Clock and reset ─────────────────────────────────────────────────
  wire clk, locked, rst_n;
  board_clk #(.USE_MMCM(USE_MMCM)) u_clk (
    .clk_in(CLK100MHZ), .btn_rst_n(CPU_RESETN),
    .clk_out(clk), .locked(locked), .rst_n(rst_n)
  );

  // ── Buttons: sample at ~1 kHz, accept a level after 16 equal samples ──
  wire [4:0] btn_raw = {BTND, BTNR, BTNL, BTNU, BTNC};
  reg  [15:0] tick;
  reg  [4:0]  btn_q, btn_s, btn_d;
  reg  [3:0]  btn_cnt [0:4];
  integer i;
  always @(posedge clk) begin
    tick <= tick + 16'd1;
    if (tick[15:0] == 16'd0) begin   // 50 MHz / 65536 = 763 Hz
      btn_q <= btn_raw;
      for (i = 0; i < 5; i = i + 1) begin
        if (btn_q[i] != btn_d[i]) begin
          if (btn_cnt[i] == 4'd15) begin btn_d[i] <= btn_q[i]; btn_cnt[i] <= 4'd0; end
          else btn_cnt[i] <= btn_cnt[i] + 4'd1;
        end else btn_cnt[i] <= 4'd0;
      end
    end
  end
  initial begin
    tick = 16'd0; btn_q = 5'd0; btn_d = 5'd0;
    for (i = 0; i < 5; i = i + 1) btn_cnt[i] = 4'd0;
  end

  // ── The SoC ─────────────────────────────────────────────────────────
  wire [31:0] gpio_out;
  brv32p_soc #(
    .MEM_DEPTH    (MEM_DEPTH),
    .INIT_FILE    (INIT_FILE),
    .UART_CLK_DIV (UART_CLK_DIV)
  ) u_soc (
    .clk      (clk),
    .rst_n    (rst_n),
    .gpio_in  ({11'b0, btn_d, SW}),
    .gpio_out (gpio_out),
    .uart_rx  (UART_TXD_IN),
    .uart_tx  (UART_RXD_OUT),
    // Secure boot is off in this build (SECBOOT_GATE = 0, the default). boot_status (0 running, 1 booted,
    // 2 refused) is left unconnected: all 16 LEDs are driven from the GPIO. Stage D6 wires it to an RGB LED.
    .boot_status()
  );

  assign LED = gpio_out[15:0];

  // ── 7-segment display: four hex digits on AN[3:0], time-multiplexed ──
  // 50 MHz / 2^16 / 4 = 190 Hz per digit refresh; the anodes and segments are active low.
  reg [3:0] nib;
  reg [3:0] an_sel;
  always @(*) begin
    case (tick[15:14])
      2'd0: begin nib = gpio_out[19:16]; an_sel = 4'b1110; end
      2'd1: begin nib = gpio_out[23:20]; an_sel = 4'b1101; end
      2'd2: begin nib = gpio_out[27:24]; an_sel = 4'b1011; end
      default: begin nib = gpio_out[31:28]; an_sel = 4'b0111; end
    endcase
  end
  reg [6:0] seg;   // {g,f,e,d,c,b,a}, 1 = lit
  always @(*) begin
    case (nib)
      4'h0: seg = 7'b0111111; 4'h1: seg = 7'b0000110; 4'h2: seg = 7'b1011011; 4'h3: seg = 7'b1001111;
      4'h4: seg = 7'b1100110; 4'h5: seg = 7'b1101101; 4'h6: seg = 7'b1111101; 4'h7: seg = 7'b0000111;
      4'h8: seg = 7'b1111111; 4'h9: seg = 7'b1101111; 4'hA: seg = 7'b1110111; 4'hB: seg = 7'b1111100;
      4'hC: seg = 7'b0111001; 4'hD: seg = 7'b1011110; 4'hE: seg = 7'b1111001; default: seg = 7'b1110001;
    endcase
  end
  assign AN = {4'b1111, an_sel};
  assign {CG, CF, CE, CD, CC, CB, CA} = ~seg;
  assign DP = 1'b1;

endmodule
