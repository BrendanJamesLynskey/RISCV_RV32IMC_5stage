// ============================================================================
// stft_wf.v — the STFT demo's display memory and USB stream (slot 7 of the peripheral bus, 0x2000_0700)
//
//   frame buffer   128 bytes the core fills (four bins per word store), then COMMIT copies them as one column of the
//                  waterfall RAM (512 columns x 128 bins x 8 bits = 16 block RAMs) in 128 cycles and moves the write
//                  pointer on: the scroll costs nothing (the pixel side starts reading at the pointer, oldest column left)
//   text RAM       512 words of four characters (the firmware writes the labels and readouts; the pixel side reads)
//   USB stream     after a commit with the stream bit, a hardware serialiser sends the frame on its own UART line at
//                  50 MHz / (STREAM_DIV + 1) baud (1 Mbaud for 49), reading the column back through the RAM's core-side
//                  port, so the core does no byte-by-byte work.
//
// Words (addr[7:2]):  0..31 FB (write: four bins, bin 4w in [7:0])   32 CTRL (write: [0] commit, [1] and stream it)
//   33 H0 {hz_hi, hz_lo, flags, seq}   34 H1 {load%, cyc[23:16], cyc[15:8], cyc[7:0]}   35 H2 {peak bin, nbins, clip_hi, clip_lo}
//   36 STATUS (read) [0] copying, [1] streaming, [15:8] frames not streamed (the stream was busy), [31:16] frames committed
//   37 TEXT_ADDR (write, in words)   38 TEXT_DATA (write four characters, the first in [7:0]; the address then adds 1)
// Stream frame: A5 5A, then the 12 header bytes (H0, H1, H2 little-endian), nbins level bytes (bin 0 first), and a
// checksum byte = the sum modulo 256 of everything after the two sync bytes.
// ============================================================================
module stft_wf #(
  parameter [15:0] STREAM_DIV = 16'd49
)(
  input  wire        clk,
  input  wire        rst_n,
  input  wire [7:0]  s7_addr, input wire s7_wr, input wire [31:0] s7_wdata, output reg [31:0] s7_rdata,
  output reg         stream_tx,
  output reg  [8:0]  wptr_gray,
  output wire [6:0]  pk_bin,
  output wire        view_cqt,
  output wire        testpat,             // flags bit 7: eight colour bars instead of the picture (a video-path check)            // flags bit 1 of the header: the CQT view (note ticks instead of kilohertz ticks)
  // pixel side
  input  wire        pclk,
  input  wire [15:0] wf_raddr, output reg [7:0] wf_rdata,
  input  wire [8:0]  txt_raddr, output reg [31:0] txt_rdata
);
  wire [5:0] w7 = s7_addr[7:2];

  // ---- frame buffer: four byte lanes ----
  reg [7:0] fb0 [0:31], fb1 [0:31], fb2 [0:31], fb3 [0:31];
  always @(posedge clk) if (s7_wr && !w7[5]) begin
    fb0[w7[4:0]] <= s7_wdata[7:0];   fb1[w7[4:0]] <= s7_wdata[15:8];
    fb2[w7[4:0]] <= s7_wdata[23:16]; fb3[w7[4:0]] <= s7_wdata[31:24];
  end

  // ---- header registers, text pointer ----
  reg [31:0] h0, h1, h2;
  reg [8:0]  tptr;
  initial begin h0 = 32'd0; h1 = 32'd0; h2 = 32'd0; end
  reg [31:0] txt [0:511];
  always @(posedge clk) begin
    if (s7_wr && w7 == 6'd33) h0 <= s7_wdata;
    if (s7_wr && w7 == 6'd34) h1 <= s7_wdata;
    if (s7_wr && w7 == 6'd35) h2 <= s7_wdata;
    if (!rst_n) tptr <= 9'd0;
    else if (s7_wr && w7 == 6'd37) tptr <= s7_wdata[8:0];
    else if (s7_wr && w7 == 6'd38) tptr <= tptr + 1'b1;
    if (s7_wr && w7 == 6'd38) txt[tptr] <= s7_wdata;
  end
  assign pk_bin = h2[30:24];
  assign view_cqt = h0[9];
  assign testpat = h0[15];
  always @(posedge pclk) txt_rdata <= txt[txt_raddr];

  // ---- the waterfall RAM, two ports: A (core: write by the copy, read by the streamer), B (pixel: read) ----
  reg [7:0] wf [0:65535];
  reg [15:0] a_addr;
  reg        a_we;
  reg [7:0]  a_wdata, a_q;
  always @(posedge clk) begin
    if (a_we) wf[a_addr] <= a_wdata;
    a_q <= wf[a_addr];
  end
  always @(posedge pclk) wf_rdata <= wf[wf_raddr];

  // ---- commit: copy the frame buffer into column wptr ----
  reg [8:0]  wptr;
  reg        copying, want_stream;
  reg [6:0]  cidx;
  reg [15:0] frames;
  reg [7:0]  drops;
  reg [8:0]  col_snap, st_col;
  reg        st_start;                       // pulse: the copy finished and the stream bit was set
  wire [7:0] fb_byte = (cidx[1:0] == 2'd0) ? fb0[cidx[6:2]] : (cidx[1:0] == 2'd1) ? fb1[cidx[6:2]] :
                       (cidx[1:0] == 2'd2) ? fb2[cidx[6:2]] : fb3[cidx[6:2]];
  wire commit = s7_wr && w7 == 6'd32 && s7_wdata[0] && !copying;
  reg  st_busy;
  // streamer port-A request
  reg        sa_req;
  reg [6:0]  sa_bin;
  always @(*) begin
    a_we = copying; a_wdata = fb_byte; a_addr = {wptr, cidx};
    if (!copying) a_addr = {st_col, sa_bin};
  end
  always @(posedge clk) begin
    if (!rst_n) begin
      wptr <= 9'd0; copying <= 1'b0; cidx <= 7'd0; frames <= 16'd0; drops <= 8'd0; want_stream <= 1'b0;
      wptr_gray <= 9'd0; st_start <= 1'b0; col_snap <= 9'd0;
    end else begin
      st_start <= 1'b0;
      wptr_gray <= wptr ^ (wptr >> 1);
      if (commit) begin
        copying <= 1'b1; cidx <= 7'd0; want_stream <= s7_wdata[1]; col_snap <= wptr;
      end else if (copying) begin
        cidx <= cidx + 1'b1;
        if (cidx == 7'd127) begin
          copying <= 1'b0; wptr <= wptr + 1'b1; frames <= frames + 1'b1;
          if (want_stream) begin
            if (st_busy) drops <= (drops == 8'hFF) ? drops : drops + 1'b1; else st_start <= 1'b1;
          end
        end
      end
    end
  end

  // ---- the serial transmitter: 8N1 at STREAM_DIV + 1 clocks per bit ----
  reg [15:0] bcnt;
  reg [3:0]  bit_i;
  reg [9:0]  shifter;
  reg        tx_busy;
  reg        tx_go;
  reg [7:0]  tx_byte;
  always @(posedge clk) begin
    if (!rst_n) begin stream_tx <= 1'b1; tx_busy <= 1'b0; bcnt <= 16'd0; bit_i <= 4'd0; shifter <= 10'h3FF; end
    else if (!tx_busy) begin
      stream_tx <= 1'b1;
      if (tx_go) begin shifter <= {1'b1, tx_byte, 1'b0}; tx_busy <= 1'b1; bit_i <= 4'd0; bcnt <= STREAM_DIV; end
    end else begin
      stream_tx <= shifter[0];
      if (bcnt == 16'd0) begin
        bcnt <= STREAM_DIV; shifter <= {1'b1, shifter[9:1]};
        if (bit_i == 4'd9) tx_busy <= 1'b0; else bit_i <= bit_i + 1'b1;
      end else bcnt <= bcnt - 1'b1;
    end
  end

  // ---- the streamer: a state machine over the frame's bytes ----
  localparam [2:0] S_IDLE = 3'd0, S_NEXT = 3'd1, S_FETCH = 3'd2, S_CAP = 3'd3, S_SEND = 3'd4, S_WAIT = 3'd5;
  reg [2:0]  st;
  reg [8:0]  idx;                              // byte number in the frame
  reg [95:0] hdr;
  reg [7:0]  nbins, csum;
  always @(posedge clk) begin
    if (!rst_n) begin st <= S_IDLE; st_col <= 9'd0; idx <= 9'd0; st_busy <= 1'b0; tx_go <= 1'b0; sa_bin <= 7'd0; csum <= 8'd0; nbins <= 8'd128; hdr <= 96'd0; tx_byte <= 8'd0; end
    else begin
      tx_go <= 1'b0;
      case (st)
        S_IDLE: if (st_start) begin
          st_col <= col_snap; hdr <= {h2, h1, h0}; nbins <= h2[23:16]; idx <= 9'd0; csum <= 8'd0; st_busy <= 1'b1; st <= S_NEXT;
        end
        S_NEXT: begin                          // choose the byte
          if (idx == 9'd0) begin tx_byte <= 8'hA5; st <= S_SEND; end
          else if (idx == 9'd1) begin tx_byte <= 8'h5A; st <= S_SEND; end
          else if (idx < 9'd14) begin tx_byte <= hdr[8 * (idx - 9'd2) +: 8]; st <= S_SEND; end
          else if (idx < 9'd14 + {1'b0, nbins}) begin sa_bin <= idx - 9'd14; st <= S_FETCH; end
          else if (idx == 9'd14 + {1'b0, nbins}) begin tx_byte <= csum; st <= S_SEND; end
          else begin st <= S_IDLE; st_busy <= 1'b0; end
        end
        S_FETCH: if (!copying) st <= S_CAP;      // the address is on port A in this cycle (copy has priority)
        S_CAP: begin tx_byte <= a_q; st <= S_SEND; end
        S_SEND: begin
          tx_go <= 1'b1;
          if (idx >= 9'd2 && idx <= 9'd14 + {1'b0, nbins} - 9'd1) csum <= csum + tx_byte;
          st <= S_WAIT;
        end
        S_WAIT: if (!tx_busy && !tx_go) begin idx <= idx + 1'b1; st <= S_NEXT; end
        default: st <= S_IDLE;
      endcase
    end
  end

  always @(*) case (w7)
    6'd36: s7_rdata = {frames, drops, 6'd0, st_busy, copying};
    default: s7_rdata = 32'd0;
  endcase
endmodule
