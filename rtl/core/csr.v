// ============================================================================
// csr.v — Control and Status Register Unit for BRV32P
// ============================================================================

module csr (
  input  wire        clk,
  input  wire        rst_n,

  // CSR access
  input  wire        csr_en,
  input  wire [11:0] csr_addr,
  input  wire [2:0]  csr_op,
  input  wire [31:0] csr_wdata,
  output reg  [31:0] csr_rdata,

  // Trap interface
  input  wire        trap_enter,
  input  wire [31:0] trap_cause,
  input  wire [31:0] trap_val,
  input  wire [31:0] trap_pc,
  output wire [31:0] mtvec_out,
  output wire [31:0] mepc_out,

  // MRET
  input  wire        mret,

  // Interrupts
  input  wire        ext_irq,
  input  wire        timer_irq,
  input  wire        instr_retired,
  output reg  [479:0] perf_cnt,    // minstret and mhpmcounter3..16, low 32 bits each, for the dashboard
  input  wire [31:0] seed_val,     // Zkr: the entropy source's seed value (zkr_entropy.v)
  output wire        seed_rd,      // a seed read completes: the source drops the ES16 value it gave
  input  wire [16:1] hpm_ev,       // performance events, one pulse per cycle (perf_events.v)
  output wire        irq_pending,
  output wire [4:0]  irq_code       // cause of the pending interrupt: 11 (external) or 7 (timer)
);

  `include "brv32p_defs.vh"

  localparam [31:0] MSTATUS_MPP_M = 32'h0000_1800;
  // misa: MXL = 1 (32-bit), extensions I, M, C, A and B (Zba, Zbb, Zbs; bit 1). Read-only: a write is ignored (WARL, the fields are fixed)
  localparam [31:0] MISA_VAL = 32'h4000_1107;
  reg [31:0] mstatus, mie, mtvec, mscratch, mepc, mcause, mtval;
  reg [31:0] mip;

  // Zihpm: mhpmcounter3..16 (64 bits each), mhpmevent3..16 (an event number; 0 counts nothing),
  // mcountinhibit (bit 0 cycle, bit 2 instret, bit N counter N). Counter N counts event N-2 after reset.
  reg [4:0]  hpme [3:16];
  reg [31:0] mcountinhibit;
  integer hi;

  // The 64-bit counters, numbered as mcountinhibit numbers them: 0 mcycle, 2 minstret, 3..16 mhpmcounter3..16
  // (1, time, is not implemented). Each is two 32-bit halves with two registered bits: an event (one that
  // mcountinhibit lets through, and that no write to the low half replaces) is registered at the end of its
  // cycle as "pending" and added to the low half in the next, and the carry it makes (the low half was all ones)
  // is registered with it and added to the high half in that next cycle. The performance events, and the redirect
  // that makes some of them, so reach two flip-flops per counter and no 64-bit increment or clock enable
  // (doc/fmax_study.md, step 1a). A read is still exact: it takes the value the next cycle would store (the low
  // half plus the pending event, the high half plus the registered carry), so software sees every event up to
  // the previous cycle, as with a counter that counts at once, and a write behaves as it did then: it replaces
  // the cycle's increment of the half it writes, and the carry of that increment still goes to the high half
  // unless the high half is the one written (doc/performance_counters.md).
  reg  [31:0] cnt_lo [0:16];
  reg  [31:0] cnt_hi [0:16];
  reg  [16:0] cnt_pend;        // an event of the last cycle is not yet in the low half
  reg  [16:0] cy_ev;           // last cycle's event, whether or not the low half was written
  reg  [16:0] cy_ok;           // last cycle the low half was all ones and the high half was not written
  wire [16:0] cnt_cy = cy_ev & cy_ok;   // its carry is not yet in the high half (formed after the flip-flops,
                                        // so the late event reaches a flip-flop through no carry logic)
  wire [31:0] lo_now [0:16];   // the counter's low half with the pending event added (what a read returns)
  wire [31:0] hi_now [0:16];   // the high half with the registered carry added
  wire [16:0] lo_ones;         // lo_now is all ones: an event in this cycle carries into the high half
  genvar gi;
  generate
    for (gi = 0; gi <= 16; gi = gi + 1) begin : g_cnt
      if (gi == 1) begin : g_none
        assign lo_now[gi]  = 32'b0;
        assign hi_now[gi]  = 32'b0;
        assign lo_ones[gi] = 1'b0;
      end else begin : g_impl
        assign lo_now[gi]  = cnt_lo[gi] + {31'b0, cnt_pend[gi]};
        assign hi_now[gi]  = cnt_hi[gi] + {31'b0, cnt_cy[gi]};
        // cnt_lo + pend is all ones: cnt_lo is 0xFFFFFFFF with nothing pending, or 0xFFFFFFFE with an event pending
        assign lo_ones[gi] = (&cnt_lo[gi][31:1]) & (cnt_lo[gi][0] ^ cnt_pend[gi]);
      end
    end
  endgenerate

  // The counters' architectural values under their old names (for the testbenches' hierarchical references)
  wire [63:0] mcycle   = {hi_now[0], lo_now[0]};
  wire [63:0] minstret = {hi_now[2], lo_now[2]};
  wire [63:0] hpmc [3:16];
  generate
    for (gi = 3; gi <= 16; gi = gi + 1) begin : g_hpmc
      assign hpmc[gi] = {hi_now[gi], lo_now[gi]};
    end
  endgenerate


  // A write happens only for CSRRW/CSRRWI and for CSRRS/CSRRC(I) with a non-zero operand; the decoder gives the
  // read-only forms op[1:0] = 2'b00, so a plain read (csrr) writes nothing back
  wire csr_wr = csr_en && csr_op[1:0] != 2'b00;

  assign mtvec_out = mtvec;
  assign seed_rd   = csr_en && csr_addr == CSR_SEED;   // writes to seed are ignored (default case below)

  // Interrupt pending
  always @(*) begin
    mip = 32'b0;
    mip[11] = ext_irq;
    mip[7]  = timer_irq;
  end
  assign irq_pending = mstatus[3] & |(mip & mie);
  // Priority, as the privileged spec orders them: external before timer
  assign irq_code    = (mip[11] & mie[11]) ? 5'd11 : 5'd7;

  // Counter values for the dashboard (hardware reads them; software cannot stop that)
  always @(*) begin
    perf_cnt[31:0] = lo_now[2];
    for (hi = 3; hi <= 16; hi = hi + 1) perf_cnt[(hi-2)*32 +: 32] = lo_now[hi];
  end

  // CSR Read
  always @(*) begin
    csr_rdata = 32'b0;
    case (csr_addr)
      CSR_MSTATUS:  csr_rdata = mstatus | MSTATUS_MPP_M;   // MPP is hardwired to M: the only mode this hart has
      CSR_MISA:     csr_rdata = MISA_VAL;
      CSR_MIE:      csr_rdata = mie;
      CSR_MTVEC:    csr_rdata = mtvec;
      CSR_MSCRATCH: csr_rdata = mscratch;
      CSR_MEPC:     csr_rdata = mepc;
      CSR_MCAUSE:   csr_rdata = mcause;
      CSR_MTVAL:    csr_rdata = mtval;
      CSR_MIP:      csr_rdata = mip;
      CSR_MCYCLE,   CSR_CYCLE:    csr_rdata = lo_now[0];
      CSR_MINSTRET, CSR_INSTRET:  csr_rdata = lo_now[2];
      CSR_MCYCLEH,  CSR_CYCLEH:   csr_rdata = hi_now[0];
      CSR_MINSTRETH, CSR_INSTRETH: csr_rdata = hi_now[2];
      CSR_MHARTID, CSR_MVENDORID, CSR_MARCHID, CSR_MIMPID, CSR_MCONFIGPTR, CSR_MSTATUSH:
                    csr_rdata = 32'd0;   // read-only zeros (mstatush: a write is ignored); the decoder traps other addresses
      CSR_SEED:     csr_rdata = seed_val;   // Zkr; the decoder traps a read without a write (CSRRS/CSRRC with rs1 = x0)
      CSR_MCOUNTINHIBIT: csr_rdata = mcountinhibit;
      default: begin
        csr_rdata = 32'b0;
        if (csr_addr[4:0] >= 5'd3 && csr_addr[4:0] <= 5'd16) begin
          case (csr_addr[11:5])
            7'h58, 7'h60: csr_rdata = lo_now[csr_addr[4:0]];    // 0xB03.. mhpmcounter, 0xC03.. hpmcounter
            7'h5C, 7'h64: csr_rdata = hi_now[csr_addr[4:0]];    // 0xB83.. , 0xC83..
            7'h19:        csr_rdata = {27'b0, hpme[csr_addr[4:0]]};  // 0x323.. mhpmevent
            default: ;
          endcase
        end
      end
    endcase
  end

  // New value for a CSR write: CSRRW writes, CSRRS sets bits, CSRRC clears them
  reg [31:0] nv;
  always @(*) begin
    case (csr_op[1:0])
      2'b01:   nv = csr_wdata;
      2'b10:   nv = csr_rdata | csr_wdata;
      2'b11:   nv = csr_rdata & ~csr_wdata;
      default: nv = csr_rdata;
    endcase
  end

  // mret in EX can meet an older CSR write to mepc in MEM (csrw mepc; mret): return to the value being written
  assign mepc_out  = (csr_wr && csr_addr == CSR_MEPC) ? {nv[31:1], 1'b0} : mepc;

  // Counter events this cycle: which counters an event reaches, before mcountinhibit's bit and a write to the
  // counter (the registered "pending" bit takes the event, cnt_pend below)
  reg [16:0] cnt_ev;
  always @(*) begin
    cnt_ev    = 17'b0;
    cnt_ev[0] = 1'b1;
    cnt_ev[2] = instr_retired;
    for (hi = 3; hi <= 16; hi = hi + 1)
      cnt_ev[hi] = hpme[hi] != 5'd0 && hpme[hi] <= 5'd16 && hpm_ev[hpme[hi]];
    cnt_ev = cnt_ev & ~mcountinhibit[16:0];
  end

  // A write to the machine counters (a trap takes the cycle's CSR write away, as for every CSR). A write to a
  // half replaces it. A write to the low half also replaces the cycle's increment of it (the event is not
  // registered), but not that increment's carry; a write to the high half replaces the carry that cycle would
  // add to it. What is not written takes the pending event and the registered carry, as in any other cycle.
  wire        cnt_wr = csr_wr && !trap_enter;
  reg  [16:0] cnt_wlo, cnt_whi;
  always @(*) begin
    cnt_wlo = 17'b0;
    cnt_whi = 17'b0;
    for (hi = 0; hi <= 16; hi = hi + 1) begin
      cnt_wlo[hi] = cnt_wr && csr_addr == 12'hB00 + {7'b0, hi[4:0]};
      cnt_whi[hi] = cnt_wr && csr_addr == 12'hB80 + {7'b0, hi[4:0]};
    end
    cnt_wlo[1] = 1'b0;     // time is not implemented
    cnt_whi[1] = 1'b0;
  end

  // CSR Write / Trap
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      mstatus  <= 32'b0;
      mie      <= 32'b0;
      mtvec    <= 32'b0;
      mscratch <= 32'b0;
      mepc     <= 32'b0;
      mcause   <= 32'b0;
      mtval    <= 32'b0;
      mcountinhibit <= 32'b0;
      cnt_pend <= 17'b0;
      cy_ev    <= 17'b0;
      cy_ok    <= 17'b0;
      for (hi = 0; hi <= 16; hi = hi + 1) begin cnt_lo[hi] <= 32'b0; cnt_hi[hi] <= 32'b0; end
      for (hi = 3; hi <= 16; hi = hi + 1) hpme[hi] <= hi[4:0] - 5'd2;
    end else begin
      // The counters: add last cycle's event and its carry, register this cycle's, apply a write
      cnt_pend <= cnt_ev & ~cnt_wlo;
      cy_ev    <= cnt_ev;
      cy_ok    <= lo_ones & ~cnt_whi;
      for (hi = 0; hi <= 16; hi = hi + 1) begin
        cnt_lo[hi] <= cnt_wlo[hi] ? nv : lo_now[hi];
        cnt_hi[hi] <= cnt_whi[hi] ? nv : hi_now[hi];
      end

      if (trap_enter) begin
        mepc       <= trap_pc;
        mcause     <= trap_cause;
        mtval      <= trap_val;
        mstatus[7] <= mstatus[3];
        mstatus[3] <= 1'b0;
      end else begin
        if (csr_wr) begin
          case (csr_addr)
            CSR_MSTATUS:  mstatus  <= nv & 32'h88;
            CSR_MIE:      mie      <= nv;
            CSR_MTVEC:    mtvec    <= {nv[31:2], 2'b00};
            CSR_MSCRATCH: mscratch <= nv;
            CSR_MEPC:     mepc     <= {nv[31:1], 1'b0};   // IALIGN = 16 with the C extension
            CSR_MCAUSE:   mcause   <= nv;
            CSR_MTVAL:    mtval    <= nv;
            // The machine counters are writable (cnt_wlo, cnt_whi above); a write to the low half replaces
            // that cycle's increment. The user aliases (0xC00...) are read-only: a write to them is ignored.
            CSR_MCOUNTINHIBIT: mcountinhibit <= nv;
            default: begin
              if (csr_addr[4:0] >= 5'd3 && csr_addr[4:0] <= 5'd16) begin
                case (csr_addr[11:5])
                  7'h19: hpme[csr_addr[4:0]]        <= nv[4:0];
                  default: ;
                endcase
              end
            end
          endcase
        end
        // mret acts after an older CSR write in the same cycle (csrw mstatus; mret): it sees the written value
        if (mret) begin
          mstatus[3] <= (csr_wr && csr_addr == CSR_MSTATUS) ? nv[7] : mstatus[7];
          mstatus[7] <= 1'b1;
        end
      end
    end
  end

endmodule
