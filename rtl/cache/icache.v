// ============================================================================
// icache.v — 2-Way Set-Associative Instruction Cache
// ============================================================================
// Two-stage lookup. The core presents the address of the word it will want
// NEXT cycle (addr_next); tag and data are read from block RAM with a
// registered output, so in the cycle the word is wanted (IF2) only the tag
// compare and the way select are left. A hit still takes one cycle.
// A miss takes as long as before: the word the fill was for is kept in
// crit_word and delivered in S_DONE, while the block RAM, written by then,
// is read for the next fetch.

module icache #(
  parameter SETS       = 64,
  parameter WAYS       = 2,
  parameter LINE_BYTES = 16   // 4 words per line
)(
  input  wire        clk,
  input  wire        rst_n,

  // CPU interface
  input  wire [31:0] addr_next,    // word address wanted next cycle (IF1)
  input  wire        rd_en,
  input  wire        invalidate,   // FENCE.I: drop every line (taken when not filling)
  output reg  [31:0] rdata,
  output reg         ready,

  // Memory interface (simplified: word-at-a-time fill)
  output reg  [31:0] mem_addr,
  output reg         mem_rd,
  input  wire [31:0] mem_rdata,
  input  wire        mem_valid
);

  localparam OFFSET_W = $clog2(LINE_BYTES);   // 4 bits
  localparam SET_W    = $clog2(SETS);          // 8 bits at the SoC's 256 sets (8 KB)
  localparam TAG_W    = 32 - SET_W - OFFSET_W; // 20 bits at 256 sets
  localparam WORDS    = LINE_BYTES / 4;        // 4

  // ── Storage ──────────────────────────────────────────────────────────
  // One block-RAM array per way and per kind, each with one registered read
  // port. The valid bits and LRU bits stay in flip-flops (they are reset and
  // cleared in bulk by FENCE.I) and are read in IF2 with the registered set.
  (* ram_style = "block" *) reg [TAG_W-1:0] tag0 [0:SETS-1];
  (* ram_style = "block" *) reg [TAG_W-1:0] tag1 [0:SETS-1];
  (* ram_style = "block" *) reg [31:0]      data0[0:SETS*WORDS-1];   // index {set, word}
  (* ram_style = "block" *) reg [31:0]      data1[0:SETS*WORDS-1];
  reg                valid_mem[0:SETS-1][0:WAYS-1];
  reg                lru      [0:SETS-1]; // 0 = way0 is LRU

  // ── Address: the registered copy is the word being looked up (IF2) ──
  reg  [31:0] addr;
  wire [TAG_W-1:0]    tag;
  wire [SET_W-1:0]    set;
  wire [OFFSET_W-3:0] word_sel;
  wire [SET_W-1:0]    set_n  = addr_next[SET_W+OFFSET_W-1:OFFSET_W];
  wire [OFFSET_W-3:0] word_n = addr_next[OFFSET_W-1:2];

  assign tag      = addr[31:SET_W+OFFSET_W];
  assign set      = addr[SET_W+OFFSET_W-1:OFFSET_W];
  assign word_sel = addr[OFFSET_W-1:2];

  always @(posedge clk) addr <= addr_next;

  // Registered reads (IF1): the block RAM output register is IF2's input
  reg [TAG_W-1:0] tag0_q, tag1_q;
  reg [31:0]      data0_q, data1_q;
  always @(posedge clk) begin
    tag0_q  <= tag0[set_n];
    tag1_q  <= tag1[set_n];
    data0_q <= data0[{set_n, word_n}];
    data1_q <= data1[{set_n, word_n}];
  end

  // ── Hit detection (IF2) ──────────────────────────────────────────────
  wire hit_way0, hit_way1, hit;
  assign hit_way0 = valid_mem[set][0] && (tag0_q == tag);
  assign hit_way1 = valid_mem[set][1] && (tag1_q == tag);
  assign hit      = hit_way0 || hit_way1;

  // ── FSM ──────────────────────────────────────────────────────────────
  localparam [1:0] S_IDLE = 2'd0, S_FILL = 2'd1, S_DONE = 2'd2;
  reg [1:0] state;
  reg [1:0] fill_word_cnt;
  reg       fill_way;
  reg [31:0] fill_base_addr;
  reg [31:0] crit_word;       // the filled word the fetch asked for

  integer s, w;

  always @(*) begin
    ready  = 1'b0;
    rdata  = 32'b0;
    mem_rd = 1'b0;
    mem_addr = 32'b0;

    case (state)
      S_IDLE: begin
        if (rd_en && hit) begin
          ready = 1'b1;
          rdata = hit_way0 ? data0_q : data1_q;
        end else if (rd_en && !hit) begin
          ready = 1'b0;
        end else begin
          ready = 1'b1;
        end
      end
      S_FILL: begin
        mem_rd   = 1'b1;
        mem_addr = {fill_base_addr[31:OFFSET_W], fill_word_cnt, 2'b00};
        ready    = 1'b0;
      end
      S_DONE: begin
        ready = 1'b1;
        rdata = crit_word;
      end
      default: begin
        ready = 1'b0;
      end
    endcase
  end

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state         <= S_IDLE;
      fill_word_cnt <= 2'b0;
      fill_way      <= 1'b0;
      fill_base_addr <= 32'b0;
      for (s = 0; s < SETS; s = s + 1) begin
        for (w = 0; w < WAYS; w = w + 1)
          valid_mem[s][w] <= 1'b0;
        lru[s] <= 1'b0;
      end
    end else begin
      case (state)
        S_IDLE: begin
          if (invalidate) begin
            for (s = 0; s < SETS; s = s + 1)
              for (w = 0; w < WAYS; w = w + 1)
                valid_mem[s][w] <= 1'b0;
          end else if (rd_en && hit) begin
            lru[set] <= hit_way0 ? 1'b1 : 1'b0;
          end else if (rd_en && !hit) begin
            fill_way       <= lru[set] ? 1'b1 : 1'b0;
            fill_word_cnt  <= 2'b0;
            fill_base_addr <= addr;
            state          <= S_FILL;
          end
        end

        S_FILL: begin
          if (mem_valid) begin
            if (fill_word_cnt == 2'd3) begin
              valid_mem[set][fill_way] <= 1'b1;
              lru[set]                 <= fill_way ? 1'b0 : 1'b1;
              state                    <= S_DONE;
            end else begin
              fill_word_cnt <= fill_word_cnt + 1'b1;
            end
          end
        end

        S_DONE: begin
          // The core can take a FENCE.I in the cycle the filled word is
          // delivered; drop every line then too, or the invalidate is lost
          if (invalidate)
            for (s = 0; s < SETS; s = s + 1)
              for (w = 0; w < WAYS; w = w + 1)
                valid_mem[s][w] <= 1'b0;
          state <= S_IDLE;
        end

        default: state <= S_IDLE;
      endcase
    end
  end

  // ── Data and tag arrays ──────────────────────────────────────────────
  // Written outside the reset process, so FPGA tools build them as block RAM
  // (the valid bits keep their reset)
  always @(posedge clk) begin
    if (state == S_FILL && mem_valid) begin
      if (fill_word_cnt == word_sel) crit_word <= mem_rdata;
      if (!fill_way) data0[{set, fill_word_cnt}] <= mem_rdata;
      else           data1[{set, fill_word_cnt}] <= mem_rdata;
      if (fill_word_cnt == 2'd3) begin
        if (!fill_way) tag0[set] <= tag;
        else           tag1[set] <= tag;
      end
    end
  end

endmodule
