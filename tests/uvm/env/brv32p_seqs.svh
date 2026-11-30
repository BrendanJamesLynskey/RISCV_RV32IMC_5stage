// ============================================================================
// brv32p_seqs.svh - sequences: program loading, interrupt schedule, memory wait states, and the virtual sequence
// ============================================================================
class prog_seq extends uvm_sequence #(prog_item);
  `uvm_object_utils(prog_seq)
  irq_plan plan;
  string   hex_path;
  bit [31:0] ctx;
  function new(string name = "prog_seq"); super.new(name); endfunction
  task body();
    prog_item p = prog_item::type_id::create("p");
    p.hex = hex_path; p.ctx_addr = ctx;
    p.irq_on = (plan.kind != irq_plan::PLAN_NONE);
    p.mie = 0;
    if (plan.kind == irq_plan::PLAN_TIMER || plan.kind == irq_plan::PLAN_BOTH) p.mie |= 32'h80;
    if (plan.kind == irq_plan::PLAN_EXT   || plan.kind == irq_plan::PLAN_BOTH) p.mie |= 32'h800;
    p.nested_iters = plan.nested ? plan.nested_iters : 0;
    if (p.mie[7]) begin
      // timer periods: the compare value for each interrupt in turn
      for (int i = 0; i < plan.n_periods; i++) p.periods.push_back(plan.period_lo + ($urandom() % (plan.period_hi - plan.period_lo + 1)));
    end
    start_item(p);
    finish_item(p);
  endtask
endclass

// The external interrupt requests: random gaps, some of them counted from the next interrupt the core takes
class irq_ext_seq extends uvm_sequence #(irq_item);
  `uvm_object_utils(irq_ext_seq)
  irq_plan plan;
  function new(string name = "irq_ext_seq"); super.new(name); endfunction
  task body();
    for (int i = 0; i < plan.n_ext; i++) begin
      irq_item it = irq_item::type_id::create("it");
      start_item(it);
      if (!it.randomize() with { gap inside {[0:plan.ext_gap_hi]}; react == (plan.react && (i % 2 == 1)); width inside {[2:5]}; })
        `uvm_error("RAND", "irq_item randomize failed")
      if (i == 0) it.gap += 250;                  // the program initialises first
      if (it.react) it.gap = it.gap % 120;       // close to the interrupt just taken: inside its handler or at its mret
      finish_item(it);
    end
  endtask
endclass

class mem_cfg_seq extends uvm_sequence #(mem_cfg_item);
  `uvm_object_utils(mem_cfg_seq)
  int profile;
  function new(string name = "mem_cfg_seq"); super.new(name); endfunction
  task body();
    repeat (60) begin
      mem_cfg_item m = mem_cfg_item::type_id::create("m");
      start_item(m);
      case (profile)
        0: if (!m.randomize() with { acc_max == 0; resp_max == 0; }) `uvm_error("RAND", "mem_cfg randomize failed")
        1: if (!m.randomize() with { acc_max inside {[0:2]}; resp_max inside {[0:3]}; }) `uvm_error("RAND", "mem_cfg randomize failed")
        2: if (!m.randomize() with { (acc_max == 0) != (resp_max == 0); }) `uvm_error("RAND", "mem_cfg randomize failed")
        default: if (!m.randomize() with { acc_min >= 2; acc_max >= 6; resp_min >= 4; resp_max >= 10; }) `uvm_error("RAND", "mem_cfg randomize failed")
      endcase
      finish_item(m);
    end
  endtask
endclass

class brv32p_vseq extends uvm_sequence;
  `uvm_object_utils(brv32p_vseq)
  prog_sequencer p_sqr;
  irq_sequencer  i_sqr;
  mem_sequencer  m_sqr;
  brv32p_cov     cov;
  irq_plan       plan;
  string         hex_path;
  bit [31:0]     ctx;
  function new(string name = "brv32p_vseq"); super.new(name); endfunction
  task body();
    prog_seq    ps = prog_seq::type_id::create("ps");
    irq_ext_seq es = irq_ext_seq::type_id::create("es");
    mem_cfg_seq ms = mem_cfg_seq::type_id::create("ms");
    ps.plan = plan; ps.hex_path = hex_path; ps.ctx = ctx;
    es.plan = plan; ms.profile = plan.wait_profile;
    `uvm_info("VSEQ", $sformatf("plan: %s", plan.convert2string()), UVM_NONE)
    ps.start(p_sqr);                         // the program is in memory before the core leaves reset
    cov.sample_profile(plan.wait_profile);
    fork
      ms.start(m_sqr);
      if (plan.kind == irq_plan::PLAN_EXT || plan.kind == irq_plan::PLAN_BOTH) es.start(i_sqr);
    join_none
  endtask
endclass
