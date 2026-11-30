// ============================================================================
// brv32p_items.svh - transactions
// ============================================================================

// One retired instruction, as the RVFI monitor saw it, plus what the scoreboard worked out about it
class rvfi_item extends uvm_sequence_item;
  `uvm_object_utils(rvfi_item)
  longint unsigned cycle;
  logic [63:0] order;
  logic [31:0] insn, pc_rdata, pc_wdata, rd_wdata, mem_addr, mem_rdata, mem_wdata, rs1_rdata, rs2_rdata;
  logic [4:0]  rd_addr, rs1_addr, rs2_addr;
  logic [3:0]  mem_rmask, mem_wmask;
  bit          trap, intr;
  // filled in by the scoreboard
  iclass_e     cls;
  hazard_e     hz;
  int          depth;       // interrupt handler nesting when it retired (0 = the program)
  function new(string name = "rvfi_item"); super.new(name); endfunction
  function bit is16(); return insn[1:0] != 2'b11; endfunction
  function bit [31:0] fall_through(); return pc_rdata + (is16() ? 2 : 4); endfunction
  function string convert2string();
    return $sformatf("#%0d @%0d pc=%08h insn=%08h rd=x%0d:%08h wmask=%b a=%08h d=%08h next=%08h%s%s", order, cycle, pc_rdata, insn,
                     rd_addr, rd_wdata, mem_wmask, mem_addr, mem_wdata, pc_wdata, trap ? " TRAP" : "", intr ? " INTR" : "");
  endfunction
endclass

// An interrupt line event the agent produced or the monitor saw
class irq_event extends uvm_object;
  `uvm_object_utils(irq_event)
  typedef enum { PIN_EDGE, TAKE } kind_e;
  kind_e   kind;
  longint unsigned cycle;
  icause_e line;
  bit      meie;       // TAKE: mie[11] at that moment
  bit      other_line; // TAKE: the other source's line was also asserted and enabled
  function new(string name = "irq_event"); super.new(name); endfunction
endclass

// A command to the interrupt agent: wait, then pulse GPIO pin 0 (rising edge = external interrupt request)
class irq_item extends uvm_sequence_item;
  `uvm_object_utils(irq_item)
  rand int unsigned gap;        // clocks before the rising edge
  rand int unsigned width;      // clocks the pin stays high (the GPIO synchroniser needs >= 2)
  rand bit          react;      // 1: wait for the next interrupt taken first, then count `gap` clocks from it
  constraint c_width { width inside {[2:6]}; }
  constraint c_gap   { gap inside {[0:2000]}; }
  function new(string name = "irq_item"); super.new(name); endfunction
  function string convert2string(); return $sformatf("gap=%0d width=%0d react=%0b", gap, width, react); endfunction
endclass

// A command to the memory agent: use these wait-state ranges for `hold` clocks
class mem_cfg_item extends uvm_sequence_item;
  `uvm_object_utils(mem_cfg_item)
  rand int unsigned acc_min, acc_max, resp_min, resp_max, hold;
  constraint c_rng { acc_min <= acc_max; resp_min <= resp_max; acc_max <= 12; resp_max <= 20; hold inside {[200:3000]}; }
  function new(string name = "mem_cfg_item"); super.new(name); endfunction
  function string convert2string(); return $sformatf("acc %0d..%0d resp %0d..%0d hold %0d", acc_min, acc_max, resp_min, resp_max, hold); endfunction
endclass

// A program for the loader: the files run_uvm.sh built, and the interrupt environment to patch in
class prog_item extends uvm_sequence_item;
  `uvm_object_utils(prog_item)
  string hex, ref_file;
  bit [31:0] ctx_addr;            // irq_ctx
  bit        irq_on;              // irq_ctx[8]
  bit [31:0] mie;                 // irq_ctx[9]
  int unsigned nested_iters;      // irq_ctx[10]
  int unsigned periods[$];        // irq_ctx[16..]: timer periods, 0-terminated
  function new(string name = "prog_item"); super.new(name); endfunction
endclass

// The interrupt environment of one run, randomised: which sources, how often, nested or not
class irq_plan extends uvm_object;
  `uvm_object_utils(irq_plan)
  typedef enum { PLAN_NONE, PLAN_TIMER, PLAN_EXT, PLAN_BOTH } plan_e;
  rand plan_e kind;
  rand bit    nested;
  rand int unsigned nested_iters;
  rand int unsigned n_periods;
  rand int unsigned period_lo, period_hi;
  rand int unsigned n_ext;
  rand bit    react;
  rand int unsigned ext_gap_hi;
  rand int unsigned wait_profile;
  constraint c_kind   { kind dist { PLAN_NONE := 1, PLAN_TIMER := 3, PLAN_EXT := 2, PLAN_BOTH := 4 }; }
  constraint c_nest   { nested dist { 0 := 3, 1 := 2 }; nested_iters inside {[1:1]}; }
  constraint c_period { period_lo inside {[260:700]}; period_hi inside {[period_lo:period_lo + 1200]}; n_periods inside {[12:44]}; }
  constraint c_ext    { n_ext inside {[10:40]}; ext_gap_hi inside {[300:1800]}; }
  constraint c_wait   { wait_profile inside {[0:3]}; }
  function new(string name = "irq_plan"); super.new(name); endfunction
  function string convert2string();
    return $sformatf("kind=%s nested=%0b/%0d periods=%0d x %0d..%0d ext=%0d react=%0b gap<=%0d wait_profile=%0d",
                     kind.name(), nested, nested_iters, n_periods, period_lo, period_hi, n_ext, react, ext_gap_hi, wait_profile);
  endfunction
endclass

// What was observed around one interrupt, for coverage
class irq_obs extends uvm_object;
  `uvm_object_utils(irq_obs)
  icause_e cause;
  iclass_e prev_cls;         // the instruction retired just before the interrupt
  iclass_e resume_cls;       // the instruction that retired first after the handler returned
  bit      resume_valid;     // 0: another interrupt came first
  bit      nested;           // taken inside another handler
  bit      after_mret;       // taken right after an mret (a pending request waiting for MIE)
  bit      other_pending;    // the other source's line was also asserted (and enabled) when it was taken
  bit      mepc_half;        // the return address is not word aligned
  bit      bursty;           // less than 40 retired instructions since the previous interrupt returned
  function new(string name = "irq_obs"); super.new(name); endfunction
endclass
