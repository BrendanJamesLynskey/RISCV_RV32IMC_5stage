// ============================================================================
// brv32p_agents.svh - the agents: RVFI (passive), interrupt, memory, program loader
// ============================================================================

// ---------------------------------------------------------------- RVFI monitor (passive agent)
class rvfi_monitor extends uvm_monitor;
  `uvm_component_utils(rvfi_monitor)
  virtual rvfi_if vif;
  uvm_analysis_port #(rvfi_item) ap;
  longint unsigned cycle;
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ap = new("ap", this);
    if (!uvm_config_db#(virtual rvfi_if)::get(this, "", "rvfi_vif", vif)) `uvm_fatal("NOVIF", "rvfi_vif not set")
  endfunction
  task run_phase(uvm_phase phase);
    forever begin
      @(vif.cb);
      cycle++;
      if (vif.rst_n && vif.cb.valid === 1'b1) begin
        rvfi_item t = rvfi_item::type_id::create("t");
        t.cycle = cycle;           t.order = vif.cb.order;      t.insn = vif.cb.insn;
        t.pc_rdata = vif.cb.pc_rdata; t.pc_wdata = vif.cb.pc_wdata;
        t.rd_addr = vif.cb.rd_addr;   t.rd_wdata = vif.cb.rd_wdata;
        t.rs1_addr = vif.cb.rs1_addr; t.rs2_addr = vif.cb.rs2_addr;
        t.rs1_rdata = vif.cb.rs1_rdata; t.rs2_rdata = vif.cb.rs2_rdata;
        t.mem_addr = vif.cb.mem_addr; t.mem_rmask = vif.cb.mem_rmask; t.mem_wmask = vif.cb.mem_wmask;
        t.mem_rdata = vif.cb.mem_rdata; t.mem_wdata = vif.cb.mem_wdata;
        t.trap = vif.cb.trap; t.intr = vif.cb.intr;
        if (vif.cb.mode !== 2'd3 || vif.cb.ixl !== 2'd1 || vif.cb.halt !== 1'b0)
          `uvm_error("RVFI_CONST", $sformatf("mode=%0d ixl=%0d halt=%0b: expected 3, 1, 0", vif.cb.mode, vif.cb.ixl, vif.cb.halt))
        ap.write(t);
      end
    end
  endtask
endclass

class rvfi_agent extends uvm_agent;
  `uvm_component_utils(rvfi_agent)
  rvfi_monitor mon;
  uvm_analysis_port #(rvfi_item) ap;
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    mon = rvfi_monitor::type_id::create("mon", this);
    ap = new("ap", this);
  endfunction
  function void connect_phase(uvm_phase phase); mon.ap.connect(ap); endfunction
endclass

// ---------------------------------------------------------------- interrupt agent
class irq_sequencer extends uvm_sequencer #(irq_item);
  `uvm_component_utils(irq_sequencer)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
endclass

// Pulses GPIO pin 0 on the sequence's schedule. A `react` item waits until the core has taken an interrupt, then
// counts its gap from that moment: the way to land an external request inside a timer handler (nested interrupt),
// right at its mret, or just after it.
class irq_driver extends uvm_driver #(irq_item);
  `uvm_component_utils(irq_driver)
  virtual irq_if  vif;
  virtual rvfi_if rvif;
  uvm_analysis_port #(irq_event) ap;
  longint unsigned cycle;
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ap = new("ap", this);
    if (!uvm_config_db#(virtual irq_if)::get(this, "", "irq_vif", vif)) `uvm_fatal("NOVIF", "irq_vif not set")
    if (!uvm_config_db#(virtual rvfi_if)::get(this, "", "rvfi_vif", rvif)) `uvm_fatal("NOVIF", "rvfi_vif not set")
  endfunction
  task run_phase(uvm_phase phase);
    irq_event ev;
    fork forever begin @(vif.cb); cycle++; end join_none
    wait (vif.rst_n === 1'b1);
    forever begin
      seq_item_port.get_next_item(req);
      if (req.react) begin
        // wait for the next interrupt the core takes
        do @(vif.cb); while (!(vif.cb.irq_take === 1'b1));
      end
      repeat (req.gap) @(vif.cb);
      vif.cb.ext_pin <= 1'b1;
      ev = irq_event::type_id::create("ev");
      ev.kind = irq_event::PIN_EDGE; ev.line = CAUSE_EXT; ev.cycle = cycle + 1;
      ap.write(ev);
      repeat (req.width) @(vif.cb);
      vif.cb.ext_pin <= 1'b0;
      seq_item_port.item_done();
    end
  endtask
endclass

// Watches the core's interrupt inputs and the cycle it takes one
class irq_monitor extends uvm_monitor;
  `uvm_component_utils(irq_monitor)
  virtual irq_if vif;
  uvm_analysis_port #(irq_event) ap;
  longint unsigned cycle;
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ap = new("ap", this);
    if (!uvm_config_db#(virtual irq_if)::get(this, "", "irq_vif", vif)) `uvm_fatal("NOVIF", "irq_vif not set")
  endfunction
  task run_phase(uvm_phase phase);
    irq_event ev;
    forever begin
      @(vif.cb);
      cycle++;
      if (vif.rst_n && vif.cb.irq_take === 1'b1) begin
        ev = irq_event::type_id::create("ev");
        ev.kind = irq_event::TAKE; ev.cycle = cycle; ev.meie = vif.cb.mie_meie;
        ev.other_line = (ev.line == CAUSE_EXT) ? (vif.cb.core_timer_irq === 1'b1 && vif.cb.mie_mtie === 1'b1) : (vif.cb.core_ext_irq === 1'b1 && vif.cb.mie_meie === 1'b1);
        ev.line = (vif.cb.irq_code == 5'd11) ? CAUSE_EXT : CAUSE_TIMER;
        ap.write(ev);
      end
    end
  endtask
endclass

class irq_agent extends uvm_agent;
  `uvm_component_utils(irq_agent)
  irq_sequencer sqr;
  irq_driver    drv;
  irq_monitor   mon;
  uvm_analysis_port #(irq_event) ap;
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    sqr = irq_sequencer::type_id::create("sqr", this);
    drv = irq_driver::type_id::create("drv", this);
    mon = irq_monitor::type_id::create("mon", this);
    ap  = new("ap", this);
  endfunction
  function void connect_phase(uvm_phase phase);
    drv.seq_item_port.connect(sqr.seq_item_export);
    drv.ap.connect(ap);
    mon.ap.connect(ap);
  endfunction
endclass

// ---------------------------------------------------------------- memory agent
class mem_sequencer extends uvm_sequencer #(mem_cfg_item);
  `uvm_component_utils(mem_sequencer)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
endclass

// Applies each item's wait-state ranges to the SRAM slave for `hold` clocks
class mem_driver extends uvm_driver #(mem_cfg_item);
  `uvm_component_utils(mem_driver)
  virtual mem_if vif;
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual mem_if)::get(this, "", "mem_vif", vif)) `uvm_fatal("NOVIF", "mem_vif not set")
  endfunction
  task run_phase(uvm_phase phase);
    forever begin
      seq_item_port.get_next_item(req);
      vif.set_wait(req.acc_min, req.acc_max, req.resp_min, req.resp_max);
      repeat (req.hold) @(posedge vif.clk);
      seq_item_port.item_done();
    end
  endtask
endclass

class mem_agent extends uvm_agent;
  `uvm_component_utils(mem_agent)
  mem_sequencer sqr;
  mem_driver    drv;
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    sqr = mem_sequencer::type_id::create("sqr", this);
    drv = mem_driver::type_id::create("drv", this);
  endfunction
  function void connect_phase(uvm_phase phase); drv.seq_item_port.connect(sqr.seq_item_export); endfunction
endclass

// ---------------------------------------------------------------- program loader agent (instruction stimulus)
class prog_sequencer extends uvm_sequencer #(prog_item);
  `uvm_component_utils(prog_sequencer)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
endclass

// Loads the program image (a V2 random program, built by run_uvm.sh) into the memory model and patches the
// interrupt environment into the program's irq_ctx block before reset ends.
class prog_driver extends uvm_driver #(prog_item);
  `uvm_component_utils(prog_driver)
  virtual mem_if vif;
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual mem_if)::get(this, "", "mem_vif", vif)) `uvm_fatal("NOVIF", "mem_vif not set")
  endfunction
  task run_phase(uvm_phase phase);
    #1;                              // after the memory model's own initial block
    forever begin
      seq_item_port.get_next_item(req);
      vif.load_hex(req.hex);
      if (req.ctx_addr != 0) begin
        vif.poke(req.ctx_addr + 4*8,  req.irq_on ? 32'd1 : 32'd0);
        vif.poke(req.ctx_addr + 4*9,  req.mie);
        vif.poke(req.ctx_addr + 4*10, req.nested_iters);
        foreach (req.periods[i]) vif.poke(req.ctx_addr + 4*(16 + i), req.periods[i]);
        vif.poke(req.ctx_addr + 4*(16 + req.periods.size()), 32'd0);
      end
      `uvm_info("PROG", $sformatf("loaded %s; irq %0b mie=%03h nested=%0d periods=%0d", req.hex, req.irq_on, req.mie, req.nested_iters, req.periods.size()), UVM_LOW)
      seq_item_port.item_done();
    end
  endtask
endclass

class prog_agent extends uvm_agent;
  `uvm_component_utils(prog_agent)
  prog_sequencer sqr;
  prog_driver    drv;
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    sqr = prog_sequencer::type_id::create("sqr", this);
    drv = prog_driver::type_id::create("drv", this);
  endfunction
  function void connect_phase(uvm_phase phase); drv.seq_item_port.connect(sqr.seq_item_export); endfunction
endclass
