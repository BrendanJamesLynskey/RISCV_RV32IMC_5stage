// ============================================================================
// brv32p_scoreboard.svh - checks every retirement against Spike's commit log, and every interrupt
// ============================================================================
// Reference: <prog>.ref, written by tests/uvm/ref/spike_ref.py from Spike's --log-commits for the SAME ELF. Spike
// runs the program with the interrupt environment switched off (the flag word irq_ctx[8] is 0 there), so its log is
// the program's own instruction stream. The core's retirement stream is that stream with interrupt handlers
// spliced in. The scoreboard separates the two by the RVFI intr flag (handler starts) and the handler's mret
// (handler ends), compares the program part with Spike instruction by instruction, and checks the handler part
// and the splice points itself:
//   at an interrupt   the first handler instruction is at mtvec; the handler's `csrr mepc` equals the next pc of
//                     the instruction retired just before (for the program part that is Spike's next pc); the
//                     handler's `csrr mcause` agrees with the cause the core took, which must be a source that was
//                     really asserted (an external request needs a pin edge the agent made and no W1C since;
//                     a timer one needs a timer re-arm), and the external source wins when both are pending;
//   at the mret       the next pc is the pc the interrupt saved;
//   at the end        the handler's own counters in memory equal the interrupts the scoreboard counted.
// Everything else: order is consecutive, pc follows pc_wdata, x0 is not written, a trapping instruction retires
// without effect and goes to mtvec, a 16-bit instruction reports a 16-bit encoding.
typedef struct {
  bit [31:0] pc, insn, rdval, st_addr, st_val, ld_addr;
  bit [4:0]  rd;
  bit [2:0]  st_n;
  bit        rd_masked, has_ld;
} ref_rec_t;

// How long an interrupt may wait before it counts as lost: a handler with memory wait states keeps interrupts off for
// about a thousand clocks (about a dozen uncached accesses, each up to a hundred clocks), and one can queue behind another
localparam longint unsigned LOST_AFTER = 4000;
localparam longint unsigned END_LOST_AFTER = 2000;   // at the end of the program: the longest masked stretch seen is about 1,100 clocks

typedef struct {
  bit [31:0] mepc;
  icause_e   cause;
  longint unsigned take_cycle;
} ictx_t;

`uvm_analysis_imp_decl(_rvfi)
`uvm_analysis_imp_decl(_irq)

