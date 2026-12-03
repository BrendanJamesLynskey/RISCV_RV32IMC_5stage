// ============================================================================
// branch_predictor.v — Branch direction predictor and Branch Target Buffer
// ============================================================================
// BP_KIND picks the direction predictor (H&P 6th ed. §3.3):
//   0  static not-taken
//   1  one bit per entry: repeat the last outcome
//   2  two-bit saturating counters (the design's predictor; the default)
//   3  gshare: two-bit counters indexed by PC xor global history
//   4  tournament: a chooser of two-bit counters picks, per branch, between
//      kind 2 and kind 3
// Kind 2 is the original circuit, unchanged.
//
// 256-entry BHT indexed by PC[8:1]. Predicts taken/not-taken.
// BTB (Branch Target Buffer) stores the last known target for taken branches,
// and for jumps (JAL always; JALR when JALR_BTB is set), which it marks as
// unconditional: a BTB hit on a jump predicts taken whatever the BHT says.
// Indexes and tags use halfword addresses (PC[31:1]): with RV32C, two
// instructions can share a word, and must not share an entry.
//
// Return-address stack (RAS_DEPTH entries, 0 = none). A BTB entry also records
// what the jump does to the stack, from the hint table of the unprivileged
// specification (section 2.5, "Return-address stack prediction hints"; the
// link registers are x1 and x5): JAL or JALR with rd a link register pushes
// its return address (a call); JALR with rs1 a link register and rd not, or rd
// a different link register, pops (a return; with a push too, a coroutine
// swap); rd = rs1 = a link register only pushes. A predicted pop takes its
// target from the top of the stack instead of the BTB.
// Two copies of the stack: the speculative one is changed in IF, when a
// predicted call or return is passed to ID (pred_fire); the committed one in
// EX, when a jump leaves EX for MEM (commit). A redirect (mispredict, trap,
// MRET, FENCE.I) copies the committed stack, with this cycle's commit, into
// the speculative one, so a wrong path leaves nothing behind. The stack is
// circular: a call deeper than RAS_DEPTH overwrites the oldest entry, and a
// return past the bottom predicts a stale address (a mispredict, not an error).
// ============================================================================

