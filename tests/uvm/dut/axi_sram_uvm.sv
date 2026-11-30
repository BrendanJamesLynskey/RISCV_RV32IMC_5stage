// ============================================================================
// axi_sram_uvm.sv - AXI4-Lite memory slave with random wait states, for the UVM bench
// ============================================================================
// Same module name and ports as rtl/bus/axi_sram.v: the bench compiles this file instead of that one,
// so the SoC (rtl/brv32p_soc.v) is the unchanged design under test, with only the memory replaced.
// Differences from the RTL model:
//   - READY is held back by a random number of clocks before each address/write beat is accepted
//     (acc_min..acc_max) and the response VALID by another random number (resp_min..resp_max);
//   - the memory word array is called `mem`, as in the RTL model, and the bench peeks and pokes it
//     (mem_if.sv) to load the program and the interrupt schedule and to read results back;
//   - counters of accepted reads and writes.
// With all four latency fields at 0 the handshakes are those of the RTL model.
// The random numbers come from an xorshift32 seeded by the bench, so a seed gives the same waits.
// ============================================================================
module axi_sram #(
  parameter DEPTH     = 8192,
  parameter INIT_FILE = ""
)(
  input  wire        clk,
  input  wire        rst_n,
  input  wire [31:0] araddr,
  input  wire        arvalid,
  output wire        arready,
  output wire [31:0] rdata,
  output wire        rvalid,
  input  wire        rready,
  input  wire [31:0] awaddr,
  input  wire        awvalid,
  output wire        awready,
  input  wire [31:0] wdata,
  input  wire [3:0]  wstrb,
  input  wire        wvalid,
  output wire        wready,
  output wire        bvalid,
  input  wire        bready
);
  localparam AW = $clog2(DEPTH);

  reg [31:0] mem [0:DEPTH-1];
  integer init_i;
  initial for (init_i = 0; init_i < DEPTH; init_i = init_i + 1) mem[init_i] = 32'h0000_0013;

  // bench-writable configuration
  reg [7:0]  acc_min = 0, acc_max = 0, resp_min = 0, resp_max = 0;
  reg [31:0] rng = 32'h1badf00d;
  integer    n_rd = 0, n_wr = 0;      // accepted reads and writes

  function [7:0] pick(input [7:0] lo, input [7:0] hi);
    reg [31:0] x;
    begin
      x = rng; x = x ^ (x << 13); x = x ^ (x >> 17); x = x ^ (x << 5); rng = x;
      pick = (hi <= lo) ? lo : lo + (x[23:8] % (hi - lo + 1));
    end
  endfunction

  // ---- read channel
  localparam [1:0] R_IDLE = 2'd0, R_WAIT = 2'd1, R_RESP = 2'd2;
  reg [1:0]  rst_q;
  reg        r_armed;
  reg [7:0]  r_cnt;
  reg [31:0] rd_data_reg;
  wire       plain = (acc_max == 0) && (resp_max == 0);
  assign arready = (rst_q == R_IDLE) && (plain || (r_armed && r_cnt == 0));
  assign rvalid  = (rst_q == R_RESP);
  assign rdata   = rd_data_reg;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin rst_q <= R_IDLE; r_armed <= 1'b0; r_cnt <= 0; end
    else case (rst_q)
      R_IDLE: begin
        if (arvalid && !plain && !r_armed) begin r_armed <= 1'b1; r_cnt <= pick(acc_min, acc_max); end
        else if (r_armed && r_cnt != 0) r_cnt <= r_cnt - 1'b1;
        if (arvalid && arready) begin
          r_armed <= 1'b0; n_rd = n_rd + 1;
          rd_data_reg <= mem[araddr[AW+1:2]];
          if (resp_max == 0) rst_q <= R_RESP;
          else begin rst_q <= R_WAIT; r_cnt <= pick(resp_min, resp_max); end
        end
      end
      R_WAIT: if (r_cnt == 0) rst_q <= R_RESP; else r_cnt <= r_cnt - 1'b1;
      R_RESP: if (rready) rst_q <= R_IDLE;
      default: rst_q <= R_IDLE;
    endcase
  end

  // ---- write channel
  localparam [1:0] W_IDLE = 2'd0, W_WAIT = 2'd1, W_RESP = 2'd2;
  reg [1:0] wst_q;
  reg       w_armed;
  reg [7:0] w_cnt;
  wire both = awvalid && wvalid;
  assign awready = (wst_q == W_IDLE) && both && (plain || (w_armed && w_cnt == 0));
  assign wready  = awready;
  assign bvalid  = (wst_q == W_RESP);
  integer wr_i;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin wst_q <= W_IDLE; w_armed <= 1'b0; w_cnt <= 0; end
    else case (wst_q)
      W_IDLE: begin
        if (both && !plain && !w_armed) begin w_armed <= 1'b1; w_cnt <= pick(acc_min, acc_max); end
        else if (w_armed && w_cnt != 0) w_cnt <= w_cnt - 1'b1;
        if (awready) begin
          w_armed <= 1'b0; n_wr = n_wr + 1;
          for (wr_i = 0; wr_i < 4; wr_i = wr_i + 1)
            if (wstrb[wr_i]) mem[awaddr[AW+1:2]][wr_i*8 +: 8] <= wdata[wr_i*8 +: 8];
          if (resp_max == 0) wst_q <= W_RESP;
          else begin wst_q <= W_WAIT; w_cnt <= pick(resp_min, resp_max); end
        end
      end
      W_WAIT: if (w_cnt == 0) wst_q <= W_RESP; else w_cnt <= w_cnt - 1'b1;
      W_RESP: if (bready) wst_q <= W_IDLE;
      default: wst_q <= W_IDLE;
    endcase
  end
endmodule
