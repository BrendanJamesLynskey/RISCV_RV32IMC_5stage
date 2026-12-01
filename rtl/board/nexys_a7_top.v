// ============================================================================
// nexys_a7_top.v — BRV32P on the Digilent Nexys A7-100T
//
//   100 MHz oscillator -> MMCM -> 50 MHz core clock (board_clk.v)
//   CPU_RESETN button / MMCM not locked -> reset, released on a clock edge
//   UART  : USB-UART bridge, 115200 8N1 (UART_TXD_IN is the FPGA's RX: the
//           names are from the host's side)
//   Banner: SW15 up shows " 8AU32P " on all 8 digits (static, fixed segment patterns); SW15 down = the hex digits
//           below. SW15 is also still a GPIO input bit, unchanged.
//           Running-demo code: a demo firmware writes two ASCII characters to the dashboard channel at 0x2000_0410
//           (dash_addr 0x10, bits [15:8] left, [7:0] right; 0 = no code). Banner: "8AU32P" on digits 7..2 and the
//           code on digits 1..0; hex mode: the code on digits 7..6 (5..4 blank), the hex digits stay on 3..0.
//   GPIO  : bits [15:0]  in = switches,   out = LEDs
//           bits [20:16] in = buttons (debounced; C, U, L, R, D)
//           bits [31:16] out = the four right-hand 7-segment digits, as hex
//   Test harness (HARNESS_EN = 1, doc/test_harness.md): a hardware frame decoder on the UART RX pin that overrides the
//           switches and buttons, resets or holds the SoC and snapshots the state, with the CPU hung or in reset.
//           SW15 up = LOCAL (override off), down = REMOTE (override on, LD15 lit). MMIO slot 0x2000_0800.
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
  parameter [15:0] UART_CLK_DIV = 16'd433,     // 50 MHz / 115200 = 434.03 -> bit period 434 cycles
  parameter DASH_LOG2 = 22,                    // the dashboard's interval: 2^22 core cycles = 84 ms
  // STFT demo (doc/stft_demo.md): 1 builds the PDM microphone, the sample ring, the spectrogram picture (720p) and the
  // USB stream in place of the performance dashboard. 0 (default): the board is as before, the audio pins idle.
  parameter STFT = 0,
  parameter [15:0] STREAM_DIV = 16'd49,        // the stream's UART: 50 MHz / 50 = 1 Mbaud
  parameter STFT_WAKE = 1100000,               // the mic's wake-up time in core clocks (22 ms at 50 MHz)
  // Secure boot (doc/secure_boot.md), off by default: the board builds that do not set these are unchanged.
  parameter         SECBOOT_GATE = 1'b0,       // 1: fetches outside the ROM wait for the fuse block's BOOTED
  parameter [255:0] FUSE_HASH    = 256'd0,     // the application's SHA-256 (fpga/secboot/build_board.sh writes it)
  parameter [31:0]  ROM_BASE     = 32'h8000_0000,
  parameter [31:0]  ROM_LIMIT    = 32'h8000_4000,
  parameter [31:0]  RESET_PC     = 32'h0000_0000,  // 32'h8000_0000 for the secure-boot build: the ROM's base
  // Soak build (doc/board_soak.md), off by default: the board builds that do not set these are unchanged.
  parameter         SOAK_BREAK_RESET = 1'b0,   // 1: a serial BREAK (UART_TXD_IN low for 2^20 clocks, 21 ms) resets the SoC
  parameter         DASH_EN      = 1'b1,       // 0: no dashboard (the simulations of the soak: the picture is what makes them slow)
  // Test harness (doc/test_harness.md), off by default: the builds that do not set this are unchanged.
  parameter         HARNESS_EN   = 1'b0,       // 1: the in-FPGA test harness (REQ-TH-1)
  parameter         HARNESS_IDLE_CLKS = 100000 // the RX idle gap that arms the harness decoder: 2 ms at 50 MHz (shorter only in simulation)
)(
  input  wire        CLK100MHZ,
  input  wire        CPU_RESETN,
  input  wire [15:0] SW,
  input  wire        BTNC, BTNU, BTNL, BTNR, BTND,
  output wire [15:0] LED,
  output wire        LED16_R, LED16_G, LED16_B, LED17_R, LED17_G, LED17_B,   // RGB LEDs: boot status
  output wire        CA, CB, CC, CD, CE, CF, CG, DP,
  output wire [7:0]  AN,
  input  wire        UART_TXD_IN,
  output wire        UART_RXD_OUT,
  output wire [3:0]  VGA_R, VGA_G, VGA_B,
  output wire        VGA_HS, VGA_VS,
  // PDM microphone and audio jack (used when STFT = 1; idle otherwise)
  output wire        M_CLK, M_LRSEL,
  input  wire        M_DATA,
  output wire        AUD_PWM,                  // open drain: pulled low or released, never driven high
  output wire        AUD_SD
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

  // ── Soak build: the host resets the SoC with a serial BREAK (the board has no other reset line a program can reach) ──
  // UART_TXD_IN (the FPGA's RX) idle is high; a BREAK holds it low far longer than any frame (a byte is 10 bits: 87 us
  // at 115200). The SoC stays in reset until the line is high again. The clock and the buttons are not touched.
  reg [20:0] brk_cnt;
  reg        brk_q1, brk_q2;
  wire       brk = SOAK_BREAK_RESET && brk_cnt[20];
  always @(posedge clk) begin
    brk_q1 <= UART_TXD_IN; brk_q2 <= brk_q1;
    if (brk_q2) brk_cnt <= 21'd0;
    else if (!brk_cnt[20]) brk_cnt <= brk_cnt + 21'd1;
  end
  initial begin brk_cnt = 21'd0; brk_q1 = 1'b1; brk_q2 = 1'b1; end
  wire soc_hold;                                 // the harness' soft reset or hold (0 without the harness)
  wire soc_rst_n = rst_n & ~brk & ~soc_hold;

  // ── The SoC ─────────────────────────────────────────────────────────
  wire [31:0] gpio_out;
  wire [1:0]  boot_status;
  wire [479:0] perf_cnt;
  wire [7:0]  dash_addr;
  wire        dash_wr;
  wire [31:0] dash_wdata;
  wire [2:0]  x_slot;
  wire [7:0]  x_addr;
  wire        x_rd, x_wr;
  wire [31:0] x_wdata, x_rdata;
  wire        soc_uart_tx;
  wire [20:0] gpio_in_w;
  wire        soc_rx, h_tx, h_remote, h_rx_mask;
  wire [7:0]  h_addr;
  wire        h_rd, h_wr;
  wire [31:0] h_wdata, h_rdata;
  brv32p_soc #(
    .MEM_DEPTH    (MEM_DEPTH),
    .INIT_FILE    (INIT_FILE),
    .UART_CLK_DIV (UART_CLK_DIV),
    .RESET_PC     (RESET_PC),
    .FUSE_HASH    (FUSE_HASH),
    .SECBOOT_GATE (SECBOOT_GATE),
    .ROM_BASE     (ROM_BASE),
    .ROM_LIMIT    (ROM_LIMIT)
  ) u_soc (
    .clk      (clk),
    .rst_n    (soc_rst_n),
    .gpio_in  ({11'b0, gpio_in_w}),
    .gpio_out (gpio_out),
    .uart_rx  (soc_rx),
    .uart_tx  (soc_uart_tx),
    // boot_status: 0 running, 1 booted, 2 refused. Always 0 when SECBOOT_GATE = 0 (the fuse STATUS is only
    // written by the secure-boot ROM). It drives the RGB LEDs and, when refused, the display.
    .boot_status(boot_status),
    .dash_addr(dash_addr), .dash_wr(dash_wr), .dash_wdata(dash_wdata),
    .x_slot(x_slot), .x_addr(x_addr), .x_rd(x_rd), .x_wr(x_wr), .x_wdata(x_wdata), .x_rdata(x_rdata),
    .h_addr(h_addr), .h_rd(h_rd), .h_wr(h_wr), .h_wdata(h_wdata), .h_rdata(h_rdata),
    .perf_cnt (perf_cnt)
  );

  // ── Test harness: the override at the one place the physical inputs reach the core, and the UART frame decoder ──
  wire tx_pre;      // the SoC's TX (ANDed with the STFT stream in that build), before the harness' reply
  generate if (HARNESS_EN) begin : g_th
    test_harness #(.IDLE_CLKS(HARNESS_IDLE_CLKS)) u_th (
      .clk(clk), .rst_n(rst_n), .soc_rst_n(soc_rst_n),
      .rx_pin(UART_TXD_IN), .tx_line(tx_pre), .rx_mask(h_rx_mask), .h_tx(h_tx),
      .sw_phys(SW), .btn_phys(btn_d), .gpio_in_eff(gpio_in_w), .remote(h_remote), .soc_hold(soc_hold),
      .gpio_out(gpio_out), .boot_status(boot_status), .perf_cnt(perf_cnt),
      .c_addr(h_addr), .c_rd(h_rd), .c_wr(h_wr), .c_wdata(h_wdata), .c_rdata(h_rdata));
    assign soc_rx = UART_TXD_IN | h_rx_mask;      // the CPU sees the sync byte at most, never the rest of a harness frame
  end else begin : g_noth
    assign gpio_in_w = {btn_d, SW};
    assign soc_rx    = UART_TXD_IN;
    assign soc_hold  = 1'b0;
    assign h_tx = 1'b1; assign h_remote = 1'b0; assign h_rx_mask = 1'b0;
    assign h_rdata = 32'd0;
  end endgenerate

  generate if (STFT == 0 && DASH_EN) begin : g_dash
    // ── The dashboard: the program name (software), the numbers (the counters), the picture (hardware) ──
    reg [31:0] nw [0:3];
    always @(posedge clk or negedge rst_n) begin
      if (!rst_n) begin nw[0] <= "    "; nw[1] <= "    "; nw[2] <= "    "; nw[3] <= "    "; end
      else if (dash_wr && dash_addr[7:4] == 4'd0) nw[dash_addr[3:2]] <= dash_wdata;
    end
    wire [127:0] name = {nw[0][7:0], nw[0][15:8], nw[0][23:16], nw[0][31:24],
                         nw[1][7:0], nw[1][15:8], nw[1][23:16], nw[1][31:24],
                         nw[2][7:0], nw[2][15:8], nw[2][23:16], nw[2][31:24],
                         nw[3][7:0], nw[3][15:8], nw[3][23:16], nw[3][31:24]};
    wire [131:0] seg_flat;
    wire [9:0]   ipc_pm, mp_pm, ic_pm, dc_pm;
    wire         upd;
    dash_core #(.LOG2(DASH_LOG2)) u_dash (
      .clk(clk), .rst_n(rst_n), .perf_cnt(perf_cnt), .seg_flat(seg_flat),
      .ipc_pm(ipc_pm), .mp_pm(mp_pm), .ic_pm(ic_pm), .dc_pm(dc_pm), .upd(upd)
    );
    wire pclk, prst_n;
    pix_clk #(.USE_MMCM(USE_MMCM)) u_pclk (.clk_in(CLK100MHZ), .pclk(pclk), .rst_n(prst_n));
    vga_dash #(.CLK_MHZ(50)) u_vga (
      .pclk(pclk), .rst_n(prst_n), .upd(upd), .seg_flat(seg_flat),
      .ipc_pm(ipc_pm), .mp_pm(mp_pm), .ic_pm(ic_pm), .dc_pm(dc_pm), .name(name),
      .hs(VGA_HS), .vs(VGA_VS), .r(VGA_R), .g(VGA_G), .b(VGA_B)
    );
    assign x_rdata = 32'd0;
    assign M_CLK = 1'b0;  assign M_LRSEL = 1'b0;  assign AUD_PWM = 1'bz;  assign AUD_SD = 1'b0;
    assign tx_pre = soc_uart_tx;
  end else if (STFT == 0) begin : g_nodash
    // DASH_EN = 0 (the soak's simulations: the picture is what makes them slow): no picture, no audio
    assign {VGA_HS, VGA_VS, VGA_R, VGA_G, VGA_B} = 14'd0;
    assign x_rdata = 32'd0;
    assign M_CLK = 1'b0;  assign M_LRSEL = 1'b0;  assign AUD_PWM = 1'bz;  assign AUD_SD = 1'b0;
    assign tx_pre = soc_uart_tx;
  end else begin : g_stft
    // The STFT demo: the audio front end and the display memory on the extension bus, the 720p picture from the
    // second MMCM (as the dashboard), and the stream's UART line ANDed with the SoC's (both idle high).
    wire pclk, prst_n, stream_tx, pwm_low;
    pix_clk #(.USE_MMCM(USE_MMCM)) u_pclk (.clk_in(CLK100MHZ), .pclk(pclk), .rst_n(prst_n));
    stft_hw #(.STREAM_DIV(STREAM_DIV), .WAKE(STFT_WAKE)) u_stft (
      .clk(clk), .rst_n(rst_n), .x_slot(x_slot), .x_addr(x_addr), .x_rd(x_rd), .x_wr(x_wr), .x_wdata(x_wdata), .x_rdata(x_rdata),
      .m_clk(M_CLK), .m_lrsel(M_LRSEL), .m_data(M_DATA), .aud_pwm_low(pwm_low), .aud_sd(AUD_SD), .stream_tx(stream_tx),
      .pclk(pclk), .prst_n(prst_n), .hs(VGA_HS), .vs(VGA_VS), .r(VGA_R), .g(VGA_G), .b(VGA_B));
    assign AUD_PWM = pwm_low ? 1'b0 : 1'bz;
    assign tx_pre = soc_uart_tx & stream_tx;
  end endgenerate

  assign UART_RXD_OUT = HARNESS_EN ? (tx_pre & h_tx) : tx_pre;     // replies are ANDed onto the line, as the stream is

  // LD15 shows REMOTE (SW15 down, the override applies) when the harness is built; otherwise the GPIO's bit
  assign LED = HARNESS_EN ? {h_remote, gpio_out[14:0]} : gpio_out[15:0];

  // Secure-boot status: red = refused (2), green = booted (1); blue unused. LD16 and LD17 show the same.
  wire sb_refused = (boot_status == 2'd2);
  wire sb_booted  = (boot_status == 2'd1);
  assign {LED16_R, LED17_R} = {2{sb_refused}};
  assign {LED16_G, LED17_G} = {2{sb_booted}};
  assign {LED16_B, LED17_B} = 2'b00;
  // Display: with the gate on and the image refused, show 'dEAd' (the application never ran, so the GPIO is
  // idle); otherwise the GPIO's digits (the application writes '600d' after a boot).
  wire [15:0] disp_hex = (SECBOOT_GATE && sb_refused) ? 16'hDEAD : gpio_out[31:16];

  // ── 7-segment display ──
  // SW15 down: four hex digits on AN[3:0] from disp_hex, time-multiplexed (50 MHz / 2^16 / 4 = 190 Hz per digit).
  // SW15 up: the banner " 8AU32P " on all eight digits (50 MHz / 2^18 = 190 Hz per digit). The anodes and
  // segments are active low. SW15 goes through its own 2-flop synchroniser; the GPIO path is untouched.
  reg [1:0] bsw;
  reg [17:0] mcnt;
  always @(posedge clk) begin bsw <= {bsw[0], SW[15]}; mcnt <= mcnt + 18'd1; end
  initial begin bsw = 2'b00; mcnt = 18'd0; end
  wire banner = bsw[1];
  reg [3:0] nib;
  reg [3:0] an_sel;
  always @(*) begin
    case (tick[15:14])
      2'd0: begin nib = disp_hex[3:0];   an_sel = 4'b1110; end
      2'd1: begin nib = disp_hex[7:4];   an_sel = 4'b1101; end
      2'd2: begin nib = disp_hex[11:8];  an_sel = 4'b1011; end
      default: begin nib = disp_hex[15:12]; an_sel = 4'b0111; end
    endcase
  end
  // {g,f,e,d,c,b,a}, 1 = lit
  function [6:0] hex7(input [3:0] n);
    case (n)
      4'h0: hex7 = 7'b0111111; 4'h1: hex7 = 7'b0000110; 4'h2: hex7 = 7'b1011011; 4'h3: hex7 = 7'b1001111;
      4'h4: hex7 = 7'b1100110; 4'h5: hex7 = 7'b1101101; 4'h6: hex7 = 7'b1111101; 4'h7: hex7 = 7'b0000111;
      4'h8: hex7 = 7'b1111111; 4'h9: hex7 = 7'b1101111; 4'hA: hex7 = 7'b1110111; 4'hB: hex7 = 7'b1111100;
      4'hC: hex7 = 7'b0111001; 4'hD: hex7 = 7'b1011110; 4'hE: hex7 = 7'b1111001; default: hex7 = 7'b1110001;
    endcase
  endfunction
  wire [6:0] seg = hex7(nib);

  // The running demo's code (see the header): two ASCII characters, written by the demo firmware.
  reg [15:0] demo_code;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) demo_code <= 16'd0;
    else if (dash_wr && dash_addr == 8'h10) demo_code <= dash_wdata[15:0];
  end
  wire has_code = |demo_code;
  // Glyphs for the code characters: 0-9, d, S, o, t, b, u, blank (space or 0x00) and '-' for anything else.
  function [6:0] glyph(input [7:0] c);
    case (c)
      "0": glyph = hex7(4'h0); "1": glyph = hex7(4'h1); "2": glyph = hex7(4'h2); "3": glyph = hex7(4'h3);
      "4": glyph = hex7(4'h4); "5": glyph = hex7(4'h5); "6": glyph = hex7(4'h6); "7": glyph = hex7(4'h7);
      "8": glyph = hex7(4'h8); "9": glyph = hex7(4'h9);
      "d": glyph = 7'b1011110;   // d
      "S": glyph = 7'b1101101;   // S (as 5)
      "o": glyph = 7'b1011100;   // o
      "t": glyph = 7'b1111000;   // t
      "b": glyph = 7'b1111100;   // b
      "u": glyph = 7'b0011100;   // u
      " ", 8'h00: glyph = 7'b0000000;
      default: glyph = 7'b1000000;   // '-'
    endcase
  endfunction
  wire [2:0] ds = mcnt[17:15];   // the digit being driven when all eight are scanned
  // banner, digit 7 (leftmost) to digit 0: ' ' 8 A U 3 2 P ' ' (BRV32P in capitals as far as 7 segments allow);
  // with a code: 8 A U 3 2 P c1 c0
  reg [6:0] bseg;
  always @(*) begin
    case (ds)
      3'd7: bseg = has_code ? 7'b1111111 : 7'b0000000;   // 8 (B on 7 segments) / ' '
      3'd6: bseg = has_code ? 7'b1110111 : 7'b1111111;   // A (R on 7 segments) / 8
      3'd5: bseg = has_code ? 7'b0111110 : 7'b1110111;   // U (V on 7 segments) / A
      3'd4: bseg = has_code ? 7'b1001111 : 7'b0111110;   // 3 / U
      3'd3: bseg = has_code ? 7'b1011011 : 7'b1001111;   // 2 / 3
      3'd2: bseg = has_code ? 7'b1110011 : 7'b1011011;   // P / 2
      3'd1: bseg = has_code ? glyph(demo_code[15:8]) : 7'b1110011;   // code, left / P
      default: bseg = has_code ? glyph(demo_code[7:0]) : 7'b0000000; // code, right / ' '
    endcase
  end
  // hex mode with a code: eight digits scanned; 3..0 the hex digits, 5..4 blank, 7..6 the code
  reg [6:0] hseg;
  always @(*) begin
    case (ds)
      3'd0: hseg = hex7(disp_hex[3:0]);   3'd1: hseg = hex7(disp_hex[7:4]);
      3'd2: hseg = hex7(disp_hex[11:8]);  3'd3: hseg = hex7(disp_hex[15:12]);
      3'd6: hseg = glyph(demo_code[7:0]); 3'd7: hseg = glyph(demo_code[15:8]);
      default: hseg = 7'b0000000;
    endcase
  end
  wire scan8 = banner | has_code;
  wire [7:0] an_scan8 = ~(8'd1 << ds);
  assign AN = scan8 ? an_scan8 : {4'b1111, an_sel};
  wire [6:0] seg_sel = banner ? bseg : (has_code ? hseg : seg);
  assign {CG, CF, CE, CD, CC, CB, CA} = ~seg_sel;
  assign DP = 1'b1;

endmodule
