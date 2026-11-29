// ============================================================================
// vga_dash.v — the live dashboard, drawn by hardware: 1280x720 at 60 Hz, 74.25 MHz pixel clock
//
// Nothing here is software: the core's counters become numbers in dash_core.v (core clock), and this
// module (pixel clock) copies the latest set when `upd` toggles and draws it:
//   - a CPI stack bar, 1024 pixels = every cycle of the last interval, one colour per cause (the colours of
//     the project site's CPI chart), the first segment being the cycles that retired an instruction;
//   - IPC, the mispredicted share of branches, and I-cache and D-cache stalls per 1000 instructions, as
//     numbers and bars;
//   - the program name (16 characters the software writes to 0x2000_0400) and the core clock;
//   - a history graph of IPC, 128 samples of 8 pixels, the oldest at the left.
// Text is an 8x16 font shown at 2x (a 16x32 cell, 80 columns by 22 rows; dash_text.v says what is in each
// cell). Output is a 4-bit-per-colour resistor ladder; the sync pulses are positive, as 720p60 requires.
// The picture is built in two register stages (what is at this pixel; the font bit and the colour).
// ============================================================================
module vga_dash #(
  parameter CLK_MHZ = 50
)(
  input  wire         pclk,
  input  wire         rst_n,
  input  wire         upd,
  input  wire [131:0] seg_flat,
  input  wire [9:0]   ipc_pm, mp_pm, ic_pm, dc_pm,
  input  wire [127:0] name,          // 16 ASCII characters, the first in [127:120]
  output reg          hs, vs,
  output reg  [3:0]   r, g, b
);
  // ---- 1280x720 @ 60: 1650 x 750 total ----
  reg [10:0] hc;
  reg [9:0]  vc;
  always @(posedge pclk or negedge rst_n) begin
    if (!rst_n) begin hc <= 0; vc <= 0; end
    else if (hc == 11'd1649) begin hc <= 0; vc <= (vc == 10'd749) ? 10'd0 : vc + 1'b1; end
    else hc <= hc + 1'b1;
  end
  wire active = (hc < 11'd1280) && (vc < 10'd720);
  wire hsync  = (hc >= 11'd1390) && (hc < 11'd1430);
  wire vsync  = (vc >= 10'd725) && (vc < 10'd730);

  // ---- copy the numbers when the core domain says they are new ----
  (* ASYNC_REG = "TRUE" *) reg [2:0] upd_s;
  reg [131:0] seg_q;
  reg [9:0]   ipc_q, mp_q, ic_q, dc_q;
  reg [127:0] name_q;
  reg [10:0]  bnd [0:11];
  reg [7:0]   hist [0:127];
  reg [6:0]   wr_ptr;
  reg [3:0]   dg [0:14];           // digits: 0..3 IPC, 4..6 mispredict, 7..9 I-cache, 10..12 D-cache, 13..14 clock
  integer i;
  wire newdata = upd_s[2] ^ upd_s[1];
  wire [9:0] hv = (ipc_pm >> 3) + (ipc_pm >> 4);      // IPC permille as a bar height: 192 px = 1.0
  wire [9:0] ipc3 = (ipc_pm >= 10'd1000) ? 10'd0 : ipc_pm;
  always @(posedge pclk or negedge rst_n) begin
    if (!rst_n) begin
      upd_s <= 3'b000; seg_q <= 0; ipc_q <= 0; mp_q <= 0; ic_q <= 0; dc_q <= 0; name_q <= {16{8'h20}}; wr_ptr <= 0;
      for (i = 0; i < 12; i = i + 1) bnd[i] <= 0;
      for (i = 0; i < 128; i = i + 1) hist[i] <= 0;
      for (i = 0; i < 15; i = i + 1) dg[i] <= 0;
    end else begin
      upd_s <= {upd_s[1:0], upd};
      for (i = 0; i < 11; i = i + 1) bnd[i+1] <= bnd[i] + seg_q[i*11 +: 11];   // settles within 11 pixels of a copy
      if (newdata) begin
        seg_q <= seg_flat; ipc_q <= ipc_pm; mp_q <= mp_pm; ic_q <= ic_pm; dc_q <= dc_pm; name_q <= name;
        hist[wr_ptr] <= hv[7:0];
        wr_ptr <= wr_ptr + 1'b1;
        dg[0] <= (ipc_pm >= 10'd1000) ? 4'd1 : 4'd0;
        dg[1] <= ipc3 / 10'd100;  dg[2] <= (ipc3 % 10'd100) / 10'd10;  dg[3] <= ipc3 % 10'd10;
        dg[4] <= mp_pm / 10'd100; dg[5] <= (mp_pm % 10'd100) / 10'd10; dg[6] <= mp_pm % 10'd10;
        dg[7] <= (ic_pm % 10'd1000) / 10'd100; dg[8] <= (ic_pm % 10'd100) / 10'd10; dg[9] <= ic_pm % 10'd10;
        dg[10] <= (dc_pm % 10'd1000) / 10'd100; dg[11] <= (dc_pm % 10'd100) / 10'd10; dg[12] <= dc_pm % 10'd10;
      end
      dg[13] <= CLK_MHZ / 10; dg[14] <= CLK_MHZ % 10;
    end
  end

  // ---- stage A: what is at this pixel ----
  wire [7:0] code;
  dash_text u_text (.row(vc[9:5]), .col(hc[10:4]), .code(code));
  reg [7:0] ch;
  always @(*) begin
    ch = code;
    if (code >= 8'h80 && code <= 8'h8E) ch = 8'h30 + dg[code[3:0]];
    else if (code[7:4] == 4'hA) ch = name_q[8*(15-code[3:0]) +: 8];
  end
  // colour of a cause segment, as in the site's CPI chart: retired, load-use, mul-use, csr-use, mul/div,
  // mispredict, trap/mret/fence.i, I-cache, D-cache, straddle, other
  function [11:0] col_of;
    input [3:0] s;
    case (s)
      4'd0:  col_of = 12'hDDD;  4'd1: col_of = 12'hE90;  4'd2: col_of = 12'hD50;  4'd3: col_of = 12'h888;
      4'd4:  col_of = 12'hC7A;  4'd5: col_of = 12'h07B;  4'd6: col_of = 12'h666;  4'd7: col_of = 12'h5BE;
      4'd8:  col_of = 12'h097;  4'd9: col_of = 12'hFE4;  default: col_of = 12'h444;
    endcase
  endfunction
  wire [10:0] bx = hc - 11'd128;                        // x within the 1024-pixel bar / graph
  wire in_bar_x = (hc >= 11'd128) && (hc < 11'd1152);
  reg [3:0] bs;
  integer j;
  always @(*) begin
    bs = 4'd10;
    for (j = 10; j >= 0; j = j - 1) if (bx < bnd[j+1]) bs = j[3:0];
  end
  wire [10:0] mrow_w = (vc[9:5] == 5'd7) ? {1'b0, (ipc_q >> 1) + (ipc_q >> 2)} :
                       (vc[9:5] == 5'd8) ? {1'b0, (mp_q  >> 1) + (mp_q  >> 2)} :
                       (vc[9:5] == 5'd9) ? {1'b0, (ic_q  >> 1) + (ic_q  >> 2)} : {1'b0, (dc_q >> 1) + (dc_q >> 2)};
  wire in_mrow = (vc[9:5] >= 5'd7) && (vc[9:5] <= 5'd10) && (vc[4:0] >= 5'd6) && (vc[4:0] < 5'd26) &&
                 (hc >= 11'd480) && (hc < 11'd480 + ((mrow_w > 11'd750) ? 11'd750 : mrow_w));
  wire [3:0] mcol = (vc[9:5] == 5'd7) ? 4'd0 : (vc[9:5] == 5'd8) ? 4'd5 : (vc[9:5] == 5'd9) ? 4'd7 : 4'd8;
  wire [6:0] hi_idx = wr_ptr + bx[9:3];
  wire [7:0] hval   = hist[hi_idx];
  wire [9:0] up_y   = 10'd703 - vc;                    // pixels above the graph's baseline
  wire in_hist = in_bar_x && (vc >= 10'd512) && (vc < 10'd704) && (up_y < {2'b0, hval});

  reg        a_act, a_hs, a_vs, a_txt, a_bar;
  reg [5:0]  a_ch6;
  reg [3:0]  a_grow;
  reg [2:0]  a_gcol;
  reg [11:0] a_rgb;
  always @(posedge pclk) begin
    a_act <= active; a_hs <= hsync; a_vs <= vsync;
    a_txt <= (ch >= 8'h21) && (ch <= 8'h5F);
    a_ch6 <= ch - 8'd32;
    a_grow <= vc[4:1]; a_gcol <= hc[3:1];
    a_bar <= 1'b0; a_rgb <= 12'h111;
    if (code[7:4] == 4'hE) begin                          // legend swatch
      if (hc[3:0] >= 4'd2 && hc[3:0] < 4'd14 && vc[4:0] >= 5'd6 && vc[4:0] < 5'd26) begin a_bar <= 1'b1; a_rgb <= col_of(code[3:0]); end
    end else if (in_bar_x && vc >= 10'd104 && vc < 10'd152) begin
      a_bar <= 1'b1; a_rgb <= (bx < bnd[11]) ? col_of(bs) : 12'h222;
    end else if (in_mrow) begin a_bar <= 1'b1; a_rgb <= col_of(mcol); end
    else if (in_hist) begin a_bar <= 1'b1; a_rgb <= col_of(4'd0); end
    else if (in_bar_x && vc == 10'd704) begin a_bar <= 1'b1; a_rgb <= 12'h888; end   // the graph's baseline
  end

  // ---- stage B: the font bit, and the pixel ----
  wire [7:0] fbits;
  font_rom u_font (.ch(a_ch6), .row(a_grow), .bits(fbits));
  wire fpix = a_txt && fbits[3'd7 - a_gcol];
  always @(posedge pclk) begin
    hs <= a_hs; vs <= a_vs;
    if (!a_act)      {r, g, b} <= 12'h000;
    else if (fpix)   {r, g, b} <= 12'hEEE;
    else if (a_bar)  {r, g, b} <= a_rgb;
    else             {r, g, b} <= 12'h111;
  end
endmodule
