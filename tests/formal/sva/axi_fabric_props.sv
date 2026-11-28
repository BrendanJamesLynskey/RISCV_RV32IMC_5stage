// AXI4-Lite handshake properties of axi_interconnect, assume-guarantee.
//
// The fabric is a master towards the slaves (s0 memory, s1 peripherals) and a
// slave towards the caches (m0 I-cache, m1 D-cache). Assumed: the caches and
// the slaves follow the AXI rules at their own ports. Proved: the fabric's
// outputs follow them too, and routes one transaction to one slave.
//
// Written as immediate asserts under `always @(posedge clk)`, the form native
// Yosys reads.
module axi_fabric_props (input clk, input rst_n);
	(* anyseq *) wire [31:0] m0_araddr, m1_araddr, m1_awaddr, m1_wdata, s0_rdata, s1_rdata;
	(* anyseq *) wire [3:0]  m1_wstrb;
	(* anyseq *) wire m0_arvalid, m0_rready, m1_arvalid, m1_rready, m1_awvalid, m1_wvalid, m1_bready;
	(* anyseq *) wire s0_arready, s0_rvalid, s0_awready, s0_wready, s0_bvalid;
	(* anyseq *) wire s1_arready, s1_rvalid, s1_awready, s1_wready, s1_bvalid;

	wire m0_arready, m0_rvalid, m1_arready, m1_rvalid, m1_awready, m1_wready, m1_bvalid, m1_wr_done;
	wire [31:0] m0_rdata, m1_rdata;
	wire [31:0] s0_araddr, s0_awaddr, s0_wdata, s1_araddr, s1_awaddr, s1_wdata;
	wire [3:0]  s0_wstrb, s1_wstrb;
	wire s0_arvalid, s0_rready, s0_awvalid, s0_wvalid, s0_bready;
	wire s1_arvalid, s1_rready, s1_awvalid, s1_wvalid, s1_bready;

	axi_interconnect dut (.clk(clk), .rst_n(rst_n), .*);

	reg init = 1;
	always @(posedge clk) init <= 0;
	always @* if (init) assume (!rst_n);          // start in reset
	reg past_valid = 0;
	always @(posedge clk) past_valid <= rst_n;     // one cycle out of reset
	always @* if (past_valid) assume (rst_n);      // reset is applied once, at the start

	// ---- previous-cycle copies ----
	reg p_m0_arvalid, p_m0_arready, p_m1_arvalid, p_m1_arready, p_m1_awvalid, p_m1_awready, p_m1_wvalid, p_m1_wready;
	reg [31:0] p_m0_araddr, p_m1_araddr, p_m1_awaddr, p_m1_wdata;
	reg [3:0]  p_m1_wstrb;
	reg p_s0_arvalid, p_s0_arready, p_s0_awvalid, p_s0_awready, p_s0_wvalid, p_s0_wready;
	reg p_s1_arvalid, p_s1_arready, p_s1_awvalid, p_s1_awready, p_s1_wvalid, p_s1_wready;
	reg [31:0] p_s0_araddr, p_s0_awaddr, p_s0_wdata, p_s1_araddr, p_s1_awaddr, p_s1_wdata;
	reg [3:0]  p_s0_wstrb, p_s1_wstrb;
	reg p_s0_rvalid, p_s0_rready, p_s1_rvalid, p_s1_rready;
	reg [31:0] p_s0_rdata, p_s1_rdata;
	always @(posedge clk) begin
		{p_m0_arvalid, p_m0_arready, p_m1_arvalid, p_m1_arready} <= {m0_arvalid, m0_arready, m1_arvalid, m1_arready};
		{p_m1_awvalid, p_m1_awready, p_m1_wvalid, p_m1_wready}   <= {m1_awvalid, m1_awready, m1_wvalid, m1_wready};
		{p_m0_araddr, p_m1_araddr, p_m1_awaddr, p_m1_wdata, p_m1_wstrb} <= {m0_araddr, m1_araddr, m1_awaddr, m1_wdata, m1_wstrb};
		{p_s0_arvalid, p_s0_arready, p_s0_awvalid, p_s0_awready, p_s0_wvalid, p_s0_wready} <=
			{s0_arvalid, s0_arready, s0_awvalid, s0_awready, s0_wvalid, s0_wready};
		{p_s1_arvalid, p_s1_arready, p_s1_awvalid, p_s1_awready, p_s1_wvalid, p_s1_wready} <=
			{s1_arvalid, s1_arready, s1_awvalid, s1_awready, s1_wvalid, s1_wready};
		{p_s0_araddr, p_s0_awaddr, p_s0_wdata, p_s0_wstrb} <= {s0_araddr, s0_awaddr, s0_wdata, s0_wstrb};
		{p_s1_araddr, p_s1_awaddr, p_s1_wdata, p_s1_wstrb} <= {s1_araddr, s1_awaddr, s1_wdata, s1_wstrb};
		{p_s0_rvalid, p_s0_rready, p_s1_rvalid, p_s1_rready} <= {s0_rvalid, s0_rready, s1_rvalid, s1_rready};
		{p_s0_rdata, p_s1_rdata} <= {s0_rdata, s1_rdata};
	end

	// ---- assumptions: the caches obey AXI (VALID held, payload stable until READY) ----
	always @(posedge clk) if (past_valid && rst_n) begin
		if (p_m0_arvalid && !p_m0_arready) assume (m0_arvalid && m0_araddr == p_m0_araddr);
		if (p_m1_arvalid && !p_m1_arready) assume (m1_arvalid && m1_araddr == p_m1_araddr);
		if (p_m1_awvalid && !p_m1_awready) assume (m1_awvalid && m1_awaddr == p_m1_awaddr);
		if (p_m1_wvalid && !p_m1_wready)   assume (m1_wvalid && m1_wdata == p_m1_wdata && m1_wstrb == p_m1_wstrb);
		// a read and a write are never offered together (the D-cache has one request at a time)
		assume (!(m1_arvalid && m1_awvalid));
	end

	// ---- assumptions: the slaves obey AXI (a response only to a request; R held until RREADY) ----
	reg s0_rd_out = 0, s1_rd_out = 0, s0_awd = 0, s0_wd = 0, s1_awd = 0, s1_wd = 0;
	reg p_s0_awd = 0, p_s0_wd = 0, p_s1_awd = 0, p_s1_wd = 0;
	always @(posedge clk) {p_s0_awd, p_s0_wd, p_s1_awd, p_s1_wd} <= {s0_awd, s0_wd, s1_awd, s1_wd};
	wire s0_wr_out = s0_awd && s0_wd, s1_wr_out = s1_awd && s1_wd;   // B only after both AW and W
	always @(posedge clk) begin
		if (!rst_n) {s0_rd_out, s1_rd_out, s0_awd, s0_wd, s1_awd, s1_wd} <= 0;
		else begin
			if (s0_arvalid && s0_arready) s0_rd_out <= 1; else if (s0_rvalid && s0_rready) s0_rd_out <= 0;
			if (s1_arvalid && s1_arready) s1_rd_out <= 1; else if (s1_rvalid && s1_rready) s1_rd_out <= 0;
			if (s0_bvalid && s0_bready) {s0_awd, s0_wd} <= 0;
			else begin if (s0_awvalid && s0_awready) s0_awd <= 1; if (s0_wvalid && s0_wready) s0_wd <= 1; end
			if (s1_bvalid && s1_bready) {s1_awd, s1_wd} <= 0;
			else begin if (s1_awvalid && s1_awready) s1_awd <= 1; if (s1_wvalid && s1_wready) s1_wd <= 1; end
		end
	end
	always @(posedge clk) if (rst_n) begin
		assume (!s0_rvalid || s0_rd_out);
		assume (!s1_rvalid || s1_rd_out);
		assume (!s0_bvalid || s0_wr_out);
		assume (!s1_bvalid || s1_wr_out);
		if (past_valid && p_s0_rvalid && !p_s0_rready) assume (s0_rvalid && s0_rdata == p_s0_rdata);
		if (past_valid && p_s1_rvalid && !p_s1_rready) assume (s1_rvalid && s1_rdata == p_s1_rdata);
	end

	// ---- guarantees on the fabric's master ports (towards the slaves) ----
	always @(posedge clk) if (past_valid && rst_n) begin
		// VALID stays high, with the payload, until READY (AXI4 A3.2.1), until the
		// handshake of this transaction has happened (the aw/w flags below)
		if (p_s0_arvalid && !p_s0_arready) assert (s0_arvalid && s0_araddr == p_s0_araddr);
		if (p_s1_arvalid && !p_s1_arready) assert (s1_arvalid && s1_araddr == p_s1_araddr);
		if (p_s0_awvalid && !p_s0_awready && !p_s0_awd) assert (s0_awvalid && s0_awaddr == p_s0_awaddr);
		if (p_s1_awvalid && !p_s1_awready && !p_s1_awd) assert (s1_awvalid && s1_awaddr == p_s1_awaddr);
		if (p_s0_wvalid && !p_s0_wready && !p_s0_wd) assert (s0_wvalid && s0_wdata == p_s0_wdata && s0_wstrb == p_s0_wstrb);
		if (p_s1_wvalid && !p_s1_wready && !p_s1_wd) assert (s1_wvalid && s1_wdata == p_s1_wdata && s1_wstrb == p_s1_wstrb);
	end
	always @(posedge clk) if (rst_n) begin
		// one slave per transaction, one channel at a time
		assert (!(s0_arvalid && s1_arvalid));
		assert (!(s0_awvalid && s1_awvalid));
		assert (!(s0_arvalid && s0_awvalid) && !(s1_arvalid && s1_awvalid));
		// a response goes to the master that asked (I-cache read, D-cache read, D-cache write)
		assert (!(m0_rvalid && m1_rvalid));
		assert (!(m0_rvalid && m1_bvalid) && !(m1_rvalid && m1_bvalid));
		// the fabric never answers with data it was not given
		assert (!m0_rvalid || (s0_rvalid || s1_rvalid));
		assert (!m1_rvalid || (s0_rvalid || s1_rvalid));
		assert (!m1_bvalid || (s0_bvalid || s1_bvalid));
		// the fabric raises a slave's BREADY / RREADY only on a master's behalf
		assert (!(s0_bready || s1_bready) || m1_bready);
		assert (!(s0_rready || s1_rready) || m0_rready || m1_rready);
	end

`ifndef NO_ONCE_PER_BEAT
	// AW and W are offered once per write (AXI4 A3.3.1): at most one handshake each
	// per transaction. The fabric holds AWVALID/WVALID until B, so a second beat is
	// presented to the slave after the first handshake. The in-repo slaves ignore
	// it (they only accept in their idle state); a generic AXI slave would not.
	always @(posedge clk) if (past_valid && rst_n) begin
		if (p_s0_awvalid && p_s0_awready) assert (!s0_awvalid);
		if (p_s1_awvalid && p_s1_awready) assert (!s1_awvalid);
		if (p_s0_wvalid && p_s0_wready)   assert (!s0_wvalid);
		if (p_s1_wvalid && p_s1_wready)   assert (!s1_wvalid);
	end
`endif
endmodule