class brv32p_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(brv32p_scoreboard)
  uvm_analysis_imp_rvfi #(rvfi_item, brv32p_scoreboard) rvfi_imp;
  uvm_analysis_imp_irq  #(irq_event, brv32p_scoreboard) irq_imp;
  uvm_analysis_port #(rvfi_item) retire_ap;
  uvm_analysis_port #(irq_obs)   obs_ap;
  virtual mem_if mvif;
  uvm_event done_ev;

  // reference
  ref_rec_t refq[$];
  int       ref_idx;
  string    ref_file;
  bit [31:0] tohost, mtvec_pc, init_lo, init_hi, ctx_addr, flag_pc;
  bit        have_ref;

  // state
  rvfi_item prev;
  longint unsigned last_order;
  bit        any_seen;
  ictx_t     stack[$];
  irq_event  take_q[$];
  longint unsigned edge_q[$];
  longint unsigned untaken_q[$];     // pin edges the core has not yet taken an interrupt for (liveness)
  longint unsigned last_clear_cycle;
  bit        gpio_en;
  longint unsigned gpio_en_cycle;
  int        timer_arms;
  irq_obs    open_obs;
  irq_obs    pending_obs[$];
  bit [31:0] since_ret = 1000;
  rvfi_item  hist1, hist2;
  bit        finished;
  int        trace_fd;
  bit        timer_armed, lost_ext_reported, lost_timer_reported;
  longint unsigned timer_arm_cycle;
  bit [31:0] timer_period;

  // statistics
  int n_main, n_init, n_handler, n_trap, n_loads, n_stores, n_nested_max;
  int n_int[2];          // by cause
  int n_nested;
  int n_errors;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    rvfi_imp = new("rvfi_imp", this);
    irq_imp  = new("irq_imp", this);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    retire_ap = new("retire_ap", this);
    obs_ap    = new("obs_ap", this);
    if (!uvm_config_db#(virtual mem_if)::get(this, "", "mem_vif", mvif)) `uvm_fatal("NOVIF", "mem_vif not set")
    done_ev = uvm_event_pool::get_global_pool().get("prog_done");
    begin string tf; if ($value$plusargs("RVTRACE=%s", tf)) trace_fd = $fopen(tf, "w"); end
  endfunction

  // ---- reference loading: the symbols and the Spike log
  function void load_reference(string refpath, string symspath);
    int fd, n;
    string line, name;
    bit [31:0] addr;
    ref_rec_t r;
    bit [31:0] pc, insn, rdv, sta, stv, lda;
    int rd, stn, mk, hld;
    ref_file = refpath;
    fd = $fopen(symspath, "r");
    if (fd == 0) `uvm_fatal("SYMS", $sformatf("cannot open %s", symspath))
    while ($fscanf(fd, "%s %h\n", name, addr) == 2) begin
      case (name)
        "tohost":         tohost = addr;
        "rnd_trap":       mtvec_pc = addr;
        "irq_init_start": init_lo = addr;
        "irq_init_end":   init_hi = addr;
        "irq_flag_load":  flag_pc = addr;
        "irq_ctx":        ctx_addr = addr;
        default: ;
      endcase
    end
    $fclose(fd);
    fd = $fopen(refpath, "r");
    if (fd == 0) `uvm_fatal("REF", $sformatf("cannot open %s", refpath))
    // R pc insn rd rdval rdmask stn staddr stval hasld ldaddr
    while ($fscanf(fd, "R %h %h %h %h %h %h %h %h %h %h\n", pc, insn, rd, rdv, mk, stn, sta, stv, hld, lda) == 10) begin
      r.pc = pc; r.insn = insn; r.rd = rd; r.rdval = rdv; r.rd_masked = mk[0]; r.st_n = stn; r.st_addr = sta; r.st_val = stv;
      r.has_ld = hld[0]; r.ld_addr = lda;
      refq.push_back(r);
    end
    $fclose(fd);
    have_ref = 1;
    `uvm_info("SB", $sformatf("reference: %0d Spike records from %s; tohost=%08h mtvec=%08h init=[%08h,%08h) ctx=%08h", refq.size(), refpath, tohost, mtvec_pc, init_lo, init_hi, ctx_addr), UVM_LOW)
  endfunction

  function void err(string id, string msg, rvfi_item it = null);
    n_errors++;
    if (it != null) `uvm_error(id, {msg, "\n    ", it.convert2string()})
    else `uvm_error(id, msg)
  endfunction

  // ---- interrupt line events
  function void write_irq(irq_event ev);
    if (trace_fd != 0) $fwrite(trace_fd, "%0d EVENT %s %s\n", ev.cycle, ev.kind.name(), ev.line.name());
    case (ev.kind)
      irq_event::PIN_EDGE: begin edge_q.push_back(ev.cycle); untaken_q.push_back(ev.cycle); end
      irq_event::TAKE:     begin take_q.push_back(ev); if (ev.line == CAUSE_EXT) untaken_q.delete(); end
    endcase
  endfunction

  // the external request that is still pending at cycle t (an edge at least 3 clocks old, not cleared since)
  function bit ext_pending_at(longint unsigned t, int unsigned min_age, bit strict_after_clear);
    foreach (edge_q[i])
      if (edge_q[i] + min_age <= t && (!strict_after_clear || (edge_q[i] > last_clear_cycle && gpio_en && edge_q[i] > gpio_en_cycle)))
        return 1;
    return 0;
  endfunction

  function bit is_csr_read(rvfi_item it, bit [11:0] csr);
    return !it.is16() && it.insn[6:0] == 7'b1110011 && it.insn[14:12] == 3'b010 && it.insn[19:15] == 5'd0 && it.insn[31:20] == csr;
  endfunction

  function int ctz4(bit [3:0] m);
    for (int i = 0; i < 4; i++) if (m[i]) return i;
    return 0;
  endfunction
  function int popc4(bit [3:0] m); return m[0] + m[1] + m[2] + m[3]; endfunction

  // ---- one retired instruction
  function void write_rvfi(rvfi_item it);
    bit taken, handler_rec;
    ictx_t cx;
    if (finished) return;
    // ---- RVFI consistency
    if (any_seen && it.order != last_order + 1) err("RVFI_ORDER", $sformatf("order %0d after %0d", it.order, last_order), it);
    last_order = it.order; any_seen = 1;
    if (it.pc_rdata[0]) err("RVFI_PC", "odd pc", it);
    if (it.is16() && it.insn[31:16] != 16'b0) err("RVFI_INSN", "16-bit instruction with upper half set", it);
    if (it.rd_addr == 0 && it.rd_wdata != 0) err("RVFI_X0", "rd_wdata set with rd = x0", it);
    if (it.trap && (it.rd_addr != 0 || it.mem_wmask != 0 || it.mem_rmask != 0)) err("RVFI_TRAP", "a trapping instruction has an effect", it);
    if (it.trap && it.pc_wdata != mtvec_pc) err("TRAP_VECTOR", $sformatf("trap goes to %08h, mtvec is %08h", it.pc_wdata, mtvec_pc), it);
    taken = !it.trap && (it.pc_wdata != it.fall_through());
    it.cls = classify(it.insn, taken, it.trap);
    if (!it.trap && it.cls != IC_BR_T && it.cls != IC_JAL && it.cls != IC_JALR && it.cls != IC_MRET && it.pc_wdata != it.fall_through())
      err("RVFI_NPC", "pc_wdata is not the fall-through for a non-branch", it);
    // ---- hazard relative to the previous retired instructions
    it.hz = HZ_NONE;
    if (hist1 != null && hist1.rd_addr != 0 && (it.rs1_addr == hist1.rd_addr || it.rs2_addr == hist1.rd_addr))
      it.hz = (hist1.cls == IC_LOAD) ? HZ_LOADUSE : (hist1.cls == IC_MUL || hist1.cls == IC_DIV) ? HZ_MULUSE :
              (hist1.cls == IC_CSR) ? HZ_CSRUSE : HZ_RAW1;
    else if (hist2 != null && hist2.rd_addr != 0 && (it.rs1_addr == hist2.rd_addr || it.rs2_addr == hist2.rd_addr))
      it.hz = HZ_RAW2;

    // ---- the splice points
    if (it.intr) begin
      irq_event tk;
      if (take_q.size() == 0) begin err("IRQ_NOTAKE", "RVFI intr with no interrupt taken by the core", it); end
      else begin
        tk = take_q.pop_front();
        cx.mepc = (prev != null) ? prev.pc_wdata : 32'hx;
        cx.cause = tk.line; cx.take_cycle = tk.cycle;
        if (it.pc_rdata != mtvec_pc) err("IRQ_ENTRY", $sformatf("handler entry at %08h, mtvec is %08h", it.pc_rdata, mtvec_pc), it);
        // legality of the cause
        if (tk.line == CAUSE_EXT) begin
          if (!ext_pending_at(tk.cycle, 0, 0)) err("IRQ_SPURIOUS_EXT", $sformatf("external interrupt taken at cycle %0d with no pin edge pending", tk.cycle), it);
        end else begin
          if (n_int[CAUSE_TIMER] + 1 > timer_arms) err("IRQ_SPURIOUS_TIMER", $sformatf("timer interrupt %0d with only %0d re-arms", n_int[CAUSE_TIMER] + 1, timer_arms), it);
          if (tk.meie && ext_pending_at(tk.cycle, 8, 1)) err("IRQ_PRIORITY", "timer interrupt taken while an external request was pending and enabled", it);
        end
        // observation for coverage
        open_obs = irq_obs::type_id::create("obs");
        open_obs.cause = tk.line;
        open_obs.prev_cls = (prev != null) ? prev.cls : IC_ALU;
        open_obs.nested = (stack.size() > 0);
        open_obs.after_mret = (prev != null && prev.cls == IC_MRET);
        open_obs.other_pending = tk.other_line;
        open_obs.mepc_half = cx.mepc[1];
        open_obs.bursty = (since_ret < 40);
        if (stack.size() > n_nested_max) n_nested_max = stack.size();
        if (stack.size() > 0) n_nested++;
        stack.push_back(cx);
        n_int[tk.line]++;
        if (tk.line == CAUSE_TIMER) timer_armed = 0;
      end
    end else if (prev != null && it.pc_rdata != prev.pc_wdata) begin
      err("RVFI_PC_CONTINUITY", $sformatf("pc %08h follows an instruction whose next pc is %08h", it.pc_rdata, prev.pc_wdata), it);
    end

    handler_rec = (stack.size() > 0);
    it.depth = stack.size();

    if (handler_rec) begin
      cx = stack[$];
      n_handler++;
      if (is_csr_read(it, 12'h341) && it.rd_addr != 0 && it.rd_wdata != cx.mepc)
        err("IRQ_MEPC", $sformatf("handler reads mepc = %08h, the interrupted instruction's pc is %08h (Spike's next pc for the program part)", it.rd_wdata, cx.mepc), it);
      if (is_csr_read(it, 12'h342) && it.rd_addr != 0 && it.rd_wdata != {1'b1, 26'b0, (cx.cause == CAUSE_EXT) ? 5'd11 : 5'd7})
        err("IRQ_MCAUSE", $sformatf("handler reads mcause = %08h, the core took cause %s", it.rd_wdata, cx.cause.name()), it);
      if (it.cls == IC_MRET) begin
        if (it.pc_wdata != cx.mepc) err("IRQ_MRET", $sformatf("mret returns to %08h, the interrupt saved %08h", it.pc_wdata, cx.mepc), it);
        void'(stack.pop_back());
        if (stack.size() == 0) since_ret = 0;
        if (open_obs != null) begin
          // the observation of the interrupt that just returned is completed by the next retirement
          pending_obs.push_back(open_obs);
        end
        open_obs = null;
      end
    end else begin
      // the program part: complete the observations of handlers that just returned
      while (pending_obs.size() > 0) begin
        irq_obs o = pending_obs.pop_front();
        o.resume_cls = it.cls; o.resume_valid = 1;
        obs_ap.write(o);
      end
      since_ret++;
      if (it.pc_rdata >= init_lo && it.pc_rdata < init_hi && init_hi != 0) n_init++;
      else compare_with_spike(it);
    end
    // observations of interrupts that were followed at once by another one
    if (it.intr && pending_obs.size() > 0) begin
      while (pending_obs.size() > 0) begin
        irq_obs o = pending_obs.pop_front();
        o.resume_valid = 0;
        obs_ap.write(o);
      end
    end

    // ---- liveness: a request that was never taken is a lost interrupt
    if (!lost_ext_reported && gpio_en && untaken_q.size() > 0)
      foreach (untaken_q[i])
        if (untaken_q[i] > last_clear_cycle && untaken_q[i] > gpio_en_cycle && it.cycle > untaken_q[i] + LOST_AFTER) begin
          lost_ext_reported = 1;
          err("IRQ_LOST_EXT", $sformatf("external request made at cycle %0d has not been taken at cycle %0d", untaken_q[i], it.cycle), it);
          break;
        end
    if (!lost_timer_reported && timer_armed && it.cycle > timer_arm_cycle + timer_period + LOST_AFTER) begin
      lost_timer_reported = 1;
      err("IRQ_LOST_TIMER", $sformatf("timer armed at cycle %0d for %0d clocks has not interrupted at cycle %0d", timer_arm_cycle, timer_period, it.cycle), it);
    end

    // ---- peripheral models from the stores that retire
    if (it.mem_wmask != 0) begin
      bit [31:0] a = it.mem_addr + ctz4(it.mem_wmask);
      bit [31:0] v = it.mem_wdata >> (8 * ctz4(it.mem_wmask));
      if (a == 32'h2000_000C) begin gpio_en = v[0]; if (v[0]) gpio_en_cycle = it.cycle; end
      if (a == 32'h2000_0010 && v[0]) begin
        longint unsigned now = it.cycle;
        last_clear_cycle = now;
        for (int i = edge_q.size() - 1; i >= 0; i--) if (edge_q[i] + 12 <= now) edge_q.delete(i);
      end
      if (a == 32'h2000_020C) begin timer_arms++; timer_armed = 1; timer_arm_cycle = it.cycle; end
      if (a == 32'h2000_0208) begin timer_period = v; timer_arm_cycle = it.cycle; end
      if (a == 32'h2000_0200 && !v[0]) timer_armed = 0;
    end
    if (it.mem_wmask != 0) n_stores++;
    if (it.mem_rmask != 0) n_loads++;
    if (it.trap) n_trap++;

    // ---- the end of the program: the store of 1 to tohost
    if (it.mem_wmask != 0 && it.mem_addr == tohost && !handler_rec) begin
      if (it.mem_wdata != 32'd1) err("PROG_FAIL", $sformatf("program reports failure code %0d", it.mem_wdata >> 1), it);
      end_of_program(it.cycle);
    end

    if (trace_fd != 0) $fwrite(trace_fd, "%0d d%0d %s\n", it.cycle, it.depth, it.convert2string());
    retire_ap.write(it);
    hist2 = hist1; hist1 = it; prev = it;
  endfunction

  // ---- program part: against Spike
  function void compare_with_spike(rvfi_item it);
    ref_rec_t r;
    if (it.trap) return;                     // Spike's log has no line for an instruction that traps
    if (!have_ref) return;
    if (ref_idx >= refq.size()) begin err("SPIKE_EXTRA", "the core retires more instructions than Spike's log holds", it); return; end
    r = refq[ref_idx++];
    n_main++;
    if (it.pc_rdata != r.pc) begin
      err("SPIKE_PC", $sformatf("pc %08h, Spike %08h (ref #%0d)", it.pc_rdata, r.pc, ref_idx - 1), it);
      return;
    end
    if ((it.is16() ? {16'b0, it.insn[15:0]} : it.insn) != r.insn)
      err("SPIKE_INSN", $sformatf("encoding %08h, Spike %08h (ref #%0d)", it.insn, r.insn, ref_idx - 1), it);
    if (r.rd != 0) begin
      if (it.rd_addr != r.rd) err("SPIKE_RD", $sformatf("writes x%0d, Spike writes x%0d", it.rd_addr, r.rd), it);
      else if (!r.rd_masked && !(flag_pc != 0 && it.pc_rdata == flag_pc) && it.rd_wdata != r.rdval) err("SPIKE_RDVAL", $sformatf("x%0d = %08h, Spike %08h", r.rd, it.rd_wdata, r.rdval), it);
    end else if (it.rd_addr != 0) err("SPIKE_RD", $sformatf("writes x%0d, Spike writes nothing", it.rd_addr), it);
    if (r.st_n != 0) begin
      int lane = ctz4(it.mem_wmask);
      bit [31:0] msk = (r.st_n == 4) ? 32'hFFFF_FFFF : ((32'd1 << (8 * r.st_n)) - 1);
      if (popc4(it.mem_wmask) != r.st_n || it.mem_addr + lane != r.st_addr || ((it.mem_wdata >> (8 * lane)) & msk) != r.st_val)
        err("SPIKE_STORE", $sformatf("store %0d bytes at %08h = %08h, Spike %0d bytes at %08h = %08h", popc4(it.mem_wmask), it.mem_addr + lane,
            (it.mem_wdata >> (8 * lane)) & msk, r.st_n, r.st_addr, r.st_val), it);
    end else if (it.mem_wmask != 0) err("SPIKE_STORE", "the core stores, Spike does not", it);
    if (r.has_ld) begin
      if (it.mem_rmask == 0 || it.mem_addr + ctz4(it.mem_rmask) != r.ld_addr)
        err("SPIKE_LOAD", $sformatf("load at %08h (mask %b), Spike loads at %08h", it.mem_addr + ctz4(it.mem_rmask), it.mem_rmask, r.ld_addr), it);
    end else if (it.mem_rmask != 0 && !it.trap) err("SPIKE_LOAD", "the core loads, Spike does not", it);
  endfunction

  function void end_of_program(longint unsigned now);
    bit [31:0] c0, c1;
    finished = 1;
    // requests still waiting when the program ends: a short program may end before LOST_AFTER has passed
    if (!lost_ext_reported && gpio_en)
      foreach (untaken_q[i])
        if (untaken_q[i] > last_clear_cycle && untaken_q[i] > gpio_en_cycle && now > untaken_q[i] + END_LOST_AFTER) begin
          err("IRQ_LOST_EXT", $sformatf("external request made at cycle %0d was never taken (program ended at cycle %0d)", untaken_q[i], now));
          break;
        end
    if (!lost_timer_reported && timer_armed && now > timer_arm_cycle + timer_period + END_LOST_AFTER)
      err("IRQ_LOST_TIMER", $sformatf("timer armed at cycle %0d for %0d clocks never interrupted (program ended at cycle %0d)", timer_arm_cycle, timer_period, now));
    if (have_ref && ref_idx != refq.size())
      err("SPIKE_SHORT", $sformatf("program ended after %0d instructions, Spike's log has %0d", ref_idx, refq.size()));
    if (stack.size() != 0) err("IRQ_OPEN", $sformatf("program ended inside %0d open handlers", stack.size()));
    if (take_q.size() != 0) err("IRQ_UNMATCHED", $sformatf("%0d interrupts taken with no handler start retired", take_q.size()));
    if (ctx_addr != 0) begin
      c0 = mvif.peek(ctx_addr); c1 = mvif.peek(ctx_addr + 4);
      if (c0 != n_int[CAUSE_TIMER]) err("IRQ_COUNT_TIMER", $sformatf("handler counted %0d timer interrupts, the scoreboard %0d", c0, n_int[CAUSE_TIMER]));
      if (c1 != n_int[CAUSE_EXT])   err("IRQ_COUNT_EXT", $sformatf("handler counted %0d external interrupts, the scoreboard %0d", c1, n_int[CAUSE_EXT]));
    end
    done_ev.trigger();
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("SB_SUMMARY", $sformatf("program=%0d compared_with_spike=%0d init=%0d handler=%0d traps=%0d timer_irqs=%0d ext_irqs=%0d nested=%0d max_depth=%0d loads=%0d stores=%0d scoreboard_errors=%0d finished=%0b",
        n_main + n_trap, n_main, n_init, n_handler, n_trap, n_int[CAUSE_TIMER], n_int[CAUSE_EXT], n_nested, n_nested_max + 1, n_loads, n_stores, n_errors, finished), UVM_NONE)
    if (!finished) `uvm_error("SB_NOEND", "the program never reached its tohost store")
  endfunction
endclass
