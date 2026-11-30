// ============================================================================
// brv32p_tests.svh - the tests. Select with +UVM_TESTNAME=<name>; the seed is xsim's -sv_seed.
// ============================================================================
// Plusargs: +HEX= +REF= +SYMS= (run_uvm.sh builds them for each program), +MAXCYC=<clocks>, +COVOUT=<file>
class brv32p_base_test extends uvm_test;
  `uvm_component_utils(brv32p_base_test)
  brv32p_env env;
  irq_plan   plan;
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    env = brv32p_env::type_id::create("env", this);
    plan = irq_plan::type_id::create("plan");
  endfunction
  // a test constrains the plan here
  virtual function void make_plan();
    if (!plan.randomize()) `uvm_fatal("RAND", "plan randomize failed")
  endfunction
  task run_phase(uvm_phase phase);
    brv32p_vseq vs;
    uvm_event done = uvm_event_pool::get_global_pool().get("prog_done");
    string hexp;
    int unsigned maxcyc = 250000;
    void'($value$plusargs("MAXCYC=%d", maxcyc));
    if (!$value$plusargs("HEX=%s", hexp)) `uvm_fatal("ARGS", "+HEX=<file> needed")
    phase.raise_objection(this);
    make_plan();
    vs = brv32p_vseq::type_id::create("vs");
    vs.p_sqr = env.prog.sqr; vs.i_sqr = env.irq.sqr; vs.m_sqr = env.mem.sqr; vs.cov = env.cov;
    vs.plan = plan; vs.hex_path = hexp; vs.ctx = env.sb.ctx_addr;
    vs.start(null);
    fork
      done.wait_trigger();
      begin repeat (maxcyc) @(posedge env.mem.drv.vif.clk); `uvm_error("TIMEOUT", $sformatf("no tohost store after %0d clocks", maxcyc)) end
    join_any
    disable fork;
    repeat (20) @(posedge env.mem.drv.vif.clk);
    phase.drop_objection(this);
  endtask
endclass

// the program alone: no interrupts, no wait states (what V2 checks, now through RVFI)
class t_plain extends brv32p_base_test;
  `uvm_component_utils(t_plain)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void make_plan();
    if (!plan.randomize() with { kind == PLAN_NONE; wait_profile == 0; }) `uvm_fatal("RAND", "plan")
  endfunction
endclass

// the program with random memory wait states, no interrupts
class t_waits extends brv32p_base_test;
  `uvm_component_utils(t_waits)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void make_plan();
    if (!plan.randomize() with { kind == PLAN_NONE; wait_profile inside {[1:3]}; }) `uvm_fatal("RAND", "plan")
  endfunction
endclass

class t_irq_timer extends brv32p_base_test;
  `uvm_component_utils(t_irq_timer)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void make_plan();
    if (!plan.randomize() with { kind == PLAN_TIMER; nested == 0; }) `uvm_fatal("RAND", "plan")
  endfunction
endclass

class t_irq_ext extends brv32p_base_test;
  `uvm_component_utils(t_irq_ext)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void make_plan();
    if (!plan.randomize() with { kind == PLAN_EXT; nested == 0; }) `uvm_fatal("RAND", "plan")
  endfunction
endclass

// timer and external together, handlers that re-enable interrupts, external requests counted from the timer handler's start
class t_irq_nested extends brv32p_base_test;
  `uvm_component_utils(t_irq_nested)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void make_plan();
    if (!plan.randomize() with { kind == PLAN_BOTH; nested == 1; react == 1; }) `uvm_fatal("RAND", "plan")
  endfunction
endclass

// as fast as the handler allows: short timer periods, many external requests
class t_irq_storm extends brv32p_base_test;
  `uvm_component_utils(t_irq_storm)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void make_plan();
    if (!plan.randomize() with { kind == PLAN_BOTH; period_lo == 260; period_hi inside {[260:420]}; n_ext inside {[30:40]}; ext_gap_hi inside {[200:500]}; }) `uvm_fatal("RAND", "plan")
  endfunction
endclass

// everything random
class t_irq_rand extends brv32p_base_test;
  `uvm_component_utils(t_irq_rand)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
endclass
