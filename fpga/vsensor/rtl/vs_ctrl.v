// ============================================================================
// vs_ctrl.v — UART frame engine and register file
//
// Frames, both ways (the same framing as doc/kem_demo.md):
//   0xC3 | type | len u16 LE | payload | CRC-16/CCITT-FALSE u16 LE over type, len, payload
//
//   host -> target                           target -> host
//   0x00 PING                                0x80 HELLO  id u32 | taps u16 | groups u8 | safe groups u8
//   0x01 WRITE  addr u8 | data u32           0x81 REG    addr u8 | data u32 (the value read back)
//   0x02 READ   addr u8                      0x81 REG
//   0x03 READBUF start u16 | count u16       0x83 BUF    start u16 | count u16 | count x u32 (logical
//        (logical words; 0 = oldest)              words, little endian, count clamped to the capture)
//                                            0x84 STREAM 50-byte window summary (vs_stream.v)
//                                            0xFF NAK    reason u8: 1 bad CRC, 2 unknown type, 3 bad length
// A command that arrives while a frame is being sent waits for it to end (stream frames are held back meanwhile);
// the host sends one command at a time and waits for its reply.
//
// Capture word (32 bits, one per sample): [7:0] near count, [15:8] other-region count, [23:16] far count,
//   [24] STEP level (the load wave) at the sample, [25] trigger sample, [26] any sensor out of range,
//   [31:28] running sample index mod 16 (a missing sample shows as a jump).
//
// Register map (32-bit, address u8; W = writable, P = write 1 to pulse)
//   00 ID R 0x56530100       01 STATUS R: 0 locked, 1 armed, 2 done, 3 load running, 4 sweeping, 5 xadc valid,
//   02 CTRL P: 0 ARM, 1 SOFT_TRIG, 2 LOAD_START, 3 LOAD_STOP, 4 PS_INC, 5 PS_DEC, 6 CLEAR     6 interlock open,
//   03 CAP_DEC W log2 decimation of the capture (0 = every sample, 100 MS/s)   7 sat seen, 8 ps busy, 9 stream lost
//   04 PRE W (default 64)    05 POST W (default 960)    06 TRIG_SRC W: 0 soft, 1 STEP rise, 2 STEP fall, 3 either
//   07 STREAM W: bit0 enable, [12:8] window log2 (default 17: 1.3 ms)
//   08 LOAD_HI W groups (wave high)   09 LOAD_LO W groups (wave low)   0A LOAD_PERIOD W cycles   0B LOAD_DUTY W cycles
//   0C LOAD_NPER W periods per burst (0 = until stopped)   0D SWEEP_MODE W (0 none, 1 level, 2 period, 3 duty)
//   0E SWEEP_STEP W   0F SWEEP_COUNT W (steps after the first burst)
//   10 PS_POS R signed fine-phase steps   11 XADC R {temp16, vccint16}   12 RO_COUNT R
//   13 RO_CFG W: bit0 enable (default 1), [12:8] window log2 (default 16)
//   14 CAP_START R   15 CAP_LEN R   16 SAFE_GROUPS R   17 GROUPS R   18 BURSTS_DONE R
//   19 LOAD_CUR R {duty/period/hi of the running burst: hi in [7:0]}   1A PERIOD_CUR R   1B DUTY_CUR R
//   1C XADC_UPDATES R   1D STREAM_LOST R (windows dropped because the previous frame was still being sent)
// ============================================================================
module vs_ctrl #(
  parameter CLKS_PER_BIT = 109,
  parameter AW           = 12,
  parameter G            = 16,
  parameter SAFE_GROUPS  = 16,
  parameter TAPS         = 128
)(
  input  wire          clk,
  input  wire          rst_n,
  input  wire          rxd,
  output wire          txd,
  // status in
  input  wire          locked, armed, done, load_run, sweeping, xadc_valid, allow, ps_busy, sat_seen,
  input  wire signed [15:0] ps_pos,
  input  wire [15:0]   xadc_vccint, xadc_temp, xadc_updates,
  input  wire [31:0]   ro_count,
  input  wire [AW-1:0] cap_start,
  input  wire [AW:0]   cap_len,
  input  wire [7:0]    hi_cur,
  input  wire [31:0]   period_cur, duty_cur, bursts_done,
  // buffer
  output wire [AW-1:0] rd_addr,
  input  wire [31:0]   rd_data,
  // stream
  input  wire          snap,
  input  wire [399:0]  snap_vec,
  // controls out
  output reg           p_arm, p_soft, p_lstart, p_lstop, p_psinc, p_psdec, p_clear,
  output reg  [4:0]    cap_dec,
  output reg  [15:0]   pre, post,
  output reg  [1:0]    trig_src,
  output reg           stream_en,
  output reg  [4:0]    stream_win,
  output reg  [7:0]    load_hi, load_lo,
  output reg  [31:0]   load_period, load_duty, load_nper,
  output reg  [1:0]    sweep_mode,
  output reg  [31:0]   sweep_step, sweep_count,
  output reg           ro_en,
  output reg  [4:0]    ro_win
);
  // ---- UART ----
  wire       rx_v; wire [7:0] rx_d;
  reg        u_valid; reg [7:0] u_data; wire u_ready;
  vs_uart_rx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_rx (.clk(clk), .rst_n(rst_n), .rxd(rxd), .valid(rx_v), .data(rx_d));
  vs_uart_tx #(.CLKS_PER_BIT(CLKS_PER_BIT)) u_tx (.clk(clk), .rst_n(rst_n), .valid(u_valid), .data(u_data), .ready(u_ready), .txd(txd));

  function [15:0] crc_byte(input [15:0] c, input [7:0] b);
    integer k; reg [15:0] r;
    begin
      r = c ^ {b, 8'h00};
      for (k = 0; k < 8; k = k + 1) r = r[15] ? ((r << 1) ^ 16'h1021) : (r << 1);
      crc_byte = r;
    end
  endfunction

  // ---- sticky status and the register being answered ----
  reg sat_sticky, st_lost_sticky;
  reg [31:0] st_lost;
  reg [7:0]  r_addr;

  // ---- register read ----
  reg [31:0] rd_reg;
  always @(*) begin
    case (r_addr)
      8'h00: rd_reg = 32'h56530100;
      8'h01: rd_reg = {22'd0, st_lost_sticky, ps_busy, sat_sticky, allow, xadc_valid, sweeping, load_run, done, armed, locked};
      8'h03: rd_reg = {27'd0, cap_dec};
      8'h04: rd_reg = {16'd0, pre};
      8'h05: rd_reg = {16'd0, post};
      8'h06: rd_reg = {30'd0, trig_src};
      8'h07: rd_reg = {19'd0, stream_win, 7'd0, stream_en};
      8'h08: rd_reg = {24'd0, load_hi};
      8'h09: rd_reg = {24'd0, load_lo};
      8'h0A: rd_reg = load_period;
      8'h0B: rd_reg = load_duty;
      8'h0C: rd_reg = load_nper;
      8'h0D: rd_reg = {30'd0, sweep_mode};
      8'h0E: rd_reg = sweep_step;
      8'h0F: rd_reg = sweep_count;
      8'h10: rd_reg = {{16{ps_pos[15]}}, ps_pos};
      8'h11: rd_reg = {xadc_temp, xadc_vccint};
      8'h12: rd_reg = ro_count;
      8'h13: rd_reg = {19'd0, ro_win, 7'd0, ro_en};
      8'h14: rd_reg = {{(32-AW){1'b0}}, cap_start};
      8'h15: rd_reg = {{(31-AW){1'b0}}, cap_len};
      8'h16: rd_reg = SAFE_GROUPS;
      8'h17: rd_reg = G;
      8'h18: rd_reg = bursts_done;
      8'h19: rd_reg = {24'd0, hi_cur};
      8'h1A: rd_reg = period_cur;
      8'h1B: rd_reg = duty_cur;
      8'h1C: rd_reg = {16'd0, xadc_updates};
      8'h1D: rd_reg = st_lost;
      default: rd_reg = 32'd0;
    endcase
  end

  // ---- RX frame parser ----
  localparam R_SYNC = 3'd0, R_TYPE = 3'd1, R_L0 = 3'd2, R_L1 = 3'd3, R_PAY = 3'd4, R_C0 = 3'd5, R_C1 = 3'd6;
  reg [2:0]  rs;
  reg [7:0]  r_type;
  reg [15:0] r_len, r_idx, r_crc, r_rxcrc;
  reg [7:0]  r_pay [0:7];
  reg [23:0] r_to;
  reg        cmd_go;

  // ---- TX engine ----
  localparam T_IDLE = 3'd0, T_SYNC = 3'd1, T_TYPE = 3'd2, T_L0 = 3'd3, T_L1 = 3'd4, T_PAY = 3'd5, T_C0 = 3'd6, T_C1 = 3'd7;
  reg [2:0]  ts;
  reg [2:0]  t_kind;          // 0 reg reply, 1 hello, 2 buffer, 3 stream, 4 nak
  reg [7:0]  t_type;
  reg [15:0] t_len, t_idx, t_crc;
  reg [7:0]  t_addr; reg [31:0] t_data; reg [7:0] t_nak;
  reg [15:0] b_start, b_cnt;
  reg [399:0] st_buf;
  reg        st_pend;

  assign rd_addr = cap_start + b_start[AW-1:0] + (t_idx[15:2] - 1'b1);

  reg [7:0] pbyte;
  always @(*) begin
    case (t_kind)
      3'd0: case (t_idx[2:0]) 3'd0: pbyte = t_addr; 3'd1: pbyte = t_data[7:0]; 3'd2: pbyte = t_data[15:8];
                              3'd3: pbyte = t_data[23:16]; default: pbyte = t_data[31:24]; endcase
      3'd1: case (t_idx[2:0]) 3'd0: pbyte = 8'h00; 3'd1: pbyte = 8'h01; 3'd2: pbyte = 8'h53; 3'd3: pbyte = 8'h56;
                              3'd4: pbyte = TAPS[7:0]; 3'd5: pbyte = TAPS[15:8]; 3'd6: pbyte = G; default: pbyte = SAFE_GROUPS; endcase
      3'd2: if (t_idx < 16'd4) case (t_idx[1:0]) 2'd0: pbyte = b_start[7:0]; 2'd1: pbyte = b_start[15:8];
                                                 2'd2: pbyte = b_cnt[7:0]; default: pbyte = b_cnt[15:8]; endcase
            else case (t_idx[1:0]) 2'd0: pbyte = rd_data[7:0]; 2'd1: pbyte = rd_data[15:8];
                                   2'd2: pbyte = rd_data[23:16]; default: pbyte = rd_data[31:24]; endcase
      3'd3: pbyte = st_buf[8*t_idx[5:0] +: 8];
      default: pbyte = t_nak;
    endcase
  end

  reg [7:0] cur_byte;
  always @(*) begin
    case (ts)
      T_SYNC: cur_byte = 8'hC3;
      T_TYPE: cur_byte = t_type;
      T_L0:   cur_byte = t_len[7:0];
      T_L1:   cur_byte = t_len[15:8];
      T_PAY:  cur_byte = pbyte;
      T_C0:   cur_byte = t_crc[7:0];
      default: cur_byte = t_crc[15:8];
    endcase
  end

  // request interface from the command executor
  reg        rq; reg [2:0] rq_kind; reg [7:0] rq_type; reg [15:0] rq_len;

  integer wi;
  always @(posedge clk) begin
    p_arm <= 1'b0; p_soft <= 1'b0; p_lstart <= 1'b0; p_lstop <= 1'b0; p_psinc <= 1'b0; p_psdec <= 1'b0; p_clear <= 1'b0;
    u_valid <= 1'b0; rq <= 1'b0;
    if (!rst_n) begin
      cap_dec <= 5'd0; pre <= 16'd64; post <= 16'd960; trig_src <= 2'd0; stream_en <= 1'b0; stream_win <= 5'd17;
      load_hi <= 8'd0; load_lo <= 8'd0; load_period <= 32'd1000; load_duty <= 32'd500; load_nper <= 32'd0;
      sweep_mode <= 2'd0; sweep_step <= 32'd1; sweep_count <= 32'd0; ro_en <= 1'b1; ro_win <= 5'd16;
      rs <= R_SYNC; ts <= T_IDLE; cmd_go <= 1'b0; st_pend <= 1'b0; st_lost <= 32'd0; sat_sticky <= 1'b0; st_lost_sticky <= 1'b0;
      r_to <= 24'd0; r_addr <= 8'd0; t_kind <= 3'd0; t_idx <= 16'd0; r_idx <= 16'd0; r_len <= 16'd0; r_type <= 8'd0;
      r_crc <= 16'hFFFF; r_rxcrc <= 16'd0; t_crc <= 16'hFFFF; t_len <= 16'd0; t_type <= 8'd0; t_addr <= 8'd0; t_data <= 32'd0;
      t_nak <= 8'd0; b_start <= 16'd0; b_cnt <= 16'd0; st_buf <= 400'd0;
      for (wi = 0; wi < 8; wi = wi + 1) r_pay[wi] <= 8'd0;
    end else begin
      if (sat_seen) sat_sticky <= 1'b1;
      if (p_clear) begin sat_sticky <= 1'b0; st_lost_sticky <= 1'b0; st_lost <= 32'd0; end

      // stream snapshot: keep for sending; if one is still pending, count it lost
      if (snap && stream_en) begin
        if (st_pend) begin st_lost <= st_lost + 32'd1; st_lost_sticky <= 1'b1; end
        else begin st_pend <= 1'b1; st_buf <= snap_vec; end
      end

      // ---- RX ----
      if (rs != R_SYNC) begin
        r_to <= r_to + 24'd1;
        if (r_to == 24'hFFFFFF) rs <= R_SYNC;
      end
      if (rx_v) begin
        r_to <= 24'd0;
        case (rs)
          R_SYNC: if (rx_d == 8'hC3) begin rs <= R_TYPE; r_crc <= 16'hFFFF; end
          R_TYPE: begin r_type <= rx_d; r_crc <= crc_byte(r_crc, rx_d); rs <= R_L0; end
          R_L0:   begin r_len[7:0] <= rx_d; r_crc <= crc_byte(r_crc, rx_d); rs <= R_L1; end
          R_L1:   begin r_len[15:8] <= rx_d; r_crc <= crc_byte(r_crc, rx_d); r_idx <= 16'd0;
                        rs <= (r_len[7:0] == 8'd0 && rx_d == 8'd0) ? R_C0 : R_PAY; end
          R_PAY:  begin
                    if (r_idx < 16'd8) r_pay[r_idx[2:0]] <= rx_d;
                    r_crc <= crc_byte(r_crc, rx_d); r_idx <= r_idx + 16'd1;
                    if (r_idx + 16'd1 == r_len) rs <= R_C0;
                  end
          R_C0:   begin r_rxcrc[7:0] <= rx_d; rs <= R_C1; end
          R_C1:   begin r_rxcrc[15:8] <= rx_d; rs <= R_SYNC; cmd_go <= 1'b1; end
          default: rs <= R_SYNC;
        endcase
      end

      // ---- command execution (one cycle after the last CRC byte; wire r_rxcrc is complete) ----
      if (cmd_go && ts == T_IDLE && !rq) begin
        cmd_go <= 1'b0;
        if (r_rxcrc != r_crc) begin rq <= 1'b1; rq_kind <= 3'd4; rq_type <= 8'hFF; rq_len <= 16'd1; t_nak <= 8'd1; end
        else case (r_type)
          8'h00: if (r_len == 16'd0) begin rq <= 1'b1; rq_kind <= 3'd1; rq_type <= 8'h80; rq_len <= 16'd8; end
                 else begin rq <= 1'b1; rq_kind <= 3'd4; rq_type <= 8'hFF; rq_len <= 16'd1; t_nak <= 8'd3; end
          8'h01: if (r_len == 16'd5) begin
                   r_addr <= r_pay[0];
                   case (r_pay[0])
                     8'h02: begin p_arm <= r_pay[1][0]; p_soft <= r_pay[1][1]; p_lstart <= r_pay[1][2]; p_lstop <= r_pay[1][3];
                                  p_psinc <= r_pay[1][4]; p_psdec <= r_pay[1][5]; p_clear <= r_pay[1][6]; end
                     8'h03: cap_dec <= r_pay[1][4:0];
                     8'h04: pre <= {r_pay[2], r_pay[1]};
                     8'h05: post <= {r_pay[2], r_pay[1]};
                     8'h06: trig_src <= r_pay[1][1:0];
                     8'h07: begin stream_en <= r_pay[1][0]; stream_win <= r_pay[2][4:0]; end
                     8'h08: load_hi <= r_pay[1];
                     8'h09: load_lo <= r_pay[1];
                     8'h0A: load_period <= {r_pay[4], r_pay[3], r_pay[2], r_pay[1]};
                     8'h0B: load_duty <= {r_pay[4], r_pay[3], r_pay[2], r_pay[1]};
                     8'h0C: load_nper <= {r_pay[4], r_pay[3], r_pay[2], r_pay[1]};
                     8'h0D: sweep_mode <= r_pay[1][1:0];
                     8'h0E: sweep_step <= {r_pay[4], r_pay[3], r_pay[2], r_pay[1]};
                     8'h0F: sweep_count <= {r_pay[4], r_pay[3], r_pay[2], r_pay[1]};
                     8'h13: begin ro_en <= r_pay[1][0]; ro_win <= r_pay[2][4:0]; end
                     default: ;
                   endcase
                   rq <= 1'b1; rq_kind <= 3'd5; rq_type <= 8'h81; rq_len <= 16'd5;   // 5: reply after the write lands
                 end else begin rq <= 1'b1; rq_kind <= 3'd4; rq_type <= 8'hFF; rq_len <= 16'd1; t_nak <= 8'd3; end
          8'h02: if (r_len == 16'd1) begin r_addr <= r_pay[0]; rq <= 1'b1; rq_kind <= 3'd5; rq_type <= 8'h81; rq_len <= 16'd5; end
                 else begin rq <= 1'b1; rq_kind <= 3'd4; rq_type <= 8'hFF; rq_len <= 16'd1; t_nak <= 8'd3; end
          8'h03: if (r_len == 16'd4) begin
                   b_start <= {r_pay[1], r_pay[0]};
                   b_cnt <= ({r_pay[3], r_pay[2]} > cap_len) ? {{(15-AW){1'b0}}, cap_len} : {r_pay[3], r_pay[2]};
                   rq <= 1'b1; rq_kind <= 3'd6; rq_type <= 8'h83;
                 end else begin rq <= 1'b1; rq_kind <= 3'd4; rq_type <= 8'hFF; rq_len <= 16'd1; t_nak <= 8'd3; end
          default: begin rq <= 1'b1; rq_kind <= 3'd4; rq_type <= 8'hFF; rq_len <= 16'd1; t_nak <= 8'd2; end
        endcase
      end

      // ---- TX ----
      case (ts)
        T_IDLE: begin
          if (rq) begin
            // kind 5 = register reply (value read after the write), 6 = buffer
            if (rq_kind == 3'd5) begin t_kind <= 3'd0; t_len <= 16'd5; t_addr <= r_addr; end
            else if (rq_kind == 3'd6) begin t_kind <= 3'd2; t_len <= 16'd4 + {b_cnt[13:0], 2'b00}; end
            else begin t_kind <= rq_kind; t_len <= rq_len; end
            t_type <= rq_type; ts <= T_SYNC; t_crc <= 16'hFFFF; t_idx <= 16'd0;
          end else if (st_pend && !cmd_go && rs == R_SYNC) begin
            t_kind <= 3'd3; t_type <= 8'h84; t_len <= 16'd50; ts <= T_SYNC; t_crc <= 16'hFFFF; t_idx <= 16'd0; st_pend <= 1'b0;
          end
        end
        default: begin
          // data for a register reply is read one cycle after t_addr is set
          if (ts == T_SYNC && t_kind == 3'd0) t_data <= rd_reg;
          if (!u_valid && u_ready) begin
            u_valid <= 1'b1; u_data <= cur_byte;
            case (ts)
              T_SYNC: ts <= T_TYPE;
              T_TYPE: begin t_crc <= crc_byte(t_crc, cur_byte); ts <= T_L0; end
              T_L0:   begin t_crc <= crc_byte(t_crc, cur_byte); ts <= T_L1; end
              T_L1:   begin t_crc <= crc_byte(t_crc, cur_byte); t_idx <= 16'd0; ts <= (t_len == 16'd0) ? T_C0 : T_PAY; end
              T_PAY:  begin t_crc <= crc_byte(t_crc, cur_byte); t_idx <= t_idx + 16'd1; if (t_idx + 16'd1 == t_len) ts <= T_C0; end
              T_C0:   ts <= T_C1;
              default: ts <= T_IDLE;
            endcase
          end
        end
      endcase
    end
  end
endmodule
