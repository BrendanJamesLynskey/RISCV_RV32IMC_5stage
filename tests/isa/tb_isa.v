`timescale 1ns / 1ps
// ============================================================================
// tb_isa.v — runs one riscv-tests ISA test on the BRV32P SoC
// ============================================================================
// Plusargs:
//   +hex=<file>        program image (one 32-bit word per line), loaded at 0
//   +tohost=<hex>      address of the test's tohost word
//   +trace=<file>      optional: write the retire trace as a commit log
//   +timeout=<cycles>  optional: default 200000
//   +console=<hex>     optional: a character sink. The low byte of every
//                      retired store to this address is printed on the
//                      simulator's standard output (tests/coremark, the
//                      Embench runner); a store to RAM, so Spike sees the
//                      same program
//   +pipe=<file>       optional: write a per-cycle pipeline trace (what each
//                      stage holds and the hazard unit's decisions), read by
//                      scripts/pipeview.py
//   +marks=<file>      optional: write "n cycle" when each BENCH_MARK(n)
//                      ("slti zero, zero, n", tests/bench/bench.h) retires:
//                      cycles per benchmark without the pipeline trace,
//                      which is too large for a multi-million-cycle run
//   +stats=<file>      optional: at each BENCH_MARK(n) write the running
//                      totals "n cycles retired branches mp_cond mp_jump
//                      mp_other" (and a last line "end ..." at the finish):
//                      branches resolved in EX (conditional branches and
//                      hardware-loop ends, the ones the predictor learns
//                      from), and mispredicts split into those, jumps
//                      (JAL/JALR: a cold BTB, a stack miss, or an indirect jump to a new target) and
//                      taken predictions for something that is not a branch
//   +cachelog=<file>  optional: log what the caches saw. "I cyc addr h|m" and
//                      "D cyc addr h|m r|w" are accesses (hit or miss; runs of
//                      hits to the same 16-byte line are dropped), "i cyc" and
//                      "d cyc" the end of a line fill, "M n cyc ic_acc dc_acc"
//                      a BENCH_MARK with the cumulative accesses (fetches
//                      delivered to the pipeline; loads and stores leaving MEM,
//                      peripherals excluded), and a last line "E cyc retired
//                      ic_acc dc_acc ic_miss dc_miss ic_busy dc_busy" (busy =
//                      cycles the cache spends off its idle state)
// The test stores 1 to tohost on success, or (testnum << 1) | 1 on failure;
// the store is seen on the core's retire trace. Prints one line:
//   RESULT PASS|FAIL|TIMEOUT <cycles> cycles <n> retired [failing test case]
// ============================================================================
module tb_isa;

  reg         clk;
  reg         rst_n;
  wire [31:0] gpio_out;
  wire        uart_tx;
  reg         uart_rx = 1'b1;   // idle high; rtos/tb/uart_feed.v drives it to type into the UART

`ifndef TB_MEM_DEPTH
`define TB_MEM_DEPTH 8192
`endif

  initial clk = 0;
  always #5 clk = ~clk;

  brv32p_soc #(
    .MEM_DEPTH (`TB_MEM_DEPTH),     // words; the benchmarks build with 16384 (64 KB), ML-KEM with 32768
    .INIT_FILE (""),
    .RESET_PC  (32'h8000_0000)      // tests are linked at 0x8000_0000, like Spike's RAM
`ifdef TB_FUSE_HASH
    , .FUSE_HASH (`TB_FUSE_HASH)    // secure boot: the reference digest (fpga/secboot/run_secboot.sh)
    , .SECBOOT_GATE (1'b1)          //   and the instruction-fetch gate
`endif
  ) dut (
    .clk      (clk),
    .rst_n    (rst_n),
    .gpio_in  (32'b0),
    .gpio_out (gpio_out),
    .uart_rx  (uart_rx),
    .uart_tx  (uart_tx),
    .boot_status ()
  );

  `define CORE dut.u_core

  reg [8*512-1:0] hex_file, trace_file, pipe_file, marks_file, stats_file;   // paths up to 512 characters
  reg [31:0]   tohost;
  reg [31:0]   console;
  reg          console_en;
  integer      timeout, cycles, retired, trace_fd, hex_fd, pipe_fd, marks_fd, stats_fd;
  integer      tamper_off, tamper_bit;
  integer      st_br, st_mp_c, st_mp_j, st_mp_o;

  reg [8*512-1:0] clog_file;
  integer clog_fd, ic_acc, dc_acc, ic_miss, dc_miss, ic_busy, dc_busy;
  reg [31:0] ic_last, dc_last;
  reg        ic_have, dc_have;
  reg [1:0]  ic_state_q;
  reg [2:0]  dc_state_q;
  `define IC dut.u_icache
  `define DC dut.u_dcache

  initial begin
    if (!$value$plusargs("hex=%s", hex_file)) begin
      $display("RESULT FAIL 0 cycles 0 retired (no +hex given)");
      $finish;
    end
    if (!$value$plusargs("tohost=%h", tohost)) begin
      $display("RESULT FAIL 0 cycles 0 retired (no +tohost given)");
      $finish;
    end
    if (!$value$plusargs("timeout=%d", timeout)) timeout = 200000;
    console_en = $value$plusargs("console=%h", console);
    trace_fd = 0;
    if ($value$plusargs("trace=%s", trace_file)) trace_fd = $fopen(trace_file, "w");
    marks_fd = 0;
    if ($value$plusargs("marks=%s", marks_file)) marks_fd = $fopen(marks_file, "w");
    clog_fd = 0;
    ic_acc = 0; dc_acc = 0; ic_miss = 0; dc_miss = 0; ic_busy = 0; dc_busy = 0;
    ic_have = 0; dc_have = 0; ic_last = 0; dc_last = 0; ic_state_q = 0; dc_state_q = 0;
    if ($value$plusargs("cachelog=%s", clog_file)) clog_fd = $fopen(clog_file, "w");
    stats_fd = 0;
    st_br = 0; st_mp_c = 0; st_mp_j = 0; st_mp_o = 0;
    if ($value$plusargs("stats=%s", stats_file)) stats_fd = $fopen(stats_file, "w");
    pipe_fd = 0;
    if ($value$plusargs("pipe=%s", pipe_file)) begin
      pipe_fd = $fopen(pipe_file, "w");
      $fwrite(pipe_fd, "# brv32p pipe v1: cycle pc_if fetch_valid straddle imem_stall pred_taken");
      $fwrite(pipe_fd, " | valid_id pc_id raw_id | valid_ex pc_ex raw_ex rs1_ex rs2_ex fwd_rs1 fwd_rs2");
      $fwrite(pipe_fd, " | valid_mem pc_mem raw_mem rd_mem dmem_rd dmem_wr dmem_stall");
      $fwrite(pipe_fd, " | valid_wb pc_wb raw_wb rd_we rd_wb rd_data");
      $fwrite(pipe_fd, " | stall_if stall_id stall_ex flush_id flush_ex flush_mem mem_stall");
      $fwrite(pipe_fd, " load_use muldiv_busy mispredict trap_enter exc_mem irq_take mret fencei trap_cause mul_use csr_use fetch_wait");
      $fwrite(pipe_fd, " ic_miss dc_hit dc_miss dc_evict dc_unc dc_store\n");
    end

    // $readmemh only warns if the file is missing, which would leave the
    // memory full of NOPs; fail loudly instead
    hex_fd = $fopen(hex_file, "r");
    if (hex_fd == 0) begin
      $display("RESULT FAIL 0 cycles 0 retired (cannot open %0s)", hex_file);
      $finish;
    end
    $fclose(hex_fd);

    // Load after the SRAM's own initial block has filled memory with NOPs
    #1 $readmemh(hex_file, dut.u_sram.mem);

    // +tamper=<byte offset>:<bit> flips one bit of the loaded image (secure-boot test)
    if ($value$plusargs("tamper=%d", tamper_off)) begin
      if ($value$plusargs("tamperbit=%d", tamper_bit)) ;
      else tamper_bit = 0;
      dut.u_sram.mem[tamper_off / 4] = dut.u_sram.mem[tamper_off / 4] ^ (32'd1 << (8 * (tamper_off % 4) + tamper_bit));
    end
  end

  // Commit log: one line per retired instruction, in Spike's --log-commits
  // style: core 0, privilege 3 (M), pc, encoding, then the register write
  // and/or the store. Called from the checking block below, so the final
  // tohost store is logged before the run ends.
  task log_retire;
  begin
    if (`CORE.retire_insn[31:16] == 16'b0 && `CORE.retire_insn[1:0] != 2'b11)
      $fwrite(trace_fd, "core   0: 3 0x%08h (0x%04h)", `CORE.retire_pc, `CORE.retire_insn[15:0]);
    else
      $fwrite(trace_fd, "core   0: 3 0x%08h (0x%08h)", `CORE.retire_pc, `CORE.retire_insn);
    if (`CORE.retire_rd_we)
      $fwrite(trace_fd, " x%0d%s0x%08h", `CORE.retire_rd_addr,
              (`CORE.retire_rd_addr < 10) ? "  " : " ", `CORE.retire_rd_wdata);
    if (`CORE.retire_mem_we)
      case (`CORE.retire_mem_width)
        2'd0:    $fwrite(trace_fd, " mem 0x%08h 0x%02h", `CORE.retire_mem_addr, `CORE.retire_mem_wdata[7:0]);
        2'd1:    $fwrite(trace_fd, " mem 0x%08h 0x%04h", `CORE.retire_mem_addr, `CORE.retire_mem_wdata[15:0]);
        default: $fwrite(trace_fd, " mem 0x%08h 0x%08h", `CORE.retire_mem_addr, `CORE.retire_mem_wdata);
      endcase
    $fwrite(trace_fd, "\n");
  end
  endtask

  // Cache access log (+cachelog=). Sampled on the rising edge, before the
  // registers update: the cache's state and its combinational hit are those
  // of the cycle that ends here.
  always @(posedge clk) if (rst_n && clog_fd != 0) begin
    // instruction cache: a hit is seen as it happens; a miss is seen as the
    // fill starts (the state leaves idle), which does not depend on the
    // order in which this block and the cache's meet at the first clock edge
    if (`IC.state == 2'd0 && `IC.rd_en && !`IC.invalidate && `IC.hit) begin
      if (!ic_have || ic_last != {`IC.addr[31:4], 4'b0}) begin
        $fwrite(clog_fd, "I %0d %08h h\n", cycles, `IC.addr);
        ic_last = {`IC.addr[31:4], 4'b0}; ic_have = 1;
      end
    end
    if (`IC.state == 2'd1 && ic_state_q == 2'd0) begin
      $fwrite(clog_fd, "I %0d %08h m\n", cycles, `IC.fill_base_addr);
      ic_miss = ic_miss + 1; ic_have = 0;
    end
    ic_state_q = `IC.state;
    if (`IC.state == 2'd2) $fwrite(clog_fd, "i %0d\n", cycles);
    if (`IC.state != 2'd0) ic_busy = ic_busy + 1;
    if (!`CORE.stall_id && !`CORE.mem_stall && `CORE.fetch_valid && !`CORE.imem_stall) ic_acc = ic_acc + 1;
    // data cache: the same, a miss being the state leaving idle for the fill
    if (`DC.state == 3'd0 && (`DC.rd_en || `DC.wr_en) && !`DC.uncached && `DC.hit) begin
      if (!dc_have || dc_last != {`DC.addr[31:4], 4'b0}) begin
        $fwrite(clog_fd, "D %0d %08h h %s\n", cycles, `DC.addr, `DC.wr_en ? "w" : "r");
        dc_last = {`DC.addr[31:4], 4'b0}; dc_have = 1;
      end
    end
    if (`DC.state == 3'd1 && dc_state_q == 3'd0) begin
      $fwrite(clog_fd, "D %0d %08h m %s\n", cycles, `DC.pending_addr, `DC.pending_is_write ? "w" : "r");
      dc_miss = dc_miss + 1; dc_have = 0;
    end
    dc_state_q = `DC.state;
    if (`DC.state == 3'd2) $fwrite(clog_fd, "d %0d\n", cycles);
    if (`DC.state != 3'd0) dc_busy = dc_busy + 1;
    if (`CORE.valid_mem && (`CORE.dmem_rd || `CORE.dmem_wr) && !`CORE.mem_stall && !`CORE.exc_mem
        && `CORE.dmem_addr[31:28] != 4'h2) dc_acc = dc_acc + 1;
  end

  // Pipeline trace: one line per cycle, sampled on the falling edge, when the
  // registers hold this cycle's contents and the combinational control
  // (stalls, flushes, forwarding) has settled. The next rising edge acts on it.
  // +hpm=<file>: at each BENCH_MARK retirement, the core's own counters (mcycle, minstret, mhpmcounter3..16)
  // as they stand after that cycle; tests/bench/hpm_check.py compares them with cpi_breakdown.py.
  reg [8*512-1:0] hpm_file;
  integer hpm_fd, hpm_i;
  reg        hpm_pend;
  reg [31:0] hpm_mark;
  initial begin
    hpm_fd = 0; hpm_pend = 0; hpm_mark = 0;
    if ($value$plusargs("hpm=%s", hpm_file)) hpm_fd = $fopen(hpm_file, "w");
  end
  always @(negedge clk) if (rst_n && hpm_fd != 0) begin
    if (hpm_pend) begin
      $fwrite(hpm_fd, "%0d %0d %0d", hpm_mark, `CORE.u_csr.mcycle[31:0], `CORE.u_csr.minstret[31:0]);
      for (hpm_i = 3; hpm_i <= 16; hpm_i = hpm_i + 1) $fwrite(hpm_fd, " %0d", `CORE.u_csr.hpmc[hpm_i][31:0]);
      $fwrite(hpm_fd, "\n");
      hpm_pend = 0;
    end
    if (`CORE.valid_wb && `CORE.raw_wb[19:0] == 20'h02013) begin
      hpm_pend = 1; hpm_mark = `CORE.raw_wb[31:20];
    end
  end

`ifdef LEAK_PROBE
`include "tests/leakage/leak_probe.vh"
`endif

  integer pipe_cycle;
  reg pipe_dc_acc, pipe_dc_miss, pipe_dc_unc, pipe_dc_hit;
  initial pipe_cycle = 0;
  always @(negedge clk) if (rst_n && pipe_fd != 0) begin
    pipe_cycle = pipe_cycle + 1;
    $fwrite(pipe_fd, "%0d %08h %0d %0d %0d %0d",
            pipe_cycle, `CORE.pc_if, `CORE.fetch_valid, `CORE.straddle, `CORE.imem_stall,
            `CORE.bp_pred_taken && `CORE.bp_pred_valid);
    $fwrite(pipe_fd, " | %0d %08h %08h | %0d %08h %08h %0d %0d %0d %0d",
            `CORE.valid_id, `CORE.pc_id, `CORE.raw_id,
            `CORE.valid_ex, `CORE.pc_ex, `CORE.raw_ex, `CORE.rs1_addr_ex, `CORE.rs2_addr_ex,
            `CORE.fwd_rs1, `CORE.fwd_rs2);
    $fwrite(pipe_fd, " | %0d %08h %08h %0d %0d %0d %0d",
            `CORE.valid_mem, `CORE.pc_mem, `CORE.raw_mem, `CORE.rd_addr_mem,
            `CORE.dmem_rd, `CORE.dmem_wr, `CORE.dmem_stall);
    $fwrite(pipe_fd, " | %0d %08h %08h %0d %0d %08h",
            `CORE.valid_wb, `CORE.pc_wb, `CORE.raw_wb, `CORE.wb_wr_en, `CORE.rd_addr_wb, `CORE.wb_rd_data);
    $fwrite(pipe_fd, " | %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %08h %0d %0d %0d",
            `CORE.stall_if, `CORE.stall_id, `CORE.stall_ex,
            `CORE.flush_id, `CORE.flush_ex, `CORE.flush_mem, `CORE.mem_stall,
            `CORE.u_hazard.load_use_hazard, `CORE.muldiv_busy, `CORE.branch_mispredict_ex,
            `CORE.trap_enter, `CORE.exc_mem, `CORE.irq_take, `CORE.mret_ex, `CORE.fencei_take,
            `CORE.trap_cause, `CORE.u_hazard.mul_use_hazard, `CORE.u_hazard.csr_use_hazard, `CORE.fetch_wait);
    // Cache events of this cycle (appended last; older readers ignore them). A hit counts on the cycle the core takes
    // the data, a miss on the cycle the cache starts its line fill (an eviction when the way it will fill is valid),
    // an uncached access on the cycle the cache accepts it. dc_store: that access is a store.
    pipe_dc_acc  = (`DC.state == 3'd0) && (`DC.rd_en || `DC.wr_en);
    pipe_dc_miss = pipe_dc_acc && !`DC.uncached && !`DC.hit && !`DC.wbuf_valid;
    pipe_dc_unc  = pipe_dc_acc && `DC.uncached && (`DC.rd_en || !`DC.wbuf_valid);
    pipe_dc_hit  = pipe_dc_acc && !`DC.uncached && `DC.hit && `DC.ready && !`DC.hold;
    $fwrite(pipe_fd, " %0d %0d %0d %0d %0d %0d\n",
            (`IC.state == 2'd0) && `IC.rd_en && !`IC.invalidate && !`IC.hit,
            pipe_dc_hit, pipe_dc_miss, pipe_dc_miss && `DC.valid_mem[`DC.set_idx][`DC.lru[`DC.set_idx]],
            pipe_dc_unc, (pipe_dc_hit || pipe_dc_miss || pipe_dc_unc) && `DC.wr_en);
  end

  initial begin
    rst_n   = 0;
    cycles  = 0;
    retired = 0;
    repeat (10) @(posedge clk);
    rst_n = 1;
  end

  always @(posedge clk) if (rst_n) begin
    cycles = cycles + 1;
    if (`CORE.bp_update_en) st_br = st_br + 1;
    if (`CORE.branch_mispredict_ex) begin
      if (`CORE.bp_update_en)              st_mp_c = st_mp_c + 1;
      else if (`CORE.is_branch_or_jump)    st_mp_j = st_mp_j + 1;
      else                                 st_mp_o = st_mp_o + 1;
    end
    if (`CORE.retire_valid) begin
      retired = retired + 1;
      if (trace_fd != 0) log_retire;
      // BENCH_MARK(n): slti zero, zero, n (OP-IMM, funct3 010, rd and rs1 zero)
      if (marks_fd != 0 && `CORE.retire_insn[19:0] == 20'h02013)
        $fwrite(marks_fd, "%0d %0d\n", `CORE.retire_insn[31:20], cycles);
      if (clog_fd != 0 && `CORE.retire_insn[19:0] == 20'h02013)
        $fwrite(clog_fd, "M %0d %0d %0d %0d\n", `CORE.retire_insn[31:20], cycles, ic_acc, dc_acc);
      if (stats_fd != 0 && `CORE.retire_insn[19:0] == 20'h02013)
        $fwrite(stats_fd, "%0d %0d %0d %0d %0d %0d %0d\n", `CORE.retire_insn[31:20], cycles, retired,
                st_br, st_mp_c, st_mp_j, st_mp_o);
      if (console_en && `CORE.retire_mem_we && `CORE.retire_mem_addr == console)
        $write("%c", `CORE.retire_mem_wdata[7:0]);
      if (`CORE.retire_mem_we && `CORE.retire_mem_addr == tohost) begin
        if (`CORE.retire_mem_wdata == 32'd1)
          $display("RESULT PASS %0d cycles %0d retired", cycles, retired);
        else if (`CORE.retire_mem_wdata == ((1337 << 1) | 1))
          $display("RESULT FAIL %0d cycles %0d retired unexpected trap, mcause=%0d mepc=0x%08h",
                   cycles, retired, `CORE.u_csr.mcause, `CORE.u_csr.mepc);
        else
          $display("RESULT FAIL %0d cycles %0d retired test case %0d",
                   cycles, retired, `CORE.retire_mem_wdata >> 1);
        if (trace_fd != 0) $fclose(trace_fd);
        if (pipe_fd != 0) $fclose(pipe_fd);
        if (marks_fd != 0) $fclose(marks_fd);
`ifdef LEAK_PROBE
        leak_close;
`endif
        if (clog_fd != 0) begin
          $fwrite(clog_fd, "E %0d %0d %0d %0d %0d %0d %0d %0d\n", cycles, retired, ic_acc, dc_acc, ic_miss, dc_miss, ic_busy, dc_busy);
          $fclose(clog_fd);
        end
        if (stats_fd != 0) begin
          $fwrite(stats_fd, "end %0d %0d %0d %0d %0d %0d\n", cycles, retired, st_br, st_mp_c, st_mp_j, st_mp_o);
          $fclose(stats_fd);
        end
        $finish;
      end
    end
    if (cycles >= timeout) begin
      $display("RESULT TIMEOUT %0d cycles %0d retired (last pc 0x%08h)", cycles, retired, `CORE.retire_pc);
      if (trace_fd != 0) $fclose(trace_fd);
      if (pipe_fd != 0) $fclose(pipe_fd);
      if (marks_fd != 0) $fclose(marks_fd);
      $finish;
    end
  end

endmodule
