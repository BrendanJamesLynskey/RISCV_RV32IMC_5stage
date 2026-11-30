// leak_probe.vh — the power model of doc/leakage_assessment.md: per-cycle toggle counts (Hamming distance
// between this cycle's value and the previous cycle's) of the core's registers, taken from the simulation.
// `include`d into tests/isa/tb_isa.v when built with -DLEAK_PROBE; +leak=<file> switches it on.
//
// A window is bracketed by BENCH_MARK(1) (start) and BENCH_MARK(2) (end), as they retire. In the window, one
// line per clock cycle (sampled at the falling edge, when the registers have settled):
//     pipe_data pipe_ctrl rf bus  hw_pipe hw_rf hw_bus
//   pipe_data  toggles of the data-carrying pipeline registers: EX operands (rs1_data_ex, rs2_data_ex),
//              MEM (ex_result_mem, rs1_data_mem, rs2_data_mem), WB (mem_result_wb, csr_rdata_wb, mem_wdata_wb,
//              mem_addr_wb)
//   pipe_ctrl  toggles of the instruction and address registers (pc and raw instruction in ID/EX/MEM/WB)
//   rf         the register file: the destination register's old value against the value written
//              (when a write happens), plus the toggles of the write-data wire
//   bus        the core's data port: dmem_addr, dmem_wdata, dmem_rdata
//   hw_pipe, hw_rf, hw_bus   the Hamming WEIGHT (number of ones) of the same data-carrying registers, of the
//              register-file write data (when a write happens) and of the data port's write and read data: the
//              value-dependent part of dynamic power, as against the transition-dependent part above. Two
//              columns sets so the assessment can say whether a leak is in the VALUES or in the TRANSITIONS.
// and a line "T" at the start of every window. Counts are 0..32 per word: this is a model of dynamic power,
// not of any measured supply current (no glitches, no clock tree, no memory arrays, no routing capacitance).
  integer leak_fd, ldbg_fd;
  reg [8*512-1:0] ldbg_file;   // +ldbg=<file>: also the raw values on the data port and the MEM-stage registers, per window cycle (diagnosis)
  reg [8*512-1:0] leak_file;
  reg leak_rec;
  initial begin
    leak_fd = 0; leak_rec = 0;
    if ($value$plusargs("leak=%s", leak_file)) leak_fd = $fopen(leak_file, "w");
    ldbg_fd = 0;
    if ($value$plusargs("ldbg=%s", ldbg_file)) ldbg_fd = $fopen(ldbg_file, "w");
  end

  function integer hw32(input [31:0] a);
    integer i;
    begin hw32 = 0; for (i = 0; i < 32; i = i + 1) hw32 = hw32 + a[i]; end
  endfunction

  function integer hd32(input [31:0] a, input [31:0] b);
    reg [31:0] x; integer i;
    begin x = a ^ b; hd32 = 0; for (i = 0; i < 32; i = i + 1) hd32 = hd32 + x[i]; end
  endfunction

  // markers, at retire (posedge): 1 opens the window, 2 closes it
  always @(posedge clk) if (rst_n && leak_fd != 0 && `CORE.retire_valid && `CORE.retire_insn[19:0] == 20'h02013) begin
    if (`CORE.retire_insn[31:20] == 12'd1) begin leak_rec <= 1; $fwrite(leak_fd, "T\n"); if (ldbg_fd != 0) $fwrite(ldbg_fd, "T\n"); end
    if (`CORE.retire_insn[31:20] == 12'd2) leak_rec <= 0;
  end

  reg [31:0] lp_rs1_ex, lp_rs2_ex, lp_exr_mem, lp_rs1_mem, lp_rs2_mem, lp_mr_wb, lp_csr_wb, lp_wd_wb, lp_ad_wb;
  reg [31:0] lp_pc_id, lp_raw_id, lp_pc_ex, lp_raw_ex, lp_pc_mem, lp_raw_mem, lp_pc_wb, lp_raw_wb;
  reg [31:0] lp_wrd, lp_da, lp_dw, lp_dr;
  integer lp_pd, lp_pc, lp_rf, lp_bus, lp_hp, lp_hr, lp_hb;
  reg [31:0] lp_old;
  initial begin
    lp_rs1_ex = 0; lp_rs2_ex = 0; lp_exr_mem = 0; lp_rs1_mem = 0; lp_rs2_mem = 0; lp_mr_wb = 0; lp_csr_wb = 0;
    lp_wd_wb = 0; lp_ad_wb = 0; lp_pc_id = 0; lp_raw_id = 0; lp_pc_ex = 0; lp_raw_ex = 0; lp_pc_mem = 0;
    lp_raw_mem = 0; lp_pc_wb = 0; lp_raw_wb = 0; lp_wrd = 0; lp_da = 0; lp_dw = 0; lp_dr = 0;
  end

  always @(negedge clk) if (rst_n && leak_fd != 0) begin
    if (leak_rec) begin
      lp_pd = hd32(lp_rs1_ex, `CORE.rs1_data_ex) + hd32(lp_rs2_ex, `CORE.rs2_data_ex)
            + hd32(lp_exr_mem, `CORE.ex_result_mem) + hd32(lp_rs1_mem, `CORE.rs1_data_mem) + hd32(lp_rs2_mem, `CORE.rs2_data_mem)
            + hd32(lp_mr_wb, `CORE.mem_result_wb) + hd32(lp_csr_wb, `CORE.csr_rdata_wb)
            + hd32(lp_wd_wb, `CORE.mem_wdata_wb) + hd32(lp_ad_wb, `CORE.mem_addr_wb);
      lp_pc = hd32(lp_pc_id, `CORE.pc_id) + hd32(lp_raw_id, `CORE.raw_id) + hd32(lp_pc_ex, `CORE.pc_ex)
            + hd32(lp_raw_ex, `CORE.raw_ex) + hd32(lp_pc_mem, `CORE.pc_mem) + hd32(lp_raw_mem, `CORE.raw_mem)
            + hd32(lp_pc_wb, `CORE.pc_wb) + hd32(lp_raw_wb, `CORE.raw_wb);
      lp_rf = hd32(lp_wrd, `CORE.wb_rd_data);
      if (`CORE.wb_wr_en && `CORE.wb_rd_addr != 5'd0) begin
        lp_old = `CORE.u_regfile.regs[`CORE.wb_rd_addr];
        lp_rf = lp_rf + hd32(lp_old, `CORE.wb_rd_data);
      end
      lp_bus = hd32(lp_da, `CORE.dmem_addr) + hd32(lp_dw, `CORE.dmem_wdata) + hd32(lp_dr, `CORE.dmem_rdata);
      lp_hp = hw32(`CORE.rs1_data_ex) + hw32(`CORE.rs2_data_ex) + hw32(`CORE.ex_result_mem) + hw32(`CORE.rs1_data_mem)
            + hw32(`CORE.rs2_data_mem) + hw32(`CORE.mem_result_wb) + hw32(`CORE.csr_rdata_wb) + hw32(`CORE.mem_wdata_wb)
            + hw32(`CORE.mem_addr_wb);
      lp_hr = (`CORE.wb_wr_en && `CORE.wb_rd_addr != 5'd0) ? hw32(`CORE.wb_rd_data) : 0;
      lp_hb = hw32(`CORE.dmem_addr) + hw32(`CORE.dmem_wdata) + hw32(`CORE.dmem_rdata);
      $fwrite(leak_fd, "%0d %0d %0d %0d %0d %0d %0d\n", lp_pd, lp_pc, lp_rf, lp_bus, lp_hp, lp_hr, lp_hb);
      if (ldbg_fd != 0)
        $fwrite(ldbg_fd, "pc_mem %08h raw_mem %08h exr_mem %08h rs2_mem %08h addr %08h wdata %08h rdata %08h wb %08h rs1ex %08h rs2ex %08h\n",
                `CORE.pc_mem, `CORE.raw_mem, `CORE.ex_result_mem, `CORE.rs2_data_mem, `CORE.dmem_addr, `CORE.dmem_wdata,
                `CORE.dmem_rdata, `CORE.wb_rd_data, `CORE.rs1_data_ex, `CORE.rs2_data_ex);
    end
    lp_rs1_ex = `CORE.rs1_data_ex; lp_rs2_ex = `CORE.rs2_data_ex; lp_exr_mem = `CORE.ex_result_mem;
    lp_rs1_mem = `CORE.rs1_data_mem; lp_rs2_mem = `CORE.rs2_data_mem; lp_mr_wb = `CORE.mem_result_wb;
    lp_csr_wb = `CORE.csr_rdata_wb; lp_wd_wb = `CORE.mem_wdata_wb; lp_ad_wb = `CORE.mem_addr_wb;
    lp_pc_id = `CORE.pc_id; lp_raw_id = `CORE.raw_id; lp_pc_ex = `CORE.pc_ex; lp_raw_ex = `CORE.raw_ex;
    lp_pc_mem = `CORE.pc_mem; lp_raw_mem = `CORE.raw_mem; lp_pc_wb = `CORE.pc_wb; lp_raw_wb = `CORE.raw_wb;
    lp_wrd = `CORE.wb_rd_data; lp_da = `CORE.dmem_addr; lp_dw = `CORE.dmem_wdata; lp_dr = `CORE.dmem_rdata;
  end
  // closed with the other files: see tb_isa.v (the final $finish paths call leak_close)
  task leak_close; begin if (leak_fd != 0) $fclose(leak_fd); if (ldbg_fd != 0) $fclose(ldbg_fd); end endtask
