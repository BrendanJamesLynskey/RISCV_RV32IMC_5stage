// ============================================================================
// brv32p_env.svh - the environment
// ============================================================================
class brv32p_env extends uvm_env;
  `uvm_component_utils(brv32p_env)
  rvfi_agent        rvfi;
  irq_agent         irq;
  mem_agent         mem;
  prog_agent        prog;
  brv32p_scoreboard sb;
  brv32p_cov        cov;
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    rvfi = rvfi_agent::type_id::create("rvfi", this);
    irq  = irq_agent::type_id::create("irq", this);
    mem  = mem_agent::type_id::create("mem", this);
    prog = prog_agent::type_id::create("prog", this);
    sb   = brv32p_scoreboard::type_id::create("sb", this);
    cov  = brv32p_cov::type_id::create("cov", this);
  endfunction
  function void connect_phase(uvm_phase phase);
    rvfi.ap.connect(sb.rvfi_imp);
    irq.ap.connect(sb.irq_imp);
    sb.retire_ap.connect(cov.ret_imp);
    sb.obs_ap.connect(cov.obs_imp);
  endfunction
  function void start_of_simulation_phase(uvm_phase phase);
    string refp, symp;
    if ($value$plusargs("REF=%s", refp) && $value$plusargs("SYMS=%s", symp)) sb.load_reference(refp, symp);
    else `uvm_fatal("ARGS", "+REF=<file> +SYMS=<file> needed (tests/uvm/run_uvm.sh passes them)")
  endfunction
endclass
