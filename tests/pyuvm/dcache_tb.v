// dcache_tb.v — the D-cache on its real memory path, for the pyuvm bench (tests/pyuvm).
// The CPU side is the pins the core drives; the memory side is the AXI4-Lite fabric (rtl/bus/axi_interconnect.v)
// with its two slave ports brought out: s0 is the main memory, s1 the peripheral window (addr[31:28] == 2).
// The instruction-cache master is tied off, so every bus transaction here is the D-cache's.
module dcache_tb #(parameter SETS = 4) (
  input  wire        clk,
  input  wire        rst_n,

  // CPU side
  input  wire [31:0] addr,
  input  wire        rd_en,
  input  wire        wr_en,
  input  wire [1:0]  width,
  input  wire        sign_ext,
  input  wire [31:0] wdata,
  output wire [31:0] rdata,
  output wire        ready,
  input  wire        hold,
  output wire        dc_mem_rd_o,    // the cache's own memory-side requests, for the ordering check
  output wire        dc_mem_wr_o,

  // Slave 0: main memory
  output wire [31:0] s0_araddr, output wire s0_arvalid, input wire s0_arready,
  input  wire [31:0] s0_rdata,  input  wire s0_rvalid,  output wire s0_rready,
  output wire [31:0] s0_awaddr, output wire s0_awvalid, input wire s0_awready,
  output wire [31:0] s0_wdata,  output wire [3:0] s0_wstrb, output wire s0_wvalid, input wire s0_wready,
  input  wire        s0_bvalid, output wire s0_bready,
  // Slave 1: peripherals
  output wire [31:0] s1_araddr, output wire s1_arvalid, input wire s1_arready,
  input  wire [31:0] s1_rdata,  input  wire s1_rvalid,  output wire s1_rready,
  output wire [31:0] s1_awaddr, output wire s1_awvalid, input wire s1_awready,
  output wire [31:0] s1_wdata,  output wire [3:0] s1_wstrb, output wire s1_wvalid, input wire s1_wready,
  input  wire        s1_bvalid, output wire s1_bready
);
  wire [31:0] dc_mem_addr, dc_mem_wdata, dc_mem_rdata;
  wire [3:0]  dc_mem_wstrb;
  wire        dc_mem_rd, dc_mem_wr, dc_mem_valid, dc_mem_wr_done;

  dcache #(.SETS(SETS)) u_dcache (
    .clk(clk), .rst_n(rst_n),
    .addr(addr), .rd_en(rd_en), .wr_en(wr_en), .width(width), .sign_ext(sign_ext), .wdata(wdata),
    .rdata(rdata), .ready(ready), .hold(hold),
    .mem_addr(dc_mem_addr), .mem_rd(dc_mem_rd), .mem_wr(dc_mem_wr), .mem_wdata(dc_mem_wdata),
    .mem_wstrb(dc_mem_wstrb), .mem_rdata(dc_mem_rdata), .mem_valid(dc_mem_valid), .mem_wr_done(dc_mem_wr_done)
  );

  assign dc_mem_rd_o = dc_mem_rd;
  assign dc_mem_wr_o = dc_mem_wr;

  axi_interconnect u_axi (
    .clk(clk), .rst_n(rst_n),
    .m0_araddr(32'b0), .m0_arvalid(1'b0), .m0_arready(), .m0_rdata(), .m0_rvalid(), .m0_rready(1'b1),
    .m1_araddr(dc_mem_addr), .m1_arvalid(dc_mem_rd), .m1_arready(), .m1_rdata(dc_mem_rdata), .m1_rvalid(dc_mem_valid), .m1_rready(1'b1),
    .m1_awaddr(dc_mem_addr), .m1_awvalid(dc_mem_wr), .m1_awready(), .m1_wdata(dc_mem_wdata), .m1_wstrb(dc_mem_wstrb),
    .m1_wvalid(dc_mem_wr), .m1_wready(), .m1_bvalid(), .m1_bready(1'b1), .m1_wr_done(dc_mem_wr_done),
    .s0_araddr(s0_araddr), .s0_arvalid(s0_arvalid), .s0_arready(s0_arready), .s0_rdata(s0_rdata), .s0_rvalid(s0_rvalid), .s0_rready(s0_rready),
    .s0_awaddr(s0_awaddr), .s0_awvalid(s0_awvalid), .s0_awready(s0_awready), .s0_wdata(s0_wdata), .s0_wstrb(s0_wstrb),
    .s0_wvalid(s0_wvalid), .s0_wready(s0_wready), .s0_bvalid(s0_bvalid), .s0_bready(s0_bready),
    .s1_araddr(s1_araddr), .s1_arvalid(s1_arvalid), .s1_arready(s1_arready), .s1_rdata(s1_rdata), .s1_rvalid(s1_rvalid), .s1_rready(s1_rready),
    .s1_awaddr(s1_awaddr), .s1_awvalid(s1_awvalid), .s1_awready(s1_awready), .s1_wdata(s1_wdata), .s1_wstrb(s1_wstrb),
    .s1_wvalid(s1_wvalid), .s1_wready(s1_wready), .s1_bvalid(s1_bvalid), .s1_bready(s1_bready)
  );
endmodule
