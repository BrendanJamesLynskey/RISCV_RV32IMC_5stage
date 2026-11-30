// ============================================================================
// stft_vga.v — the STFT demo's picture: 1280x720 at 60 Hz, 74.25 MHz pixel clock (the timing of vga_dash.v)
//
//   x 128..1151, y 96..607   the waterfall: 512 columns drawn 2 pixels wide, 128 bins drawn 4 pixels high, bin 0 at the
//                            bottom, the oldest column at the left (read from the RAM starting at the write pointer, so
//                            the scroll is free); 8-bit level -> 'inferno' colour (stft_cmap.v)
//   x 1176..1199             the colour bar (level 0 at the bottom)
//   x 1156..1169             a marker at the peak bin's row
//   x 116..127               tick marks, every kHz, at the rows of 1..9 kHz (bin spacing 76.29 Hz, 4 pixels per bin)
//   everything else          text: 80 x 22 cells of 16x32 (the 8x16 font at 2x), the characters from the text RAM
// Pipeline: the RAM addresses are formed from the pixel counters, the RAMs answer one clock later, the colour map and
// the font one and two clocks after that; the sync pulses are delayed to match. Output is 4 bits per colour.
// ============================================================================
module stft_vga (
  input  wire        pclk,
  input  wire        rst_n,
  output wire [15:0] wf_raddr,
  input  wire [7:0]  wf_rdata,
  output wire [8:0]  txt_raddr,
  input  wire [31:0] txt_rdata,
  input  wire [8:0]  wptr_gray,
  input  wire [6:0]  pk_bin,
  input  wire        view_cqt,
  input  wire        testpat,             // eight colour bars (white, yellow, cyan, green, magenta, red, blue, black) instead of the picture
  output reg         hs, vs,
  output reg  [3:0]  r, g, b
);
  // ---- timing: 1650 x 750 total, 1280 x 720 active ----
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

  // ---- the write pointer (from the core clock, Gray code) and the peak bin, latched once per picture ----
  (* ASYNC_REG = "TRUE" *) reg [8:0] wg0, wg1;
  (* ASYNC_REG = "TRUE" *) reg [6:0] pk0, pk1;
  (* ASYNC_REG = "TRUE" *) reg cq0, cq1, tp0, tp1;
  reg cql;
  reg [8:0] wl;
  reg [6:0] pkl;
  wire [8:0] wbin = {wg1[8], wg1[8] ^ wg1[7], wg1[8] ^ wg1[7] ^ wg1[6], ^wg1[8:5], ^wg1[8:4], ^wg1[8:3], ^wg1[8:2], ^wg1[8:1], ^wg1[8:0]};
  always @(posedge pclk) begin
    wg0 <= wptr_gray; wg1 <= wg0; pk0 <= pk_bin; pk1 <= pk0; cq0 <= view_cqt; cq1 <= cq0; tp0 <= testpat; tp1 <= tp0;
    if (hc == 11'd0 && vc == 10'd0) begin wl <= wbin; pkl <= pk1; cql <= cq1; end
  end

  // ---- stage 0: addresses ----
  wire in_wf = (hc >= 11'd128) && (hc < 11'd1152) && (vc >= 10'd96) && (vc < 10'd608);
  wire [10:0] xw = hc - 11'd128;
  wire [9:0]  yw = vc - 10'd96;
  wire [8:0]  mcol = wl + xw[9:1];
  wire [6:0]  mbin = ~yw[8:2];
  wire [10:0] tidx = {vc[9:5], 6'd0} + {1'b0, vc[9:5], 4'd0} + {4'd0, hc[10:4]};   // row * 80 + col
  assign wf_raddr = {mcol, mbin};
  assign txt_raddr = tidx[10:2];
  reg [10:0] hc1;  reg [9:0] vc1;  reg in_wf1, tvalid1, act1, hs1, vs1;  reg [1:0] lane1;
  always @(posedge pclk) begin
    hc1 <= hc; vc1 <= vc; in_wf1 <= in_wf; lane1 <= tidx[1:0];
    tvalid1 <= (vc[9:5] < 5'd22) && (hc[10:4] < 7'd80);
    act1 <= active; hs1 <= hsync; vs1 <= vsync;
  end

  // ---- stage 1: the colour (waterfall, colour bar), the overlays, the character ----
  wire in_cb = (hc1 >= 11'd1176) && (hc1 < 11'd1200) && (vc1 >= 10'd96) && (vc1 < 10'd608);
  wire [9:0] ycb = vc1 - 10'd96;
  wire [7:0] cbv = ~ycb[8:1];
  wire [7:0] lvl = in_wf1 ? wf_rdata : in_cb ? cbv : 8'd0;
  wire [11:0] cm, cm_raw;
  stft_cmap u_cmap (.v(lvl), .rgb(cm_raw));
  // the dashboard's picture is never darker than 12'h111 inside the active area; keep the black of the colour map one step
  // above zero so the capture chain's signal detector sees the same kind of picture (a floor of 1 in each channel)
  assign cm = {(cm_raw[11:8] == 4'd0) ? 4'd1 : cm_raw[11:8], (cm_raw[7:4] == 4'd0) ? 4'd1 : cm_raw[7:4], (cm_raw[3:0] == 4'd0) ? 4'd1 : cm_raw[3:0]};
  // the peak marker: 14 x 4 pixels at the peak bin's row
  wire [9:0] pk_top = 10'd96 + {1'b0, ~pkl, 2'b00};
  wire in_mark = (hc1 >= 11'd1156) && (hc1 < 11'd1170) && (vc1 >= pk_top) && (vc1 < pk_top + 10'd4);
  // tick marks. STFT view: rows of 0..9 kHz = 606 - 52.43 k (bin centre; 4 pixels per bin, 76.29 Hz per bin).
  // CQT view: a semitone is 8 pixels (two display entries); the octaves (the A notes) have a longer tick.
  reg tick, tick_long;
  always @(*) begin
    tick = 1'b0; tick_long = 1'b0;
    if (!cql) case (vc1)
      10'd554, 10'd501, 10'd449, 10'd396, 10'd344, 10'd291, 10'd239, 10'd187, 10'd134, 10'd606: tick = 1'b1;
      default: ;
    endcase else begin
      if (vc1 <= 10'd606 && vc1 >= 10'd126 && vc1[2:0] == 3'd6) tick = 1'b1;
      case (vc1) 10'd606, 10'd510, 10'd414, 10'd318, 10'd222, 10'd126: tick_long = 1'b1; default: ; endcase
    end
  end
  wire in_tick = ((hc1 >= 11'd116) && (hc1 < 11'd128) && tick) || ((hc1 >= 11'd104) && (hc1 < 11'd128) && tick_long);
  wire in_frame = (((hc1 == 11'd127) || (hc1 == 11'd1152)) && (vc1 >= 10'd95) && (vc1 <= 10'd608)) ||
                  (((vc1 == 10'd95) || (vc1 == 10'd608)) && (hc1 >= 11'd127) && (hc1 <= 11'd1152));
  wire [31:0] tw = txt_rdata;
  wire [7:0]  ch1 = !tvalid1 ? 8'h20 : lane1[1] ? (lane1[0] ? tw[31:24] : tw[23:16]) : (lane1[0] ? tw[15:8] : tw[7:0]);
  reg [11:0] bars;
  always @(*) begin
    if (hc1 < 11'd160) bars = 12'hFFF; else if (hc1 < 11'd320) bars = 12'hFF0; else if (hc1 < 11'd480) bars = 12'h0FF;
    else if (hc1 < 11'd640) bars = 12'h0F0; else if (hc1 < 11'd800) bars = 12'hF0F; else if (hc1 < 11'd960) bars = 12'hF00;
    else if (hc1 < 11'd1120) bars = 12'h00F; else bars = 12'h000;
  end
  reg [11:0] base2;
  reg [7:0]  ch2;
  reg [3:0]  grow2;  reg [2:0] gcol2;
  reg act2, hs2, vs2;
  always @(posedge pclk) begin
    base2 <= tp1 ? bars : (in_wf1 || in_cb) ? cm : in_mark ? 12'hEEE : (in_tick || in_frame) ? 12'h999 : 12'h111;
    ch2 <= ch1; grow2 <= vc1[4:1]; gcol2 <= hc1[3:1];
    act2 <= act1; hs2 <= hs1; vs2 <= vs1;
  end

  // ---- stage 2: the font bit and the pixel ----
  wire [7:0] fbits;
  font_rom u_font (.ch(ch2 - 8'd32), .row(grow2), .bits(fbits));
  wire txt = (ch2 >= 8'h21) && (ch2 <= 8'h5F) && fbits[3'd7 - gcol2];
  always @(posedge pclk) begin
    hs <= hs2; vs <= vs2;
    if (!act2)    {r, g, b} <= 12'h000;
    else if (txt && !tp1) {r, g, b} <= 12'hEEE;
    else          {r, g, b} <= base2;
  end
endmodule
