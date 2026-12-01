// ============================================================================
// brv32p_soc.v — BRV32P SoC Top-Level
// ============================================================================

`include "brv32p_cache.vh"

module brv32p_soc #(
  parameter MEM_DEPTH  = 8192,
  parameter IC_SETS    = `IC_SETS_DEFAULT,    // I-cache: 2 ways x 16-byte lines x IC_SETS
  parameter DC_SETS    = `DC_SETS_DEFAULT,
  parameter INIT_FILE  = "firmware.hex",
  parameter [31:0] RESET_PC = 32'h0000_0000,  // every non-peripheral address aliases the SRAM
  parameter [15:0] UART_CLK_DIV = 16'd867,    // UART bit period - 1 in clock cycles (the board build runs at 50 MHz)
  parameter [255:0] FUSE_HASH = 256'd0,       // secure-boot reference digest (fpga/secboot, doc/secure_boot.md)
  parameter         SECBOOT_GATE = 1'b0,      // 1: instruction fetches outside the boot ROM wait for STATUS == BOOTED
  parameter [31:0]  ROM_BASE  = 32'h8000_0000,
  parameter [31:0]  ROM_LIMIT = 32'h8000_4000
)(
  input  wire        clk,
  input  wire        rst_n,
  // GPIO
  input  wire [31:0] gpio_in,
  output wire [31:0] gpio_out,
  // UART
  input  wire        uart_rx,
  output wire        uart_tx,
  // Dashboard text registers (0x2000_0400): the program name, written by software
  output wire [7:0]  dash_addr,
  output wire        dash_wr,
  output wire [31:0] dash_wdata,
  // The core's performance counters, for the board's hardware dashboard
  output wire [479:0] perf_cnt,
  // Secure-boot status from the fuse block: 0 running, 1 booted, 2 refused (red LED)
  output wire [1:0]  boot_status,
  // Extension peripheral bus (bridge slots 5-7, 0x2000_0500..0x2000_07FF), for the board's own blocks (STFT demo)
  output wire [2:0]  x_slot,
  output wire [7:0]  x_addr,
  output wire        x_rd, x_wr,
  output wire [31:0] x_wdata,
  input  wire [31:0] x_rdata,
  // Test harness (bridge slot 8, 0x2000_0800; doc/test_harness.md). h_rdata is tied low in the builds without it.
  output wire [7:0]  h_addr,
  output wire        h_rd, h_wr,
  output wire [31:0] h_wdata,
  input  wire [31:0] h_rdata
);

  // ── Core <-> Cache signals ─────────────────────────────────────────────
  wire [31:0] core_imem_addr, core_imem_rdata;
  wire        core_imem_rd, core_imem_ready;

  wire [31:0] core_dmem_addr, core_dmem_wdata, core_dmem_rdata;
  wire        core_dmem_rd, core_dmem_wr, core_dmem_ready, core_dmem_hold;
  wire [1:0]  core_dmem_width;
  wire        core_dmem_sign_ext;

  // ── Cache <-> Interconnect signals ─────────────────────────────────────
  wire [31:0] ic_mem_addr, ic_mem_rdata;
  wire        ic_mem_rd, ic_mem_valid;

  wire [31:0] dc_mem_addr, dc_mem_rdata, dc_mem_wdata;
  wire        dc_mem_rd, dc_mem_wr, dc_mem_valid;
  wire [3:0]  dc_mem_wstrb;
  wire        dc_mem_wr_done;

  // ── Interconnect <-> Slave signals ─────────────────────────────────────
  wire [31:0] s0_araddr, s0_rdata, s0_awaddr, s0_wdata;
  wire        s0_arvalid, s0_arready, s0_rvalid, s0_rready;
  wire        s0_awvalid, s0_awready, s0_wvalid, s0_wready;
  wire [3:0]  s0_wstrb;
  wire        s0_bvalid, s0_bready;

  wire [31:0] s1_araddr, s1_rdata, s1_awaddr, s1_wdata;
  wire        s1_arvalid, s1_arready, s1_rvalid, s1_rready;
  wire        s1_awvalid, s1_awready, s1_wvalid, s1_wready;
  wire [3:0]  s1_wstrb;
  wire        s1_bvalid, s1_bready;

  // ── Peripheral bridge <-> Peripherals ──────────────────────────────────
  wire [7:0]  gpio_addr, uart_addr, timer_addr;
  wire        gpio_rd, gpio_wr, uart_rd, uart_wr, timer_rd, timer_wr;
  wire [31:0] gpio_wdata_b, gpio_rdata_b;
  wire [31:0] uart_wdata_b, uart_rdata_b;
  wire [31:0] timer_wdata_b, timer_rdata_b;
  wire        sec_booted, ic_mem_rd_g, ic_blocked;
  wire [7:0]  sec_addr;
  wire        sec_rd, sec_wr;
  wire [31:0] sec_wdata_b, sec_rdata_b;
  wire        gpio_irq, uart_irq, timer_irq;
  wire        icache_invalidate;

  // ══════════════════════════════════════════════════════════════════════
  // CPU Core
  // ══════════════════════════════════════════════════════════════════════
  brv32p_core #(
    .RESET_PC (RESET_PC)
  ) u_core (
    .clk           (clk),
    .rst_n         (rst_n),
    .imem_addr     (core_imem_addr),
    .imem_rd       (core_imem_rd),
    .imem_rdata    (core_imem_rdata),
    .imem_ready    (core_imem_ready),
    .dmem_addr     (core_dmem_addr),
    .dmem_rd       (core_dmem_rd),
    .dmem_wr       (core_dmem_wr),
    .dmem_width    (core_dmem_width),
    .dmem_sign_ext (core_dmem_sign_ext),
    .dmem_wdata    (core_dmem_wdata),
    .dmem_rdata    (core_dmem_rdata),
    .dmem_ready    (core_dmem_ready),
    .dmem_hold     (core_dmem_hold),
    .ext_irq       (gpio_irq | uart_irq),
    .timer_irq     (timer_irq),
    .icache_invalidate (icache_invalidate),
    .perf_cnt      (perf_cnt)
  );

  // ══════════════════════════════════════════════════════════════════════
  // I-Cache
  // ══════════════════════════════════════════════════════════════════════
  icache #(.SETS(IC_SETS)) u_icache (
    .clk       (clk),
    .rst_n     (rst_n),
    .addr_next (core_imem_addr),
    .rd_en     (core_imem_rd),
    .invalidate(icache_invalidate),
    .rdata     (core_imem_rdata),
    .ready     (core_imem_ready),
    .mem_addr  (ic_mem_addr),
    .mem_rd    (ic_mem_rd),
    .mem_rdata (ic_mem_rdata),
    .mem_valid (ic_mem_valid)
  );

  // ══════════════════════════════════════════════════════════════════════
  // D-Cache
  // ══════════════════════════════════════════════════════════════════════
  dcache #(.SETS(DC_SETS)) u_dcache (
    .clk       (clk),
    .rst_n     (rst_n),
    .addr      (core_dmem_addr),
    .rd_en     (core_dmem_rd),
    .wr_en     (core_dmem_wr),
    .width     (core_dmem_width),
    .sign_ext  (core_dmem_sign_ext),
    .wdata     (core_dmem_wdata),
    .rdata     (core_dmem_rdata),
    .ready     (core_dmem_ready),
    .hold      (core_dmem_hold),
    .mem_addr  (dc_mem_addr),
    .mem_rd    (dc_mem_rd),
    .mem_wr    (dc_mem_wr),
    .mem_wdata (dc_mem_wdata),
    .mem_wstrb (dc_mem_wstrb),
    .mem_rdata (dc_mem_rdata),
    .mem_valid (dc_mem_valid),
    .mem_wr_done(dc_mem_wr_done)
  );

  // ══════════════════════════════════════════════════════════════════════
  // AXI Interconnect
  // ══════════════════════════════════════════════════════════════════════
  axi_interconnect u_axi (
    .clk       (clk),
    .rst_n     (rst_n),
    .m0_araddr (ic_mem_addr),
    .m0_arvalid(ic_mem_rd_g),
    .m0_arready(),
    .m0_rdata  (ic_mem_rdata),
    .m0_rvalid (ic_mem_valid),
    .m0_rready (1'b1),
    .m1_araddr (dc_mem_addr),
    .m1_arvalid(dc_mem_rd),
    .m1_arready(),
    .m1_rdata  (dc_mem_rdata),
    .m1_rvalid (dc_mem_valid),
    .m1_rready (1'b1),
    .m1_awaddr (dc_mem_addr),
    .m1_awvalid(dc_mem_wr),
    .m1_awready(),
    .m1_wdata  (dc_mem_wdata),
    .m1_wstrb  (dc_mem_wstrb),
    .m1_wvalid (dc_mem_wr),
    .m1_wready (),
    .m1_bvalid (),
    .m1_bready (1'b1),
    .m1_wr_done(dc_mem_wr_done),
    .s0_araddr (s0_araddr), .s0_arvalid(s0_arvalid), .s0_arready(s0_arready),
    .s0_rdata  (s0_rdata),  .s0_rvalid (s0_rvalid),  .s0_rready (s0_rready),
    .s0_awaddr (s0_awaddr), .s0_awvalid(s0_awvalid), .s0_awready(s0_awready),
    .s0_wdata  (s0_wdata),  .s0_wstrb  (s0_wstrb),   .s0_wvalid (s0_wvalid),
    .s0_wready (s0_wready), .s0_bvalid (s0_bvalid),  .s0_bready (s0_bready),
    .s1_araddr (s1_araddr), .s1_arvalid(s1_arvalid), .s1_arready(s1_arready),
    .s1_rdata  (s1_rdata),  .s1_rvalid (s1_rvalid),  .s1_rready (s1_rready),
    .s1_awaddr (s1_awaddr), .s1_awvalid(s1_awvalid), .s1_awready(s1_awready),
    .s1_wdata  (s1_wdata),  .s1_wstrb  (s1_wstrb),   .s1_wvalid (s1_wvalid),
    .s1_wready (s1_wready), .s1_bvalid (s1_bvalid),  .s1_bready (s1_bready)
  );

  // ══════════════════════════════════════════════════════════════════════
  // Unified SRAM (Slave 0)
  // ══════════════════════════════════════════════════════════════════════
  axi_sram #(
    .DEPTH     (MEM_DEPTH),
    .INIT_FILE (INIT_FILE)
  ) u_sram (
    .clk     (clk),     .rst_n   (rst_n),
    .araddr  (s0_araddr), .arvalid(s0_arvalid), .arready(s0_arready),
    .rdata   (s0_rdata),  .rvalid (s0_rvalid),  .rready (s0_rready),
    .awaddr  (s0_awaddr), .awvalid(s0_awvalid), .awready(s0_awready),
    .wdata   (s0_wdata),  .wstrb  (s0_wstrb),   .wvalid (s0_wvalid),
    .wready  (s0_wready), .bvalid (s0_bvalid),  .bready (s0_bready)
  );

  // ══════════════════════════════════════════════════════════════════════
  // Peripheral Bridge (Slave 1)
  // ══════════════════════════════════════════════════════════════════════
  axi_periph_bridge u_pbridge (
    .clk     (clk),      .rst_n    (rst_n),
    .araddr  (s1_araddr), .arvalid (s1_arvalid), .arready(s1_arready),
    .rdata   (s1_rdata),  .rvalid  (s1_rvalid),  .rready (s1_rready),
    .awaddr  (s1_awaddr), .awvalid (s1_awvalid), .awready(s1_awready),
    .wdata   (s1_wdata),  .wstrb   (s1_wstrb),   .wvalid (s1_wvalid),
    .wready  (s1_wready), .bvalid  (s1_bvalid),  .bready (s1_bready),
    .gpio_addr(gpio_addr), .gpio_rd(gpio_rd), .gpio_wr(gpio_wr),
    .gpio_wdata(gpio_wdata_b), .gpio_rdata(gpio_rdata_b),
    .uart_addr(uart_addr), .uart_rd(uart_rd), .uart_wr(uart_wr),
    .uart_wdata(uart_wdata_b), .uart_rdata(uart_rdata_b),
    .timer_addr(timer_addr), .timer_rd(timer_rd), .timer_wr(timer_wr),
    .timer_wdata(timer_wdata_b), .timer_rdata(timer_rdata_b),
    .dash_addr(dash_addr), .dash_wr(dash_wr), .dash_wdata(dash_wdata),
    .x_slot(x_slot), .x_addr(x_addr), .x_rd(x_rd), .x_wr(x_wr), .x_wdata(x_wdata), .x_rdata(x_rdata),
    .h_addr(h_addr), .h_rd(h_rd), .h_wr(h_wr), .h_wdata(h_wdata), .h_rdata(h_rdata),
    .sec_addr(sec_addr), .sec_rd(sec_rd), .sec_wr(sec_wr),
    .sec_wdata(sec_wdata_b), .sec_rdata(sec_rdata_b)
  );

  // ══════════════════════════════════════════════════════════════════════
  // Peripherals
  // ══════════════════════════════════════════════════════════════════════
  gpio u_gpio (
    .clk(clk), .rst_n(rst_n), .addr(gpio_addr), .wr_en(gpio_wr), .rd_en(gpio_rd),
    .wdata(gpio_wdata_b), .rdata(gpio_rdata_b), .gpio_in(gpio_in), .gpio_out(gpio_out),
    .irq(gpio_irq)
  );

  uart #(.CLK_DIV_RESET(UART_CLK_DIV)) u_uart (
    .clk(clk), .rst_n(rst_n), .addr(uart_addr), .wr_en(uart_wr), .rd_en(uart_rd),
    .wdata(uart_wdata_b), .rdata(uart_rdata_b), .uart_tx(uart_tx), .uart_rx(uart_rx),
    .irq(uart_irq)
  );

  timer u_timer (
    .clk(clk), .rst_n(rst_n), .addr(timer_addr), .wr_en(timer_wr), .rd_en(timer_rd),
    .wdata(timer_wdata_b), .rdata(timer_rdata_b), .irq(timer_irq)
  );

  // Secure boot: with SECBOOT_GATE the I-cache's memory requests outside the ROM wait for the fuse block's BOOTED
  generate if (SECBOOT_GATE) begin : g_gate
    secboot_gate #(.ROM_BASE(ROM_BASE), .ROM_LIMIT(ROM_LIMIT)) u_gate (
      .ic_addr(ic_mem_addr), .ic_rd(ic_mem_rd), .booted(sec_booted), .rd_out(ic_mem_rd_g), .blocked(ic_blocked));
  end else begin : g_nogate
    assign ic_mem_rd_g = ic_mem_rd;
    assign ic_blocked  = 1'b0;
  end endgenerate

  secboot_fuse #(.HASH_INIT(FUSE_HASH)) u_fuse (
    .clk(clk), .rst_n(rst_n), .addr(sec_addr), .wr_en(sec_wr), .rd_en(sec_rd),
    .wdata(sec_wdata_b), .rdata(sec_rdata_b), .status(boot_status), .locked(), .booted(sec_booted), .hash_out(), .cand_out()
  );

endmodule
