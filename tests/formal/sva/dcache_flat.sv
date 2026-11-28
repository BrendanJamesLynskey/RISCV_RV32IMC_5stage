// D-cache against a flat memory model, one tracked word (an anyconst address).
//
// The cache is write-through, 2-way, LRU. The claim: every load that completes
// at the tracked word returns what a flat memory holds there, with the store
// still sitting in the write buffer applied on top. That covers the tag match,
// the way select, the line fill, the write-miss fill and the store-hit update,
// for any interleaving of loads and stores of any width, to that word.
// The proof is bounded (sby bmc); the depth covers a full line fill plus a
// write drain. Peripheral addresses (uncached) are excluded.
module dcache_flat (input clk, input rst_n);
	(* anyconst *) wire [29:0] A;                 // tracked word address (bits 31:2)
	(* anyseq *) wire [31:0] addr, wdata, mem_rdata;
	(* anyseq *) wire        rd_en, wr_en, sign_ext, hold, mem_valid, mem_wr_done;
	(* anyseq *) wire [1:0]  width;

	wire [31:0] rdata, mem_addr, mem_wdata;
	wire        ready, mem_rd, mem_wr;
	wire [3:0]  mem_wstrb;

	dcache #(.SETS(2)) dut (.clk(clk), .rst_n(rst_n), .addr(addr), .rd_en(rd_en), .wr_en(wr_en),
		.width(width), .sign_ext(sign_ext), .wdata(wdata), .rdata(rdata), .ready(ready), .hold(hold),
		.mem_addr(mem_addr), .mem_rd(mem_rd), .mem_wr(mem_wr), .mem_wdata(mem_wdata), .mem_wstrb(mem_wstrb),
		.mem_rdata(mem_rdata), .mem_valid(mem_valid), .mem_wr_done(mem_wr_done));

	reg init = 1; always @(posedge clk) init <= 0;
	always @* if (init) assume (!rst_n);
	reg past_valid = 0; always @(posedge clk) past_valid <= rst_n;
	always @* if (past_valid) assume (rst_n);
	always @* assume (A[29:26] != 4'h2);             // not the peripheral window (addr[31:28] == 2)

	// ---- the core's side: one request at a time, held until ready, aligned ----
	reg p_req = 0, p_ready = 0, p_hold = 0; reg [31:0] p_addr, p_wdata; reg p_rd, p_wr, p_sign; reg [1:0] p_width;
	always @(posedge clk) begin
		p_req <= (rd_en || wr_en); p_ready <= ready; p_hold <= hold; p_addr <= addr; p_wdata <= wdata;
		p_rd <= rd_en; p_wr <= wr_en; p_sign <= sign_ext; p_width <= width;
	end
	always @(posedge clk) if (past_valid) begin
		assume (!(rd_en && wr_en));
		// the request stays while the cache is not ready, and while the core holds MEM for another reason
		if (p_req && (!p_ready || p_hold)) assume (rd_en == p_rd && wr_en == p_wr && addr == p_addr && width == p_width &&
		                               sign_ext == p_sign && wdata == p_wdata);
	end
	always @* begin
		assume (width != 2'd3);
		assume (width != 2'd1 || !addr[0]);
		assume (width != 2'd2 || addr[1:0] == 2'b00);
	end

	// ---- the memory side: responds only to requests; a flat word model ----
	reg [31:0] mflat;                                 // the tracked word in memory
	initial mflat = 32'h0;                            // free in the first cycle: set by anyseq below
	reg first = 1;
	(* anyconst *) wire [31:0] mflat_init;
	always @(posedge clk) begin
		first <= 0;
		if (first) mflat <= mflat_init;
		else if (mem_wr && mem_wr_done && mem_addr[31:2] == A) begin : upd
			integer i;
			for (i = 0; i < 4; i = i + 1)
				if (mem_wstrb[i]) mflat[i*8 +: 8] <= mem_wdata[i*8 +: 8];
		end
	end
	wire [31:0] mflat_now = first ? mflat_init : mflat;
	always @(posedge clk) if (rst_n) begin
		assume (!mem_valid || mem_rd);
		assume (!mem_wr_done || mem_wr);
		if (mem_rd && mem_valid && mem_addr[31:2] == A) assume (mem_rdata == mflat_now);
	end

	// ---- the property ----
	wire [31:0] wb_old = mflat_now;
	reg [31:0] model;                                 // memory with the buffered store applied
	always @* begin : mk
		integer i;
		model = wb_old;
		if (mem_wr && mem_addr[31:2] == A)
			for (i = 0; i < 4; i = i + 1)
				if (mem_wstrb[i]) model[i*8 +: 8] = mem_wdata[i*8 +: 8];
	end
	reg [31:0] expect_r;
	always @* begin
		case (width)
			2'd0: expect_r = sign_ext ? {{24{model[addr[1:0]*8 + 7]}}, model[addr[1:0]*8 +: 8]} : {24'b0, model[addr[1:0]*8 +: 8]};
			2'd1: expect_r = sign_ext ? {{16{model[addr[1]*16 + 15]}}, model[addr[1]*16 +: 16]} : {16'b0, model[addr[1]*16 +: 16]};
			default: expect_r = model;
		endcase
	end
	always @(posedge clk) if (rst_n && past_valid)
		if (rd_en && ready && addr[31:2] == A) assert (rdata == expect_r);
endmodule
