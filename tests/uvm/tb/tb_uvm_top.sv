// ============================================================================
// tb_uvm_top.sv - UVM top: the BRV32P SoC (unchanged RTL, memory model replaced), clock, reset, interfaces
// ============================================================================
// Build: tests/uvm/run_uvm.sh. The RTL is compiled with -d RISCV_FORMAL so that the core has its RVFI port; the
// SoC leaves the port unconnected, so the interface reads it by hierarchical reference.
`timescale 1ns / 1ps
module tb_uvm_top;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import brv32p_uvm_pkg::*;

  logic clk = 1'b0;
  logic rst_n = 1'b0;
  always #5 clk = ~clk;
  initial begin
    repeat (10) @(posedge clk);
    rst_n = 1'b1;
  end

  rvfi_if rvfi (.clk(clk), .rst_n(rst_n));
  irq_if  irqi (.clk(clk), .rst_n(rst_n));
  mem_if  memi (.clk(clk));

  wire        uart_tx;
  wire [31:0] gpio_out;
  brv32p_soc #(
    .MEM_DEPTH (8192),
    .INIT_FILE (""),
    .RESET_PC  (32'h8000_0000)
  ) dut (
    .clk(clk), .rst_n(rst_n),
    .gpio_in({31'b0, irqi.ext_pin}), .gpio_out(gpio_out),
    .uart_rx(1'b1), .uart_tx(uart_tx),
    .boot_status()
  );

  // RVFI port of the core, by hierarchical reference
  assign rvfi.valid     = dut.u_core.rvfi_valid;
  assign rvfi.order     = dut.u_core.rvfi_order;
  assign rvfi.insn      = dut.u_core.rvfi_insn;
  assign rvfi.trap      = dut.u_core.rvfi_trap;
  assign rvfi.halt      = dut.u_core.rvfi_halt;
  assign rvfi.intr      = dut.u_core.rvfi_intr;
  assign rvfi.mode      = dut.u_core.rvfi_mode;
  assign rvfi.ixl       = dut.u_core.rvfi_ixl;
  assign rvfi.rs1_addr  = dut.u_core.rvfi_rs1_addr;
  assign rvfi.rs2_addr  = dut.u_core.rvfi_rs2_addr;
  assign rvfi.rs1_rdata = dut.u_core.rvfi_rs1_rdata;
  assign rvfi.rs2_rdata = dut.u_core.rvfi_rs2_rdata;
  assign rvfi.rd_addr   = dut.u_core.rvfi_rd_addr;
  assign rvfi.rd_wdata  = dut.u_core.rvfi_rd_wdata;
  assign rvfi.pc_rdata  = dut.u_core.rvfi_pc_rdata;
  assign rvfi.pc_wdata  = dut.u_core.rvfi_pc_wdata;
  assign rvfi.mem_addr  = dut.u_core.rvfi_mem_addr;
  assign rvfi.mem_rmask = dut.u_core.rvfi_mem_rmask;
  assign rvfi.mem_wmask = dut.u_core.rvfi_mem_wmask;
  assign rvfi.mem_rdata = dut.u_core.rvfi_mem_rdata;
  assign rvfi.mem_wdata = dut.u_core.rvfi_mem_wdata;

  assign irqi.core_ext_irq   = dut.u_core.ext_irq;
  assign irqi.core_timer_irq = dut.u_core.timer_irq;
  assign irqi.mie_mtie       = dut.u_core.u_csr.mie[7];
  assign irqi.mie_meie       = dut.u_core.u_csr.mie[11];
  assign irqi.mstatus_mie    = dut.u_core.u_csr.mstatus[3];
  assign irqi.irq_take       = dut.u_core.trap_enter && !dut.u_core.exc_mem;
  assign irqi.irq_code       = dut.u_core.irq_code;

  // AXI4-Lite rules on the memory port (slave 0 of the interconnect), the same ones V1 proves for the fabric:
  // a VALID stays up until its READY, a response comes only for a request that was accepted
  wire s0_aw = dut.s0_awvalid, s0_awr = dut.s0_awready, s0_w = dut.s0_wvalid, s0_wr = dut.s0_wready;
  wire s0_ar = dut.s0_arvalid, s0_arr = dut.s0_arready, s0_rv = dut.s0_rvalid, s0_bv = dut.s0_bvalid;
  int axi_checks = 0;
  property p_hold(v, r); @(posedge clk) disable iff (!rst_n) (v && !r) |=> v; endproperty
  a_ar_hold: assert property (p_hold(s0_ar, s0_arr)) else `uvm_error("AXI_AR_HOLD", "ARVALID dropped before ARREADY")
  a_aw_hold: assert property (p_hold(s0_aw, s0_awr)) else `uvm_error("AXI_AW_HOLD", "AWVALID dropped before AWREADY")
  a_w_hold:  assert property (p_hold(s0_w, s0_wr))   else `uvm_error("AXI_W_HOLD", "WVALID dropped before WREADY")
  int rd_out = 0, wr_out = 0;      // accepted reads and writes whose response has not been taken yet
  always @(posedge clk) if (rst_n) begin
    axi_checks <= axi_checks + 1;
    rd_out <= rd_out + ((s0_ar && s0_arr) ? 1 : 0) - ((s0_rv && dut.s0_rready) ? 1 : 0);
    wr_out <= wr_out + ((s0_aw && s0_awr && s0_w && s0_wr) ? 1 : 0) - ((s0_bv && dut.s0_bready) ? 1 : 0);
    if (s0_rv && rd_out == 0) `uvm_error("AXI_R_NOREQ", "RVALID with no read outstanding")
    if (s0_bv && wr_out == 0) `uvm_error("AXI_B_NOREQ", "BVALID with no write outstanding")
  end

  initial begin
    uvm_config_db#(virtual rvfi_if)::set(null, "*", "rvfi_vif", rvfi);
    uvm_config_db#(virtual irq_if )::set(null, "*", "irq_vif",  irqi);
    uvm_config_db#(virtual mem_if )::set(null, "*", "mem_vif",  memi);
    run_test();
  end
endmodule
