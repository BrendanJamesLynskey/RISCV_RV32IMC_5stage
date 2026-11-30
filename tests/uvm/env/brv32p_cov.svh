// ============================================================================
// brv32p_cov.svh - functional coverage: instruction classes x hazards x interrupt timing
// ============================================================================
// Each covergroup is mirrored by plain counters keyed by bin name. The Basic xsim licence refuses xcrg (the
// coverage merger), so the counters are what tests/uvm/cov_merge.py merges across runs and lists the holes from;
// the covergroups give the per-run percentage and are sampled at the same points. The mirror and the groups use
// one validity predicate each, so they have the same bins.
`uvm_analysis_imp_decl(_ret)
`uvm_analysis_imp_decl(_obs)

class brv32p_cov extends uvm_component;
  `uvm_component_utils(brv32p_cov)
  uvm_analysis_imp_ret #(rvfi_item, brv32p_cov) ret_imp;
  uvm_analysis_imp_obs #(irq_obs, brv32p_cov)   obs_imp;

  string hits_flags[5] = '{"nested", "after_mret", "other_pending", "mepc_halfword", "bursty"};
  int unsigned hits[string];
  string       all_bins[$];

  iclass_e s_cls, s_prev, s_res;
  hazard_e s_hz;
  icause_e s_cause;
  bit      s_nested, s_after_mret, s_other, s_half, s_bursty, s_resume_valid;
  int      s_prof;

  // classes that read no register: no data hazard is possible (a trapping load or store does read its base)
  static function bit hz_valid(iclass_e c, hazard_e h);
    if (h == HZ_NONE) return 1;
    if (c inside {IC_JAL, IC_MRET, IC_FENCE}) return 0;      // a trapping load or store still reads its operands
    return 1;
  endfunction
  // classes the interrupt cross leaves out: an interrupt cannot follow a trap or sit before the pass sequence's fence
  static function bit prev_valid(iclass_e c);  return !(c inside {IC_TRAP, IC_FENCE}); endfunction
  static function bit res_valid(iclass_e c);   return !(c inside {IC_FENCE, IC_MRET}); endfunction   // an mret runs with interrupts off

  covergroup cg_instr;
    option.per_instance = 1;
    cp_cls: coverpoint s_cls;
    cp_hz:  coverpoint s_hz;
    x_cls_hz: cross cp_cls, cp_hz {
      ignore_bins no_src = binsof(cp_cls) intersect {IC_JAL, IC_MRET, IC_FENCE} && !binsof(cp_hz) intersect {HZ_NONE};
    }
  endgroup

  covergroup cg_irq_res;
    option.per_instance = 1;
    cp_cause: coverpoint s_cause;
    cp_res:   coverpoint s_res  { ignore_bins none = {IC_FENCE, IC_MRET}; }
    x_cause_res:  cross cp_cause, cp_res;
  endgroup

  covergroup cg_irq;
    option.per_instance = 1;
    cp_cause: coverpoint s_cause;
    cp_prev:  coverpoint s_prev { ignore_bins none = {IC_TRAP, IC_FENCE}; }
    x_cause_prev: cross cp_cause, cp_prev;
    cp_nested:  coverpoint s_nested      { bins yes = {1}; }
    cp_aftmret: coverpoint s_after_mret  { bins yes = {1}; }
    cp_other:   coverpoint s_other       { bins yes = {1}; }
    cp_half:    coverpoint s_half        { bins yes = {1}; }
    cp_bursty:  coverpoint s_bursty      { bins yes = {1}; }
  endgroup

  covergroup cg_mem;
    option.per_instance = 1;
    cp_prof: coverpoint s_prof { bins p[] = {[0:3]}; }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ret_imp = new("ret_imp", this);
    obs_imp = new("obs_imp", this);
    cg_instr = new(); cg_irq = new(); cg_irq_res = new(); cg_mem = new();
    for (int c = 0; c <= int'(IC_FENCE); c++) begin
      iclass_e ce = iclass_e'(c);
      for (int h = 0; h <= int'(HZ_CSRUSE); h++) begin
        hazard_e he = hazard_e'(h);
        if (hz_valid(ce, he)) all_bins.push_back($sformatf("instr.%s.%s", ce.name(), he.name()));
      end
      for (int k = 0; k < 2; k++) begin
        icause_e ke = icause_e'(k);
        if (prev_valid(ce)) all_bins.push_back($sformatf("irq.%s.after.%s", ke.name(), ce.name()));
        if (res_valid(ce))  all_bins.push_back($sformatf("irq.%s.resume.%s", ke.name(), ce.name()));
      end
    end
    foreach (hits_flags[i]) all_bins.push_back({"irq.", hits_flags[i]});
    for (int p = 0; p < 4; p++) all_bins.push_back($sformatf("mem.profile.%0d", p));
    foreach (all_bins[i]) hits[all_bins[i]] = 0;
  endfunction
  function void hit(string key);
    if (!hits.exists(key)) `uvm_error("COV_BIN", $sformatf("hit on a bin that does not exist: %s", key))
    else hits[key]++;
  endfunction

  function void write_ret(rvfi_item it);
    s_cls = it.cls; s_hz = it.hz;
    cg_instr.sample();
    hit($sformatf("instr.%s.%s", it.cls.name(), it.hz.name()));
  endfunction

  function void write_obs(irq_obs o);
    s_cause = o.cause; s_prev = o.prev_cls; s_res = o.resume_cls;
    s_nested = o.nested; s_after_mret = o.after_mret; s_other = o.other_pending; s_half = o.mepc_half; s_bursty = o.bursty;
    if (prev_valid(o.prev_cls)) hit($sformatf("irq.%s.after.%s", o.cause.name(), o.prev_cls.name()));
    if (o.resume_valid && res_valid(o.resume_cls)) hit($sformatf("irq.%s.resume.%s", o.cause.name(), o.resume_cls.name()));
    if (o.nested) hit("irq.nested");
    if (o.after_mret) hit("irq.after_mret");
    if (o.other_pending) hit("irq.other_pending");
    if (o.mepc_half) hit("irq.mepc_halfword");
    if (o.bursty) hit("irq.bursty");
    cg_irq.sample();
    if (o.resume_valid) cg_irq_res.sample();
  endfunction

  function void sample_profile(int p);
    s_prof = p;
    cg_mem.sample();
    hit($sformatf("mem.profile.%0d", p));
  endfunction

  function void report_phase(uvm_phase phase);
    int unsigned nh = 0;
    string fn;
    int fd;
    foreach (all_bins[i]) if (hits[all_bins[i]] != 0) nh++;
    `uvm_info("COV", $sformatf("mirrored bins hit %0d of %0d; covergroups: instr %0.1f%% irq %0.1f%% irq_resume %0.1f%% mem %0.1f%%",
        nh, all_bins.size(), cg_instr.get_inst_coverage(), cg_irq.get_inst_coverage(), cg_irq_res.get_inst_coverage(), cg_mem.get_inst_coverage()), UVM_NONE)
    if ($value$plusargs("COVOUT=%s", fn)) begin
      fd = $fopen(fn, "w");
      foreach (all_bins[i]) $fwrite(fd, "%s %0d\n", all_bins[i], hits[all_bins[i]]);
      $fclose(fd);
    end
  endfunction
endclass