`include "brv32p_bp.vh"

module branch_predictor #(
  parameter BP_KIND     = `BP_KIND_DEFAULT,
  parameter BHT_ENTRIES = `BP_BHT_DEFAULT,
  parameter BTB_ENTRIES = `BP_BTB_DEFAULT,  // BTB entries (direct mapped, a power of two)
  parameter GH_BITS     = `BP_GH_DEFAULT,   // gshare/tournament: history length (0 .. log2(BHT_ENTRIES))
  parameter RAS_DEPTH   = `BP_RAS_DEFAULT,  // return-address stack entries: 0 (none) or a power of two
  parameter JALR_BTB    = `BP_JALR_BTB_DEFAULT  // 1: JALR that is not a predicted return goes to its last target (BTB)
)(
  input  wire        clk,
  input  wire        rst_n,

  // Prediction request (IF stage)
  input  wire [31:0] pc,
  output wire        pred_taken,
  output wire [31:0] pred_target,
  output wire        pred_valid,    // BTB hit
  output wire        pred_ret,      // the hit is a return: pred_target is the top of the stack
  input  wire        pred_fire,     // the prediction at pc is used: the instruction moves on to ID
  input  wire [31:0] pred_link,     // its return address (pc + its length), pushed by a predicted call

  // Update from EX stage
  input  wire        update_en,     // a conditional branch or loop end resolves
  input  wire [31:0] update_pc,
  input  wire        update_taken,
  input  wire [31:0] update_target,
  input  wire        update_jump,   // a JAL or JALR leaves EX for MEM (its RAS action is committed)
  input  wire        update_jalr,   // ... and it is a JALR
  input  wire [4:0]  update_rd,     // its rd and rs1, for the hint table
  input  wire [4:0]  update_rs1,
  input  wire [31:0] update_link,   // its return address
  input  wire        restore        // a redirect this cycle: the speculative stack takes the committed one
);

  localparam BHT_IDX_W = $clog2(BHT_ENTRIES);
  localparam BTB_IDX_W = $clog2(BTB_ENTRIES);

  wire [BHT_IDX_W-1:0] pred_idx;
  wire [BHT_IDX_W-1:0] upd_idx;
  assign pred_idx = pc[BHT_IDX_W:1];
  assign upd_idx  = update_pc[BHT_IDX_W:1];

  genvar g;

  wire dir_taken;                       // the direction predictor's answer

  // ── BHT: 2-bit saturating counters (kind 2 and the local half of 4) ──
  reg [1:0] bht [0:BHT_ENTRIES-1];
  wire      bht_taken = bht[pred_idx][1];  // MSB = prediction

  generate
    if (BP_KIND == 2 || BP_KIND == 4) begin : g_bht2
      // One always block per entry (generate), so each resets on its own; a
      // reset loop of non-blocking array writes is not supported when this is
      // linted or simulated with Verilator.
      for (g = 0; g < BHT_ENTRIES; g = g + 1) begin : g_bht
        always @(posedge clk or negedge rst_n) begin
          if (!rst_n)
            bht[g] <= 2'b01;                       // weakly not-taken
          else if (update_en && upd_idx == g) begin
            if (update_taken && bht[g] != 2'b11)
              bht[g] <= bht[g] + 1'b1;             // saturating counter
            else if (!update_taken && bht[g] != 2'b00)
              bht[g] <= bht[g] - 1'b1;
          end
        end
      end
    end
  endgenerate

  // ── Global history and gshare (kinds 3 and 4) ──────────────────────────
  // The history holds the outcomes of the last GH_BITS branches that have
  // resolved in EX (not speculatively: fetch runs a few cycles ahead of it).
  // A branch is trained in the counter it was predicted from, not the one
  // today's history would pick: predictions are remembered by fetch address
  // in a small table (hs_*), standing in for the history a full design
  // would carry down the pipeline with the branch.
  localparam GHW = (GH_BITS < 1) ? 1 : (GH_BITS > BHT_IDX_W ? BHT_IDX_W : GH_BITS);

  wire g_taken;                         // gshare's prediction
  wire cho_global;                      // the chooser trusts gshare (kind 4)

  generate
    if (BP_KIND >= 3) begin : g_gshare
      reg  [GHW-1:0] ghr;
      /* verilator lint_off WIDTHEXPAND */
      wire [GHW-1:0] taken_bit = update_taken;     // zero-extended: GHW may be 1
      /* verilator lint_on WIDTHEXPAND */
      wire [BHT_IDX_W-1:0] gh_ext = (GH_BITS == 0) ? {BHT_IDX_W{1'b0}} : ghr;
      wire [BHT_IDX_W-1:0] g_pred_idx = pred_idx ^ gh_ext;

      reg [1:0] gcnt [0:BHT_ENTRIES-1];
      assign g_taken = gcnt[g_pred_idx][1];

      // what was predicted at each fetch address (indexed like the BTB)
      reg [GHW-1:0] hs_hist [0:BTB_ENTRIES-1];
      reg           hs_loc  [0:BTB_ENTRIES-1];
      reg           hs_glb  [0:BTB_ENTRIES-1];
      wire [BTB_IDX_W-1:0] hs_pred_idx = pc[BTB_IDX_W:1];
      wire [BTB_IDX_W-1:0] hs_upd_idx  = update_pc[BTB_IDX_W:1];
      wire [GHW-1:0]       hs_hist_upd = hs_hist[hs_upd_idx];
      wire [BHT_IDX_W-1:0] hh_ext      = (GH_BITS == 0) ? {BHT_IDX_W{1'b0}} : hs_hist_upd;
      wire [BHT_IDX_W-1:0] g_upd_idx   = upd_idx ^ hh_ext;
      wire                 upd_loc     = hs_loc[hs_upd_idx];
      wire                 upd_glb     = hs_glb[hs_upd_idx];

      always @(posedge clk) begin
        hs_hist[hs_pred_idx] <= gh_ext[GHW-1:0];
        hs_loc[hs_pred_idx]  <= bht_taken;
        hs_glb[hs_pred_idx]  <= g_taken;
      end
      always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
          ghr <= {GHW{1'b0}};
        else if (update_en)
          ghr <= (ghr << 1) | taken_bit;
      end
      for (g = 0; g < BHT_ENTRIES; g = g + 1) begin : g_gcnt
        always @(posedge clk or negedge rst_n) begin
          if (!rst_n)
            gcnt[g] <= 2'b01;
          else if (update_en && g_upd_idx == g) begin
            if (update_taken && gcnt[g] != 2'b11)
              gcnt[g] <= gcnt[g] + 1'b1;
            else if (!update_taken && gcnt[g] != 2'b00)
              gcnt[g] <= gcnt[g] - 1'b1;
          end
        end
      end

      if (BP_KIND == 4) begin : g_tourn
        // The chooser moves toward whichever half was right, when they differed
        reg [1:0] cho [0:BHT_ENTRIES-1];          // MSB set = trust gshare
        assign cho_global = cho[pred_idx][1];
        for (g = 0; g < BHT_ENTRIES; g = g + 1) begin : g_cho
          always @(posedge clk or negedge rst_n) begin
            if (!rst_n)
              cho[g] <= 2'b01;                         // weakly local
            else if (update_en && upd_idx == g && upd_loc != upd_glb) begin
              if (upd_glb == update_taken && cho[g] != 2'b11)
                cho[g] <= cho[g] + 1'b1;
              else if (upd_glb != update_taken && cho[g] != 2'b00)
                cho[g] <= cho[g] - 1'b1;
            end
          end
        end
      end else begin : g_notourn
        assign cho_global = 1'b0;
      end
    end else begin : g_nogshare
      assign g_taken    = 1'b0;
      assign cho_global = 1'b0;
    end
  endgenerate

  // ── One bit per entry (kind 1) ───────────────────────────────────────
  wire bht1_taken;
  generate
    if (BP_KIND == 1) begin : g_bht1
      reg [BHT_ENTRIES-1:0] bht1;
      assign bht1_taken = bht1[pred_idx];
      always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
          bht1 <= {BHT_ENTRIES{1'b0}};
        else if (update_en)
          bht1[upd_idx] <= update_taken;
      end
    end else begin : g_nobht1
      assign bht1_taken = 1'b0;
    end
  endgenerate

  assign dir_taken = (BP_KIND == 0) ? 1'b0 :
                     (BP_KIND == 1) ? bht1_taken :
                     (BP_KIND == 3) ? g_taken :
                     (BP_KIND == 4) ? (cho_global ? g_taken : bht_taken) :
                                      bht_taken;

  // ── The jump's stack action (hint table) ───────────────────────────────
  localparam RAS_ON = (RAS_DEPTH > 0);
  wire upd_rd_link  = (update_rd  == 5'd1) || (update_rd  == 5'd5);
  wire upd_rs1_link = update_jalr && ((update_rs1 == 5'd1) || (update_rs1 == 5'd5));
  wire upd_push     = upd_rd_link;
  wire upd_pop      = upd_rs1_link && (!upd_rd_link || update_rd != update_rs1);
  // which jumps the BTB learns: every JAL; a return when there is a stack; other JALR if JALR_BTB
  wire upd_btb_jump = update_jump && (!update_jalr || (RAS_ON && upd_pop) || (JALR_BTB != 0));

  // ── BTB: direct-mapped target cache ──────────────────────────────────
  reg [31:0]              btb_target [0:BTB_ENTRIES-1];
  reg [31-BTB_IDX_W-1:0]  btb_tag   [0:BTB_ENTRIES-1];
  reg                      btb_valid [0:BTB_ENTRIES-1];
  reg                      btb_jmp   [0:BTB_ENTRIES-1];   // unconditional: JAL or JALR
  reg                      btb_push  [0:BTB_ENTRIES-1];   // a call: push the return address
  reg                      btb_pop   [0:BTB_ENTRIES-1];   // a return: the target is the top of the stack

  wire [BTB_IDX_W-1:0]     btb_pred_idx;
  wire [BTB_IDX_W-1:0]     btb_upd_idx;
  wire [31-BTB_IDX_W-1:0]  btb_pred_tag;
  wire [31-BTB_IDX_W-1:0]  btb_upd_tag;

  assign btb_pred_idx = pc[BTB_IDX_W:1];
  assign btb_upd_idx  = update_pc[BTB_IDX_W:1];
  assign btb_pred_tag = pc[31:BTB_IDX_W+1];
  assign btb_upd_tag  = update_pc[31:BTB_IDX_W+1];

  wire [31:0] ras_top;
  wire        hit_jmp = btb_jmp[btb_pred_idx];
  wire        hit_pop = btb_pop[btb_pred_idx];

  assign pred_valid  = btb_valid[btb_pred_idx] &&
                       (btb_tag[btb_pred_idx] == btb_pred_tag);
  assign pred_taken  = dir_taken || hit_jmp;
  assign pred_ret    = RAS_ON && hit_pop;
  assign pred_target = (RAS_ON && hit_pop) ? ras_top : btb_target[btb_pred_idx];

  // ── Update logic ─────────────────────────────────────────────────────
  // One always block per entry (generate), so each resets on its own; a
  // reset loop of non-blocking array writes is not supported when this is
  // linted or simulated with Verilator.
  wire btb_wr = (update_en && update_taken) || upd_btb_jump;
  generate
    // BTB: store the target of taken branches and of the jumps it learns
    for (g = 0; g < BTB_ENTRIES; g = g + 1) begin : g_btb
      always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
          btb_valid[g]  <= 1'b0;
          btb_target[g] <= 32'b0;
          btb_tag[g]    <= 0;
          btb_jmp[g]    <= 1'b0;
          btb_push[g]   <= 1'b0;
          btb_pop[g]    <= 1'b0;
        end else if (btb_wr && btb_upd_idx == g) begin
          btb_valid[g]  <= 1'b1;
          btb_target[g] <= update_target;
          btb_tag[g]    <= btb_upd_tag;
          btb_jmp[g]    <= upd_btb_jump;
          btb_push[g]   <= upd_btb_jump && RAS_ON && upd_push;
          btb_pop[g]    <= upd_btb_jump && RAS_ON && upd_pop;
        end
      end
    end
  endgenerate

  // ── Return-address stack ─────────────────────────────────────────────
  generate
    if (RAS_ON) begin : g_ras
      localparam PW = (RAS_DEPTH > 1) ? $clog2(RAS_DEPTH) : 1;
      // speculative (s_*) and committed (c_*) stacks; ptr indexes the top entry
      reg [31:1]   s_stk [0:RAS_DEPTH-1];
      reg [31:1]   c_stk [0:RAS_DEPTH-1];
      reg [PW-1:0] s_ptr, c_ptr;

      // IF: a predicted call or return passed to ID
      wire s_push = pred_fire && pred_valid && btb_push[btb_pred_idx];
      wire s_pop  = pred_fire && pred_valid && hit_pop;
      // EX: a jump leaving EX, by the hint table
      wire c_push = update_jump && upd_push;
      wire c_pop  = update_jump && upd_pop;

      // ptr after the action: a pop (alone) moves down, a push (alone) up; both replace the top
      wire [PW-1:0] s_ptr_n = (s_push && !s_pop) ? s_ptr + 1'b1 : (s_pop && !s_push) ? s_ptr - 1'b1 : s_ptr;
      wire [PW-1:0] c_ptr_n = (c_push && !c_pop) ? c_ptr + 1'b1 : (c_pop && !c_push) ? c_ptr - 1'b1 : c_ptr;
      wire [PW-1:0] s_widx  = s_pop ? s_ptr : s_ptr + 1'b1;     // where a push writes
      wire [PW-1:0] c_widx  = c_pop ? c_ptr : c_ptr + 1'b1;

      assign ras_top = {s_stk[s_ptr], 1'b0};

      always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
          s_ptr <= {PW{1'b0}};
          c_ptr <= {PW{1'b0}};
        end else begin
          c_ptr <= c_ptr_n;
          s_ptr <= restore ? c_ptr_n : s_ptr_n;
        end
      end
      for (g = 0; g < RAS_DEPTH; g = g + 1) begin : g_ent
        wire [31:1] c_next = (c_push && c_widx == g) ? update_link[31:1] : c_stk[g];
        always @(posedge clk or negedge rst_n) begin
          if (!rst_n) begin
            c_stk[g] <= 31'b0;
            s_stk[g] <= 31'b0;
          end else begin
            c_stk[g] <= c_next;
            if (restore)
              s_stk[g] <= c_next;
            else if (s_push && s_widx == g)
              s_stk[g] <= pred_link[31:1];
          end
        end
      end
    end else begin : g_noras
      assign ras_top = 32'b0;
    end
  endgenerate

endmodule
