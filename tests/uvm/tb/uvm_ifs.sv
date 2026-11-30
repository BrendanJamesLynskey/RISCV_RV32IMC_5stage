// ============================================================================
// uvm_ifs.sv - the bench's interfaces: RVFI (monitor), interrupt pins (agent), memory model (agent)
// ============================================================================

// The core's RVFI port (rtl/pkg/brv32p_rvfi.vh), read by the monitor on the clock edge.
interface rvfi_if (input logic clk, input logic rst_n);
  logic        valid, trap, halt, intr;
  logic [63:0] order;
  logic [31:0] insn, pc_rdata, pc_wdata, rd_wdata, mem_addr, mem_rdata, mem_wdata, rs1_rdata, rs2_rdata;
  logic [4:0]  rd_addr, rs1_addr, rs2_addr;
  logic [3:0]  mem_rmask, mem_wmask;
  logic [1:0]  mode, ixl;
  clocking cb @(posedge clk);
    default input #1step;
    input valid, trap, halt, intr, order, insn, pc_rdata, pc_wdata, rd_wdata, mem_addr, mem_rdata, mem_wdata;
    input rs1_rdata, rs2_rdata, rd_addr, rs1_addr, rs2_addr, mem_rmask, mem_wmask, mode, ixl;
  endclocking
endinterface

// The interrupt sources the agent controls and the lines it can watch. gpio_in[0] is the external
// interrupt source (a rising edge sets the GPIO pending bit, which the program enabled); the timer
// interrupt comes from the SoC's own timer, programmed from the schedule the agent writes into memory.
interface irq_if (input logic clk, input logic rst_n);
  logic        ext_pin = 1'b0;       // GPIO pin 0
  logic        core_ext_irq, core_timer_irq;     // the core's inputs, watched only
  logic        mie_mtie, mie_meie, mstatus_mie;  // the core's enables, watched only (coverage)
  logic        irq_take;                         // the core takes an interrupt this clock
  logic [4:0]  irq_code;                         // ... of this cause (11 external, 7 timer)
  clocking cb @(posedge clk);
    default input #1step output #1;
    output ext_pin;
    input  core_ext_irq, core_timer_irq, mie_mtie, mie_meie, mstatus_mie, irq_take, irq_code;
  endclocking
endinterface

// The memory model's backdoor and wait-state configuration. The hierarchical path is the SoC's SRAM instance in
// the bench top; the replacement module in dut/axi_sram_uvm.sv has the same instance name.
interface mem_if (input logic clk);
  task automatic poke(input int unsigned byte_addr, input logic [31:0] data);
    tb_uvm_top.dut.u_sram.mem[(byte_addr - 32'h8000_0000) >> 2] = data;
  endtask
  function automatic logic [31:0] peek(input int unsigned byte_addr);
    return tb_uvm_top.dut.u_sram.mem[(byte_addr - 32'h8000_0000) >> 2];
  endfunction
  task automatic load_hex(input string path);
    $readmemh(path, tb_uvm_top.dut.u_sram.mem);
  endtask
  task automatic set_wait(input int acc_min, input int acc_max, input int resp_min, input int resp_max);
    tb_uvm_top.dut.u_sram.acc_min  = acc_min;
    tb_uvm_top.dut.u_sram.acc_max  = acc_max;
    tb_uvm_top.dut.u_sram.resp_min = resp_min;
    tb_uvm_top.dut.u_sram.resp_max = resp_max;
  endtask
  task automatic set_seed(input int unsigned s);
    tb_uvm_top.dut.u_sram.rng = s | 1;
  endtask
  function automatic int n_reads();  return tb_uvm_top.dut.u_sram.n_rd; endfunction
  function automatic int n_writes(); return tb_uvm_top.dut.u_sram.n_wr; endfunction
endinterface
