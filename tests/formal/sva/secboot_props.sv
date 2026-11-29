// Secure boot: the fuse block and the instruction-fetch gate, together (rtl/periph/secboot_fuse.v, secboot_gate.v).
//
// The bus into the fuse block, and the I-cache's request into the gate, are completely free (anyseq): any
// sequence of reads and writes, any fetch address. Proved (k-induction with PDR, so for all depths):
//   P1  the reference digest cannot be rewritten once locked, and the lock cannot be cleared (only a reset does)
//   P2  the status moves only 0 -> 1 or 0 -> 2, and then never changes until a reset
//   P3  BOOTED (status 1) is reached only with the candidate equal to the reference, both frozen from then on
//   P4  a fetch request outside the ROM window leaves the gate only when status is BOOTED, hence only after
//       the digest matched: "execution cannot leave the ROM before the compare passes"
// Assumptions: the reset is applied at the start and not again (the RTL's asynchronous reset is turned into a
// synchronous one by run_sva.sh); the gate is on the I-cache's memory port; the I-cache starts empty. The ROM's
// software is not part of the proof: a ROM that jumps early only hangs at the gate (tested in simulation).
module secboot_props (input clk, input rst_n);
	(* anyseq *) wire [7:0]  addr;
	(* anyseq *) wire [31:0] wdata, ic_addr;
	(* anyseq *) wire        wr_en, rd_en, ic_rd;

	wire [31:0]  rdata;
	wire [1:0]   status;
	wire         locked, booted, rd_out, blocked;
	wire [255:0] hash_out, cand_out;

	localparam [255:0] H0 = 256'h0123456789abcdeffedcba98765432100f1e2d3c4b5a69788796a5b4c3d2e1f0;

	secboot_fuse #(.HASH_INIT(H0)) fuse (.clk(clk), .rst_n(rst_n), .addr(addr), .wr_en(wr_en), .rd_en(rd_en),
		.wdata(wdata), .rdata(rdata), .status(status), .locked(locked), .booted(booted),
		.hash_out(hash_out), .cand_out(cand_out));
	secboot_gate #(.ROM_BASE(32'h8000_0000), .ROM_LIMIT(32'h8000_4000)) gate (.ic_addr(ic_addr), .ic_rd(ic_rd),
		.booted(booted), .rd_out(rd_out), .blocked(blocked));

	reg init = 1; always @(posedge clk) init <= 0;
	always @* if (init) assume (!rst_n);            // reset first
	reg past_valid = 0; always @(posedge clk) past_valid <= rst_n;
	always @* if (past_valid) assume (rst_n);       // and then released for good

	// P1
	always @(posedge clk) if (past_valid && $past(rst_n) && $past(locked)) begin
		assert (locked);
		assert (hash_out == $past(hash_out));
	end
	// P2
	always @(posedge clk) if (past_valid && $past(rst_n)) begin
		if ($past(status) != 2'd0) assert (status == $past(status));
		assert (status != 2'd3);
	end
	// P3 (an invariant, so also true in the cycle the status changes)
	always @* if (rst_n && past_valid && status == 2'd1) begin
		assert (cand_out == hash_out);
		assert (locked);
	end
	// P4
	always @* if (rst_n && past_valid && rd_out && !(ic_addr >= 32'h8000_0000 && ic_addr < 32'h8000_4000))
		assert (status == 2'd1 && cand_out == hash_out && locked);
	always @* if (blocked) assert (!rd_out);

	// not vacuous: the status can reach BOOTED, and a write before the lock can change the digest
	always @* cover (past_valid && status == 2'd1);
	always @* cover (past_valid && status == 2'd2);
	always @* cover (past_valid && hash_out != H0);
	always @* cover (past_valid && rd_out && ic_addr >= 32'h8000_4000);
endmodule
