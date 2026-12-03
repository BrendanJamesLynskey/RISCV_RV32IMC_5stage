// Zkr entropy source and the seed CSR's access rules (rtl/periph/zkr_entropy.v, zkr_health.v, rtl/core/csr.v,
// rtl/core/decoder.v). The raw source is completely free (BRV32P_ENTROPY_FORMAL: anyseq bit and valid), the
// CSR access is free, the instruction word is free. Proved with k-induction + PDR (all depths):
//   E1  DEAD is sticky: once the seed value is DEAD it stays DEAD until reset
//   E2  the entropy bits (15:0) are nonzero only in ES16, reserved bits 29:16 are always 0
//   E3  ES16 is never shown before BIST has finished, and an ES16 value that is read is gone: the next value
//       is not ES16 (WAIT, or DEAD)
//   E4  a health failure (RCT or APT) leads to DEAD, the same or next cycle, and it is held
//   A1  a seed access that does not write (CSRRS/CSRRC with rs1 = x0, CSRRSI/CSRRCI with immediate 0) decodes
//       as an illegal instruction with no CSR access and no register write
//   A2  every seed access that writes (CSRRW, CSRRWI, CSRRS/CSRRC with rs1 != x0, nonzero immediates) is not illegal
//   A3  the CSR file reads seed_val at 0x015 and asserts seed_rd exactly on a CSR access to 0x015 (the only
//       side effect of a seed access; the write value is not used by the source at all: no port carries it)
// Not covered: whether the source has entropy (physical), mseccfg (not implemented: M-mode only core).
module zkr_props (input clk, input rst_n);
	// ---- the source and health tests
	(* anyseq *) wire rd_in;
	wire [31:0] seed;
	wire hfail, bdone;
	zkr_entropy dut (.clk(clk), .rst_n(rst_n), .seed_rd(rd_in), .seed_val(seed), .health_fail(hfail), .bist_done_o(bdone));

	reg init = 1; always @(posedge clk) init <= 0;
	always @* if (init) assume (!rst_n);
	reg past_valid = 0; always @(posedge clk) past_valid <= rst_n;
	always @* if (past_valid) assume (rst_n);

	wire [1:0] opst = seed[31:30];

	// E2
	always @* if (past_valid) begin
		assert (seed[29:16] == 14'd0);
		if (opst != 2'b10) assert (seed[15:0] == 16'd0);
	end
	// E1, E3 (E3b: the ES16 value read is consumed)
	always @(posedge clk) if (past_valid && $past(rst_n)) begin
		if ($past(opst) == 2'b11) assert (opst == 2'b11);
		if ($past(opst) == 2'b10 && $past(rd_in)) assert (opst != 2'b10);
	end
	// E3a: ES16 needs BIST done
	always @* if (past_valid && opst == 2'b10) assert (bdone);
	// E4: a health failure leads to DEAD, one cycle later at most, and the failure flag is held
	always @(posedge clk) if (past_valid && $past(rst_n)) begin
		if ($past(hfail)) assert (opst == 2'b11);
		if ($past(hfail)) assert (hfail);
	end

	// ---- the decoder: access rules
	(* anyseq *) wire [31:0] instr;
	wire [4:0] rs1, rs2, rd; wire [31:0] imm; wire [43:0] ctrl;
	decoder dec (.instr(instr), .rs1_addr(rs1), .rs2_addr(rs2), .rd_addr(rd), .imm(imm), .ctrl(ctrl));
	wire is_seed_csr = instr[6:0] == 7'b1110011 && instr[14:12] != 3'b000 && instr[14:12] != 3'b100 && instr[31:20] == 12'h015;   // funct3 = 100 is reserved: illegal for every address
	wire read_only   = instr[13] && instr[19:15] == 5'd0;      // CSRRS/CSRRC(I) with rs1 / uimm = 0
	always @* begin
		if (is_seed_csr && read_only) begin
			assert (ctrl[0]);                       // CTRL_ILLEGAL
			assert (!ctrl[20]);                     // no CSR access (CTRL_CSR_EN)
			assert (!ctrl[29]);                     // no register write (CTRL_REG_WR)
		end
		if (is_seed_csr && !read_only) begin
			assert (!ctrl[0]);
			assert (ctrl[20]);
		end
	end

	// ---- the CSR file: read path and the one side effect
	(* anyseq *) wire        csr_en;
	(* anyseq *) wire [11:0] csr_addr;
	(* anyseq *) wire [31:0] csr_wdata, sv;
	(* anyseq *) wire [2:0]  csr_op;
	wire [31:0] csr_rdata; wire [479:0] perf; wire [31:0] mtv, mepc; wire ip; wire [4:0] ic; wire sr;
	csr c (.clk(clk), .rst_n(rst_n), .csr_en(csr_en), .csr_addr(csr_addr), .csr_op(csr_op), .csr_wdata(csr_wdata),
		.csr_rdata(csr_rdata), .trap_enter(1'b0), .trap_cause(32'd0), .trap_val(32'd0), .trap_pc(32'd0),
		.mtvec_out(mtv), .mepc_out(mepc), .mret(1'b0), .ext_irq(1'b0), .timer_irq(1'b0), .instr_retired(1'b0),
		.perf_cnt(perf), .seed_val(sv), .seed_rd(sr), .hpm_ev(15'd0), .irq_pending(ip), .irq_code(ic));
	always @* begin
		assert (sr == (csr_en && csr_addr == 12'h015));
		if (csr_addr == 12'h015) assert (csr_rdata == sv);
	end
endmodule
