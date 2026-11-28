// One write through rtl/bus/axi_interconnect.v into a plain AXI4-Lite slave that is always
// ready on AW and W and answers with B three cycles after it first accepts an address.
// The testbench counts what the slave sees. site/bugs.py runs it on the fabric as it was
// before the fix (git show cb56933^) and on the current one, and writes site/data/bug_axi.json.
`timescale 1ns/1ps
module tb;
  reg clk = 0, rst_n = 0;
  always #5 clk = ~clk;
  reg m_awvalid = 0, m_wvalid = 0;
  wire m_awready, m_wready, m_bvalid, wr_done;
  wire s_awvalid, s_wvalid, s_bready;
  reg  s_bvalid = 0;
  reg [2:0] bcnt = 0;
  integer cyc = 0, aw_beats = 0, w_beats = 0, started = 0;

  axi_interconnect dut (
    .clk(clk), .rst_n(rst_n),
    .m0_araddr(32'b0), .m0_arvalid(1'b0), .m0_arready(), .m0_rdata(), .m0_rvalid(), .m0_rready(1'b1),
    .m1_araddr(32'b0), .m1_arvalid(1'b0), .m1_arready(), .m1_rdata(), .m1_rvalid(), .m1_rready(1'b1),
    .m1_awaddr(32'h8000_0100), .m1_awvalid(m_awvalid), .m1_awready(m_awready),
    .m1_wdata(32'hdead_beef), .m1_wstrb(4'hf), .m1_wvalid(m_wvalid), .m1_wready(m_wready),
    .m1_bvalid(m_bvalid), .m1_bready(1'b1), .m1_wr_done(wr_done),
    .s0_araddr(), .s0_arvalid(), .s0_arready(1'b1), .s0_rdata(32'b0), .s0_rvalid(1'b0), .s0_rready(),
    .s0_awaddr(), .s0_awvalid(s_awvalid), .s0_awready(1'b1),
    .s0_wdata(), .s0_wstrb(), .s0_wvalid(s_wvalid), .s0_wready(1'b1),
    .s0_bvalid(s_bvalid), .s0_bready(s_bready),
    .s1_araddr(), .s1_arvalid(), .s1_arready(1'b1), .s1_rdata(32'b0), .s1_rvalid(1'b0), .s1_rready(),
    .s1_awaddr(), .s1_awvalid(), .s1_awready(1'b1),
    .s1_wdata(), .s1_wstrb(), .s1_wvalid(), .s1_wready(1'b1),
    .s1_bvalid(1'b0), .s1_bready());

  integer fd;
  initial begin
    fd = $fopen("trace.txt", "w");
    $fwrite(fd, "# cycle m_awvalid m_awready s_awvalid s_wvalid s_bvalid aw_beats w_beats\n");
    #22 rst_n = 1;
    @(posedge clk); #1; m_awvalid = 1; m_wvalid = 1;
  end
  always @(posedge clk) begin
    cyc <= cyc + 1;
    if (m_awvalid && m_awready && m_wvalid && m_wready) begin m_awvalid <= 0; m_wvalid <= 0; end
    if (s_awvalid) aw_beats <= aw_beats + 1;
    if (s_wvalid)  w_beats  <= w_beats + 1;
    if (s_awvalid && !started) started <= 1;
    if (started && bcnt < 3 && !s_bvalid) bcnt <= bcnt + 1;
    if (bcnt == 3) s_bvalid <= 1;
    if (s_bvalid && s_bready) begin s_bvalid <= 0; bcnt <= 0; started <= 0; end
    if (cyc > 1) $fwrite(fd, "%0d %b %b %b %b %b %0d %0d\n", cyc, m_awvalid, m_awready, s_awvalid, s_wvalid, s_bvalid, aw_beats, w_beats);
    if (cyc > 14) begin $fclose(fd); $finish; end
  end
endmodule
