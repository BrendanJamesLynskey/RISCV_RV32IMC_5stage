// riscv-formal wrapper for brv32p_core.
//
// Configuration (stated in doc/verification/01-formal.md): the core is proved
// on its own memory interface, with the instruction and data caches left out.
// Every input is free, subject to the assumptions below.
module rvfi_wrapper (
	input         clock,
	input         reset,
	`RVFI_OUTPUTS
);
	(* keep *) `rvformal_rand_reg        imem_ready;
	(* keep *) wire [31:0] imem_addr;
`ifdef BRV32P_IMEM_MODEL
	// Instruction memory that gives the same word for the same address: eight
	// words of arbitrary contents, aliased over the address space (address bits
	// [4:2] select). Without it the checks that span several instructions find
	// "bugs" in which a pc holds two different instructions in turn.
	`rvformal_rand_const_reg [255:0] imem_img;
`ifdef BRV32P_IMEM_REGISTERED
	// For a core whose I-cache reads a block RAM one cycle ahead (the word on
	// imem_rdata is the one addressed the cycle before): a combinational model
	// would close a loop through imem_addr, which depends on imem_rdata there.
	reg [31:0] imem_q;
	always @(posedge clock) imem_q <= imem_img[imem_addr[4:2]*32 +: 32];
	wire [31:0] imem_rdata = imem_q;
`else
	wire [31:0] imem_rdata = imem_img[imem_addr[4:2]*32 +: 32];
`endif
`else
	(* keep *) `rvformal_rand_reg [31:0] imem_rdata;
`endif
	(* keep *) `rvformal_rand_reg        dmem_ready;
	(* keep *) `rvformal_rand_reg [31:0] dmem_rdata;
	(* keep *) `rvformal_rand_reg        ext_irq;
	(* keep *) `rvformal_rand_reg        timer_irq;

	(* keep *) wire        imem_rd;
	(* keep *) wire [31:0] dmem_addr;
	(* keep *) wire        dmem_rd, dmem_wr, dmem_sign_ext, dmem_hold;
	(* keep *) wire [1:0]  dmem_width;
	(* keep *) wire [31:0] dmem_wdata;
	(* keep *) wire        icache_invalidate;

	brv32p_core uut (
		.clk               (clock),
		.rst_n             (!reset),
		.imem_addr         (imem_addr),
		.imem_rd           (imem_rd),
		.imem_rdata        (imem_rdata),
		.imem_ready        (imem_ready),
		.dmem_addr         (dmem_addr),
		.dmem_rd           (dmem_rd),
		.dmem_wr           (dmem_wr),
		.dmem_width        (dmem_width),
		.dmem_sign_ext     (dmem_sign_ext),
		.dmem_wdata        (dmem_wdata),
		.dmem_rdata        (dmem_rdata),
		.dmem_ready        (dmem_ready),
		.dmem_hold         (dmem_hold),
		.ext_irq           (ext_irq),
		.timer_irq         (timer_irq),
		.icache_invalidate (icache_invalidate),
		.retire_valid      (), .retire_pc (), .retire_insn (), .retire_rd_we (),
		.retire_rd_addr    (), .retire_rd_wdata (), .retire_mem_we (),
		.retire_mem_addr   (), .retire_mem_wdata (), .retire_mem_width (),
		`RVFI_CONN
	);

	// The D-cache returns the loaded value aligned to bit 0 and extended per
	// width/sign (rtl/cache/dcache.v); the core uses it as it comes. Assume the
	// memory side does that, so that rvfi_mem_rdata (the low bytes) and rd_wdata
	// agree. The cache's own behaviour is the subject of the SVA proofs.
	always @* if (dmem_rd && dmem_ready) begin
		case (dmem_width)
			2'd0: assume (dmem_rdata[31:8]  == {24{dmem_sign_ext && dmem_rdata[7]}});
			2'd1: assume (dmem_rdata[31:16] == {16{dmem_sign_ext && dmem_rdata[15]}});
			default: ;
		endcase
	end

`ifdef BRV32P_FAIRNESS
	// Bounded-latency memory system: the core is never held by the memory ports
	// (instruction fetch not ready, or a data access not ready) for more than
	// BRV32P_MAXWAIT cycles in a row (3 in the full run, 1 in the CI subset). Bounding each port alone is not enough: the two
	// ready signals could alternate and never coincide, which the caches do not
	// do (a cache holds its result while the request stays). It is an assumption
	// about the caches, and the liveness result holds only under it.
	reg [1:0] mwait = 0;
	wire mstall = (imem_rd && !imem_ready) || ((dmem_rd || dmem_wr) && !dmem_ready);
	always @(posedge clock) begin
		mwait <= mstall ? mwait + 1 : 0;
		assume (mwait != `BRV32P_MAXWAIT);
	end
`endif
endmodule
