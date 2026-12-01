// ============================================================================
// test_harness.v — the in-FPGA test harness (doc/test_harness.md, REQ-TH-1..19)
//
//   The board-side counterpart of the simulation testbench: a hardware frame decoder on the UART RX pin that reads and
//   writes the registers below without the CPU, so it works with the CPU hung or held in reset.
//     * input override : per-bit mask and value for the 16 switches and the 5 buttons, one atomic write (SW_OVR, BTN_OVR);
//                        SW15 is the LOCAL/REMOTE selector: up = LOCAL (override off), down = REMOTE (override applies)
//     * control        : soft reset and hold of the SoC (the harness itself is only reset by the board reset)
//     * observation    : an atomic snapshot of the LEDs, the display value, the inputs, boot status and the 15 counters
//     * frames         : 0x3C | op | addr | data[4] | CRC-16/CCITT-FALSE (9 bytes, both directions), see test_harness.md
//   The decoder arms after the RX line has been idle for IDLE_CLKS; the sync byte 0x3C gives the bit time (measured, so
//   115200, 921600 and 1 Mbaud all work); from the byte after the sync byte to the end of the frame the CPU's RX is held
//   high (rx_mask). A frame with a bad CRC is dropped silently and counted. A reply goes out only after the shared TX
//   line has been idle for 2 character times (listen before talk), and is dropped after LBT_GIVEUP clocks.
//   The CPU reaches the same registers by MMIO (bridge slot 8, 0x2000_0800); a CPU write in a clock is applied before a
//   host write in the same clock (the host's write is applied one clock later).
//   The harness cannot read or write SRAM, ROM, the fuse block, the UART or GPIO registers, and cannot change boot_status.
//   Every asynchronous input (RX, TX line, switches) goes through two flip-flops.
// ============================================================================
// REQ-TH-14: no DSP. The one constant multiply (the bit-time /9) is built in fabric; an attribute on the
// wire alone was ignored by Vivado 2025.2 (measured: the DSP stayed), so it is set on the module.
(* use_dsp = "no" *)
module test_harness #(
  parameter [31:0] ID_VALUE   = 32'h5448_0001,   // "TH", version 1
  parameter        IDLE_CLKS  = 100000,          // the idle gap that arms the decoder: 2 ms at 50 MHz
  parameter        LBT_GIVEUP = 2500000          // a reply that cannot start within 50 ms (at 50 MHz) is dropped
)(
  input  wire        clk,
  input  wire        rst_n,            // the board reset (CPU_RESETN, MMCM not locked): not the SoC reset
  input  wire        soc_rst_n,        // the SoC's reset as it reaches the SoC (status only)
  // UART
  input  wire        rx_pin,           // the raw RX pin
  input  wire        tx_line,          // the shared TX line without the harness' own driver (soc_tx & stream_tx)
  output wire        rx_mask,          // 1: hold the CPU's RX high
  output wire        h_tx,
  // physical inputs and the override
  input  wire [15:0] sw_phys,
  input  wire [4:0]  btn_phys,         // already debounced
  output wire [20:0] gpio_in_eff,      // {buttons, switches} as the core sees them
  output wire        remote,           // 1: SW15 down, the override applies (LD15)
  // SoC control
  output wire        soc_hold,         // 1: hold the SoC in reset (soft reset running or HOLD)
  // observation
  input  wire [31:0] gpio_out,
  input  wire [1:0]  boot_status,
  input  wire [479:0] perf_cnt,
  // CPU bus (bridge slot 8): byte address, combinational read
  input  wire [7:0]  c_addr,
  input  wire        c_rd, c_wr,
  input  wire [31:0] c_wdata,
  output wire [31:0] c_rdata
);

  // ── Synchronisers ─────────────────────────────────────────────────────
  reg rx_m, rx_s, rx_d, tl_m, tl_s;
  reg [15:0] sw_m, sw_s;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin rx_m <= 1'b1; rx_s <= 1'b1; rx_d <= 1'b1; tl_m <= 1'b1; tl_s <= 1'b1; end
    else begin rx_m <= rx_pin; rx_s <= rx_m; rx_d <= rx_s; tl_m <= tx_line; tl_s <= tl_m; end
  end
  always @(posedge clk) begin sw_m <= sw_phys; sw_s <= sw_m; end
  initial begin sw_m = 16'd0; sw_s = 16'd0; end
  wire fall = rx_d & ~rx_s;
  wire rise = ~rx_d & rx_s;

  // ── Registers ─────────────────────────────────────────────────────────
  reg        uart_en, hold_r;
  reg [4:0]  soft_cnt;
  reg [31:0] mode_r;
  reg [15:0] sw_mask, sw_val;
  reg [4:0]  btn_mask, btn_val;
  reg [31:0] mbox [0:3];
  reg        drop_flag;
  reg [15:0] snap_seq;
  reg [31:0] snap_gout, snap_gin, snap_cyc, snap_stat;
  reg [479:0] snap_perf;
  reg [15:0] err_bad, err_abort;
  reg [31:0] frames_ok, trig_cnt, cyc;
  reg [15:0] ruler;
  reg [20:0] eff_q;

  assign soc_hold = hold_r | (soft_cnt != 5'd0);
  wire is_local = sw_s[15];
  assign remote = ~is_local;
  wire [15:0] sw_ov  = (sw_s & ~sw_mask) | (sw_val & sw_mask);
  wire [4:0]  btn_ov = (btn_phys & ~btn_mask) | (btn_val & btn_mask);
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) eff_q <= 21'd0;
    else eff_q <= is_local ? {btn_phys, sw_s} : {btn_ov, sw_s[15], sw_ov[14:0]};   // SW15 itself is never overridden
  end
  assign gpio_in_eff = eff_q;

  wire [31:0] status_w = {26'd0, is_local, drop_flag, boot_status, 1'b0, ~soc_rst_n};

  // register kinds by word address: 0 bad address, 1 read-write, 2 read-only
  function [1:0] kind;
    input [5:0] w;
    begin
      case (w)
        6'h01, 6'h03, 6'h04, 6'h05, 6'h07, 6'h10, 6'h11, 6'h12, 6'h13: kind = 2'd1;
        6'h00, 6'h02, 6'h06, 6'h08, 6'h09, 6'h0A, 6'h0B, 6'h0C, 6'h0D, 6'h0E, 6'h0F: kind = 2'd2;
        default: kind = (w >= 6'h20 && w <= 6'h2E) ? 2'd2 : 2'd0;
      endcase
    end
  endfunction

  function [31:0] rdreg;
    input [5:0] w;
    begin
      case (w)
        6'h00: rdreg = ID_VALUE;
        6'h01: rdreg = {29'd0, hold_r, 1'b0, uart_en};
        6'h02: rdreg = status_w;
        6'h03: rdreg = mode_r;
        6'h04: rdreg = {sw_val, sw_mask};
        6'h05: rdreg = {11'd0, btn_val, 11'd0, btn_mask};
        6'h06: rdreg = {11'd0, eff_q};
        6'h07: rdreg = {16'd0, snap_seq};
        6'h08: rdreg = snap_gout;
        6'h09: rdreg = snap_gin;
        6'h0A: rdreg = snap_cyc;
        6'h0B: rdreg = snap_stat;
        6'h0C: rdreg = {err_abort, err_bad};
        6'h0D: rdreg = frames_ok;
        6'h0E: rdreg = trig_cnt;
        6'h0F: rdreg = {16'd0, ruler};
        6'h10: rdreg = mbox[0];
        6'h11: rdreg = mbox[1];
        6'h12: rdreg = mbox[2];
        6'h13: rdreg = mbox[3];
        default: rdreg = (w >= 6'h20 && w <= 6'h2E) ? snap_perf[(w - 6'h20) * 32 +: 32] : 32'd0;
      endcase
    end
  endfunction

  assign c_rdata = rdreg(c_addr[7:2]);

  function [15:0] crc_step;      // CRC-16/CCITT-FALSE, one byte
    input [15:0] c;
    input [7:0]  d;
    integer k;
    reg [15:0] x;
    begin
      x = c ^ {d, 8'h00};
      for (k = 0; k < 8; k = k + 1) x = x[15] ? ((x << 1) ^ 16'h1021) : (x << 1);
      crc_step = x;
    end
  endfunction

  // ── Frame decoder ─────────────────────────────────────────────────────
  localparam [3:0] H_HUNT = 4'd0, H_L1 = 4'd1, H_H1 = 4'd2, H_L2 = 4'd3, H_CALC = 4'd4, H_WAIT = 4'd5, H_START = 4'd6,
                   H_DATA = 4'd7, H_STOP = 4'd8, H_CHK = 4'd9, H_EXEC = 4'd10;
  localparam [2:0] T_IDLE = 3'd0, T_CRC = 3'd1, T_LBT = 3'd2, T_SEND = 3'd3;
  reg [3:0]  st;
  reg [23:0] idle_cnt;
  reg [17:0] tcnt;
  reg [17:0] t1, t9;
  reg [15:0] bitp;                    // the bit period in clocks, from the sync byte
  reg [19:0] gcnt;
  reg [15:0] rcnt;
  reg [3:0]  bitn;
  reg [2:0]  nbyte;
  reg [7:0]  sh;
  reg [15:0] crc, rcrc;
  reg [7:0]  op;
  reg [5:0]  fa;
  reg [7:0]  fa_raw;
  reg [31:0] fd;
  reg        masked;
  assign rx_mask = masked;

  wire idle_full = (idle_cnt == IDLE_CLKS);
  wire [31:0] calc_b = (({14'd0, t9} * 32'd7282) + 32'd32768) >> 16;      // t9 / 9, rounded
  wire [19:0] gap_lim = {bitp, 4'd0} + {bitp, 2'd0};                       // 2 byte times = 20 bit times
  wire [18:0] t1x3 = {1'b0, t1} + {t1, 1'b0};
  wire [18:0] t9x  = {1'b0, t9};
  wire [18:0] tdiff = (t9x > t1x3) ? (t9x - t1x3) : (t1x3 - t9x);
  wire sync_ok = (t9 >= 18'd72) && (calc_b[31:13] == 19'd0) && (tdiff <= {3'd0, t9[17:3]});

  reg [2:0]  tst;
  reg        rep_req;
  wire       rep_busy = (tst != T_IDLE) || rep_req;
  // host request execution: the host's write waits one clock when the CPU writes in the same clock
  wire host_exec = (st == H_EXEC) && !c_wr && !rep_busy;
  wire h_wr_ok   = host_exec && (op == 8'h02) && (kind(fa) == 2'd1);
  wire        wen   = c_wr | h_wr_ok;
  wire [5:0]  waddr = c_wr ? c_addr[7:2] : fa;
  wire [31:0] wdat  = c_wr ? c_wdata : fd;
  wire        h_rd_stat = host_exec && (op == 8'h01) && (fa == 6'h02);
  wire        c_rd_stat = c_rd && (c_addr[7:2] == 6'h02);

  // reply transmitter
  reg [7:0]  r_op, r_addr;
  reg [31:0] r_dat;
  reg [15:0] r_crc;
  reg [2:0]  crc_i;
  reg [19:0] lcnt;
  reg [21:0] gu_cnt;
  reg [3:0]  txbyte;
  reg [9:0]  tx_sh;
  reg [3:0]  txbit;
  reg [15:0] txc;
  reg        h_tx_r;
  assign h_tx = h_tx_r;
  wire [19:0] lbt_lim = {bitp, 4'd0} + {bitp, 2'd0};

  integer mi;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      uart_en <= 1'b1; hold_r <= 1'b0; soft_cnt <= 5'd0; mode_r <= 32'd0;
      sw_mask <= 16'd0; sw_val <= 16'd0; btn_mask <= 5'd0; btn_val <= 5'd0;
      for (mi = 0; mi < 4; mi = mi + 1) mbox[mi] <= 32'd0;
      drop_flag <= 1'b0; snap_seq <= 16'd0; snap_gout <= 32'd0; snap_gin <= 32'd0; snap_cyc <= 32'd0; snap_stat <= 32'd0;
      snap_perf <= 480'd0;
      err_bad <= 16'd0; err_abort <= 16'd0; frames_ok <= 32'd0; trig_cnt <= 32'd0; cyc <= 32'd0; ruler <= 16'd0;
      st <= H_HUNT; idle_cnt <= 24'd0; tcnt <= 18'd0; t1 <= 18'd0; t9 <= 18'd0; bitp <= 16'd0; gcnt <= 20'd0; rcnt <= 16'd0;
      bitn <= 4'd0; nbyte <= 3'd0; sh <= 8'd0; crc <= 16'd0; rcrc <= 16'd0; op <= 8'd0; fa <= 6'd0; fa_raw <= 8'd0; fd <= 32'd0;
      masked <= 1'b0;
      tst <= T_IDLE; rep_req <= 1'b0; r_op <= 8'd0; r_addr <= 8'd0; r_dat <= 32'd0; r_crc <= 16'd0; crc_i <= 3'd0;
      lcnt <= 20'd0; gu_cnt <= 22'd0; txbyte <= 4'd0; tx_sh <= 10'h3FF; txbit <= 4'd0; txc <= 16'd0; h_tx_r <= 1'b1;
    end else begin
      cyc <= cyc + 32'd1;
      // ---- the soft reset counter ----
      if (soft_cnt != 5'd0) soft_cnt <= soft_cnt - 5'd1;
      // ---- register writes (CPU first, host when the CPU is not writing) ----
      if (wen) begin
        case (waddr)
          6'h01: begin
            uart_en <= wdat[0]; hold_r <= wdat[2];
            if (wdat[1]) begin
              soft_cnt <= 5'd16;
              for (mi = 0; mi < 4; mi = mi + 1) mbox[mi] <= 32'd0;       // a stale result must not look new
            end
          end
          6'h03: mode_r <= wdat;
          6'h04: begin sw_mask <= wdat[15:0]; sw_val <= wdat[31:16]; end
          6'h05: begin btn_mask <= wdat[4:0]; btn_val <= wdat[20:16]; end
          6'h07: if (wdat[0]) begin
            snap_gout <= gpio_out;
            snap_gin  <= {11'd0, eff_q};
            snap_cyc  <= cyc;
            snap_stat <= status_w;
            snap_perf <= perf_cnt;
            snap_seq  <= snap_seq + 16'd1;
          end
          6'h10: mbox[0] <= wdat;
          6'h11: mbox[1] <= wdat;
          6'h12: mbox[2] <= wdat;
          6'h13: mbox[3] <= wdat;
          default: ;
        endcase
      end
      if (h_rd_stat || c_rd_stat) drop_flag <= 1'b0;

      // ---- idle counter: arms the decoder ----
      if (rx_s) begin if (!idle_full) idle_cnt <= idle_cnt + 24'd1; end
      else idle_cnt <= 24'd0;

      // ---- frame decoder ----
      case (st)
        H_HUNT: begin
          masked <= 1'b0;
          if (uart_en && fall && idle_full) begin tcnt <= 18'd1; st <= H_L1; end
        end
        H_L1: begin                                  // the sync byte's first low pulse: start bit and two zero bits, 3 bit times
          tcnt <= tcnt + 18'd1;
          if (rise) begin t1 <= tcnt; st <= H_H1; end
          else if (tcnt[17]) st <= H_HUNT;
        end
        H_H1: begin
          tcnt <= tcnt + 18'd1;
          if (fall) st <= H_L2;
          else if (tcnt[17]) st <= H_HUNT;
        end
        H_L2: begin
          tcnt <= tcnt + 18'd1;
          if (rise) begin t9 <= tcnt; st <= H_CALC; end
          else if (tcnt[17]) st <= H_HUNT;
        end
        H_CALC: begin
          if (sync_ok) begin
            bitp <= calc_b[15:0]; ruler <= calc_b[15:0]; trig_cnt <= trig_cnt + 32'd1;
            masked <= 1'b1; gcnt <= 20'd0; nbyte <= 3'd0; crc <= 16'hFFFF; st <= H_WAIT;
          end else st <= H_HUNT;
        end
        H_WAIT: begin
          gcnt <= gcnt + 20'd1;
          if (fall) begin rcnt <= 16'd0; st <= H_START; end
          else if (gcnt > gap_lim) begin err_abort <= err_abort + 16'd1; masked <= 1'b0; st <= H_HUNT; end
        end
        H_START: begin
          rcnt <= rcnt + 16'd1;
          if (rcnt == {1'b0, bitp[15:1]}) begin
            if (rx_s) begin err_abort <= err_abort + 16'd1; masked <= 1'b0; st <= H_HUNT; end
            else begin rcnt <= 16'd0; bitn <= 4'd0; st <= H_DATA; end
          end
        end
        H_DATA: begin
          rcnt <= rcnt + 16'd1;
          if (rcnt == bitp - 16'd1) begin
            rcnt <= 16'd0; sh <= {rx_s, sh[7:1]}; bitn <= bitn + 4'd1;
            if (bitn == 4'd7) st <= H_STOP;
          end
        end
        H_STOP: begin
          rcnt <= rcnt + 16'd1;
          if (rcnt == bitp - 16'd1) begin
            if (!rx_s) begin err_abort <= err_abort + 16'd1; masked <= 1'b0; st <= H_HUNT; end
            else begin
              case (nbyte)
                3'd0: op <= sh;
                3'd1: begin fa <= sh[5:0]; fa_raw <= sh; end
                3'd2: fd[7:0] <= sh;
                3'd3: fd[15:8] <= sh;
                3'd4: fd[23:16] <= sh;
                3'd5: fd[31:24] <= sh;
                3'd6: rcrc[7:0] <= sh;
                default: rcrc[15:8] <= sh;
              endcase
              if (nbyte < 3'd6) crc <= crc_step(crc, sh);
              if (nbyte == 3'd7) st <= H_CHK;
              else begin nbyte <= nbyte + 3'd1; gcnt <= 20'd0; st <= H_WAIT; end
            end
          end
        end
        H_CHK: begin
          if (crc == rcrc) st <= H_EXEC;                     // a valid frame: executed, and answered
          else begin err_bad <= err_bad + 16'd1; masked <= 1'b0; st <= H_HUNT; end    // bad CRC: silent
        end
        H_EXEC: begin
          if (host_exec) begin
            frames_ok <= frames_ok + 32'd1;
            masked <= 1'b0;
            rep_req <= 1'b1;
            r_addr <= {is_local, 1'b0, fa_raw[5:0]};
            if (fa_raw[7:6] != 2'b00) begin r_op <= 8'hFF; r_dat <= 32'd2; end         // bad address
            else if (op == 8'h01) begin
              if (kind(fa) == 2'd0) begin r_op <= 8'hFF; r_dat <= 32'd2; end
              else begin r_op <= 8'h81; r_dat <= rdreg(fa); end
            end else if (op == 8'h02) begin
              if (kind(fa) == 2'd0) begin r_op <= 8'hFF; r_dat <= 32'd2; end
              else if (kind(fa) == 2'd2) begin r_op <= 8'hFF; r_dat <= 32'd3; end
              else begin r_op <= 8'h82; r_dat <= fd; end
            end else begin r_op <= 8'hFF; r_dat <= 32'd1; end                             // unknown op
            st <= H_HUNT;
          end
        end
        default: st <= H_HUNT;
      endcase

      // ---- reply transmitter ----
      case (tst)
        T_IDLE: begin
          h_tx_r <= 1'b1;
          if (rep_req) begin rep_req <= 1'b0; r_crc <= 16'hFFFF; crc_i <= 3'd0; tst <= T_CRC; end
        end
        T_CRC: begin                                             // CRC over op, addr, data (6 bytes), one per clock
          case (crc_i)
            3'd0: r_crc <= crc_step(r_crc, r_op);
            3'd1: r_crc <= crc_step(r_crc, r_addr);
            3'd2: r_crc <= crc_step(r_crc, r_dat[7:0]);
            3'd3: r_crc <= crc_step(r_crc, r_dat[15:8]);
            3'd4: r_crc <= crc_step(r_crc, r_dat[23:16]);
            default: r_crc <= crc_step(r_crc, r_dat[31:24]);
          endcase
          crc_i <= crc_i + 3'd1;
          if (crc_i == 3'd5) begin lcnt <= 20'd0; gu_cnt <= 22'd0; tst <= T_LBT; end
        end
        T_LBT: begin                                             // listen before talk: 2 character times of idle line
          gu_cnt <= gu_cnt + 22'd1;
          if (!tl_s) lcnt <= 20'd0; else lcnt <= lcnt + 20'd1;
          if (tl_s && lcnt >= lbt_lim) begin
            txbyte <= 4'd0; txbit <= 4'd0; txc <= 16'd0; tx_sh <= {1'b1, 8'h3C, 1'b0}; h_tx_r <= 1'b0; tst <= T_SEND;
          end else if (gu_cnt >= LBT_GIVEUP) begin drop_flag <= 1'b1; tst <= T_IDLE; end
        end
        T_SEND: begin
          if (txc == bitp - 16'd1) begin
            txc <= 16'd0;
            if (txbit == 4'd9) begin
              if (txbyte == 4'd8) begin h_tx_r <= 1'b1; tst <= T_IDLE; end
              else begin
                txbyte <= txbyte + 4'd1; txbit <= 4'd0; tx_sh <= {1'b1, txb_next(txbyte + 4'd1), 1'b0}; h_tx_r <= 1'b0;
              end
            end else begin
              txbit <= txbit + 4'd1; tx_sh <= {1'b1, tx_sh[9:1]}; h_tx_r <= tx_sh[1];
            end
          end else txc <= txc + 16'd1;
        end
        default: tst <= T_IDLE;
      endcase
    end
  end

  function [7:0] txb_next;
    input [3:0] i;
    begin
      case (i)
        4'd1: txb_next = r_op;
        4'd2: txb_next = r_addr;
        4'd3: txb_next = r_dat[7:0];
        4'd4: txb_next = r_dat[15:8];
        4'd5: txb_next = r_dat[23:16];
        4'd6: txb_next = r_dat[31:24];
        4'd7: txb_next = r_crc[7:0];
        default: txb_next = r_crc[15:8];
      endcase
    end
  endfunction

endmodule
