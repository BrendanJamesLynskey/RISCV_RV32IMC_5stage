// ============================================================================
// perf_events.v — the performance events: where each cycle goes
//
// A hardware copy of tests/bench/cpi_breakdown.py. Every cycle in which no instruction retires is
// charged to exactly one cause. Each pipeline stage carries a tag: an instruction, or a bubble with
// the reason it was made; the tags advance by the same rules as the pipeline's registers (cleared,
// loaded or held, from the previous cycle's stall and flush signals), and a cycle in which WB holds a
// bubble is lost to that bubble's tag. The result is one event pulse per cause per cycle, so the
// counters in csr.v sum to (cycles - retired) exactly, and each equals the script's figure.
//
// Event numbers (the default event of mhpmcounter(N) is N-2):
//    1 load-use          2 mul-use           3 csr-use           4 mul/div busy
//    5 mispredict flush  6 trap/mret/fence.i 7 I-cache miss      8 D-cache miss
//    9 straddle         10 other (pipeline fill)
//   11 retired conditional branches          12 mispredicted branches (redirects)
//   13 I-cache stalls begun                  14 D-cache stalls begun
//   15 mispredicted jumps (JAL/JALR redirects, part of 12)
//   16 returns predicted from the return-address stack, and right
// ============================================================================
module perf_events (
  input  wire        clk,
  input  wire        rst_n,
  input  wire        valid_wb,
  input  wire [31:0] raw_wb,
  input  wire        dmem_stall, imem_stall,
  input  wire        stall_ex, stall_id, flush_id, flush_ex, flush_mem, mem_stall,
  input  wire        load_use, mul_use, csr_use, mispredict,
  input  wire        jump_ex,       // the instruction in EX is a JAL or JALR
  input  wire        ras_hit,       // a return predicted from the stack leaves EX, its target right
  input  wire        trap_enter, exc_mem, valid_mem, irq_take, mret, fencei, fetch_wait,
  output wire [16:1] ev
);
  localparam [3:0] T_FILL = 4'd0, T_LU = 4'd1, T_MU = 4'd2, T_CU = 4'd3, T_DIV = 4'd4, T_MQ2 = 4'd5,
                   T_MISP = 4'd6, T_TRAP = 4'd7, T_INT = 4'd8, T_MRET = 4'd9, T_FI = 4'd10,
                   T_IC = 4'd11, T_DC = 4'd12, T_STR = 4'd13, T_FLUSH = 4'd14;

  reg [3:0] t_id, t_ex, t_mem, t_wb, last_redirect;
  reg       ic_q, dc_q;

  wire [3:0] redirect = trap_enter ? ((irq_take && !exc_mem) ? T_INT : T_TRAP) :
                        mret ? T_MRET : mispredict ? T_MISP : fencei ? T_FI : T_FLUSH;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      t_id <= T_FILL; t_ex <= T_FILL; t_mem <= T_FILL; t_wb <= T_FILL; last_redirect <= T_FLUSH;
      ic_q <= 1'b0; dc_q <= 1'b0;
    end else begin
      ic_q <= imem_stall; dc_q <= dmem_stall;
      // MEM
      if (flush_mem)         t_mem <= redirect;
      else if (!mem_stall)   t_mem <= stall_ex ? T_DIV : t_ex;
      // WB
      if (mem_stall)                      t_wb <= dmem_stall ? T_DC : imem_stall ? T_IC : T_MQ2;
      else if (exc_mem && valid_mem)      t_wb <= T_TRAP;
      else                                t_wb <= t_mem;
      // EX
      if (flush_ex && !mem_stall)
        t_ex <= flush_id ? redirect : load_use ? T_LU : mul_use ? T_MU : csr_use ? T_CU : T_LU;
      else if (!stall_ex && !mem_stall) t_ex <= t_id;
      // ID
      if (flush_id) begin
        t_id <= redirect; last_redirect <= redirect;
      end else if (!stall_id && !mem_stall)
        t_id <= imem_stall ? T_IC : fetch_wait ? last_redirect : T_STR;
    end
  end

  // retired conditional branch, 32-bit or compressed (c.beqz, c.bnez)
  wire is_br = raw_wb[1:0] == 2'b11 ? (raw_wb[6:0] == 7'b1100011)
                                    : (raw_wb[1:0] == 2'b01 && raw_wb[15:14] == 2'b11);
  wire lost = !valid_wb;
  assign ev[1]  = lost && t_wb == T_LU;
  assign ev[2]  = lost && t_wb == T_MU;
  assign ev[3]  = lost && t_wb == T_CU;
  assign ev[4]  = lost && (t_wb == T_DIV || t_wb == T_MQ2);
  assign ev[5]  = lost && t_wb == T_MISP;
  assign ev[6]  = lost && (t_wb == T_TRAP || t_wb == T_INT || t_wb == T_MRET || t_wb == T_FI);
  assign ev[7]  = lost && t_wb == T_IC;
  assign ev[8]  = lost && t_wb == T_DC;
  assign ev[9]  = lost && t_wb == T_STR;
  assign ev[10] = lost && (t_wb == T_FILL || t_wb == T_FLUSH);
  assign ev[11] = valid_wb && is_br;
  assign ev[12] = flush_id && !trap_enter && !mret && mispredict;
  assign ev[13] = imem_stall && !ic_q;
  assign ev[14] = dmem_stall && !dc_q;
  assign ev[15] = flush_id && !trap_enter && !mret && mispredict && jump_ex;
  assign ev[16] = ras_hit;
endmodule
