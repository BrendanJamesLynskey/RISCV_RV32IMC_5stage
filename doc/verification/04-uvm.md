# A UVM environment for the whole core, in xsim

This walkthrough is stage V4 of the verification track. V1 proved the retire stream, V2 threw random programs at it in
lockstep with Spike. V4 builds what a verification team would call the real testbench: a UVM 1.2 environment
around the whole SoC, with agents that drive the things V2 could not (random memory wait states, interrupts), a
scoreboard that checks every retirement against Spike, and functional coverage that crosses instruction classes with
hazards and with the moment an interrupt arrives. The course part to read alongside it is Part 4 (UVM), and 2.4 for
scoreboards.

**It runs locally only.** UVM needs a simulator that supports it; this repository's CI uses Icarus and Verilator, and
the simulator here is Vivado's xsim (2025.2, UVM 1.2 built in: `-L uvm`). GitHub's runners have no Vivado. The evidence is
therefore the script and the logs committed under `tests/uvm/logs/`, not a CI job. Rerun them with:

```bash
tests/uvm/run_uvm.sh                              # the regression (6 seeds x 7 tests), about 25 minutes
tests/uvm/run_uvm.sh --seeds 3 --tests t_irq_nested   # one test on one program
```

It is a heavy job (xelab and xsim use over a gigabyte). On the shared workstation take a slot first.

## 1. What the environment is

```
tb_uvm_top
 |-- brv32p_soc (unchanged RTL, -d RISCV_FORMAL) ---- RVFI port read by hierarchical reference
 |     `-- axi_sram  <-- replaced by tests/uvm/dut/axi_sram_uvm.sv (random wait states, backdoor)
 |-- rvfi_if  irq_if  mem_if                          the three interfaces
 `-- run_test()
brv32p_env
 |-- rvfi_agent  (passive)  rvfi_monitor        every retired instruction  -->  scoreboard
 |-- irq_agent   irq_sequencer, irq_driver      pulses GPIO pin 0 at constrained-random times
 |                irq_monitor                   the core's inputs and the clock it takes an interrupt on
 |-- mem_agent   mem_sequencer, mem_driver      wait-state ranges for the AXI memory slave, changed during the run
 |-- prog_agent  prog_sequencer, prog_driver    loads a V2 program, patches the interrupt environment into it
 |-- brv32p_scoreboard                           Spike comparison + interrupt checks
 `-- brv32p_cov                                  covergroups and mirrored counters
```

The design under test is the SoC exactly as it is built for the board, except for one module: the SRAM. The bench compiles
`tests/uvm/dut/axi_sram_uvm.sv` instead of `rtl/bus/axi_sram.v`. It has the same name and ports, so the SoC does not know,
and it holds `READY` back and delays the response by a random number of clocks (zero reproduces the original
handshakes). This is the "instruction/data memory AXI slave agent" of the plan: the caches' fills and the data port see
a slow, jittery memory, which the Icarus tests never did.

### Why the RVFI port, and why the retirement is where the scoreboard compares

RVFI (V1) reports each instruction when it retires: the register it wrote, the memory it accessed, and the next pc. That is the
architectural view and the only one a software model like Spike has. Comparing at the bus would mix in cache behaviour,
write buffering and speculative fetch. Comparing at retirement answers one question: did the core do what the
instruction set says, in order, for the instructions it chose to commit? Everything below the retirement (cache fills,
wait states, stalls) shows up only as time, which is what the memory agent varies.

## 2. UVM in this bench

**Class hierarchy.** Components (`uvm_component`) exist for the whole run and form a tree built in `build_phase`:
test, env, agents, drivers, monitors, scoreboard. Objects (`uvm_object`, `uvm_sequence_item`) are created and thrown
away: a retired instruction (`rvfi_item`), a pin pulse (`irq_item`), a memory configuration (`mem_cfg_item`), a program
(`prog_item`), the randomised plan of a run (`irq_plan`).

**Phases.** `build_phase` creates children and fetches interfaces from the config database (top-down); `connect_phase`
wires the analysis ports (monitor to scoreboard, scoreboard to coverage); `start_of_simulation_phase` is where `brv32p_env`
loads Spike's reference (`+REF`, `+SYMS`); `run_phase` is the only one that takes time: the test raises an objection,
starts the virtual sequence, waits for the program's store to `tohost` (or a timeout) and drops the objection;
`report_phase` prints the scoreboard and coverage summaries that `run_uvm.sh` reads.

**config_db.** `tb_uvm_top` stores the three virtual interfaces under the names `rvfi_vif`, `irq_vif` and `mem_vif`;
each component fetches the ones it needs in `build_phase`. Nothing in the classes names a signal.

**Factory.** Every class is registered (`uvm_component_utils`, `uvm_object_utils`) and created with `type_id::create`,
so a test can swap a class without editing the code that creates it. Exercise 2 does this for an error-injecting
driver.

**Sequences and the virtual sequence.** A sequence generates items for one sequencer. `prog_seq` builds the program item,
`irq_ext_seq` the external requests, `mem_cfg_seq` the wait-state profile. They belong to three different sequencers, so
`brv32p_vseq` (a virtual sequence, holding the three sequencer handles) starts them in the right order: load the program
before the core leaves reset, then the memory and interrupt schedules in parallel. The interrupt `react` item shows
why sequencing matters: it waits for the core to take an interrupt and counts its gap from that moment, which is the only
way to land a request inside a handler.

**Randomisation.** `irq_plan` is a class with `rand` fields and constraints (which sources, nested or not, timer period
range, how many external requests, memory profile). A test narrows it with an inline `with {...}` (`t_irq_nested`,
`t_irq_storm`). `-sv_seed` selects the random stream, and a seed reproduces a run exactly.

## 3. How an interrupt is made and checked

The core's interrupt inputs are the SoC's timer and the GPIO block (or the UART): the agent cannot wiggle
`core.ext_irq` and keep the design honest. So the agent drives what a board drives.

- **External:** `irq_driver` pulses `gpio_in[0]` (2 to 5 clocks). The GPIO block sets a pending bit on the rising edge and the
  core's `ext_irq` rises; the handler clears the bit by writing 1 to it. The sequence draws the gaps; a `react` item counts its gap
  from the next interrupt the core takes.
- **Timer:** the SoC timer is programmed by the program itself. The sequence draws a table of compare values (timer periods)
  and the loader writes it into the program's `irq_ctx` block; the timer interrupt handler re-arms the timer with the next one.
  The interrupt times are therefore random but come from the table, not from the pins.

The V2 generator gained an `--irq` option (`tests/random/gen_random.py <seed> 60 --irq`). The program it writes has,
beside the usual blocks, an initialisation block that runs **only if a flag word in memory is non-zero**, and a handler
(`rnd_irq`) for timer, external and nested interrupts that touches only `x29`, `x30` and `x31`, which no random block
uses. Spike and the plain run leave the flag at zero, so for them it is just the V2 program (the default output of the
generator is unchanged: no `--irq`, same text). The bench patches the flag, the enables and the period table into memory.
That is how the same ELF serves as the program, as the reference and as the interrupt environment.

What the scoreboard checks:

| Point | Check |
|---|---|
| Every program instruction | pc, encoding, register write, store (address, size, value) and load address equal Spike's commit record |
| An interrupt is taken | RVFI marks the first handler instruction; it is at `mtvec`; the core took a cause that was really asserted (an external request needs a pin edge the agent made and no clearing store since; a timer interrupt needs a timer re-arm); the external source wins when both are pending |
| The handler reads `mepc` | equals the next pc of the instruction retired just before (for the program part, Spike's next pc) |
| The handler reads `mcause` | equals the cause the core took |
| `mret` of a handler | returns to the pc the interrupt saved (also for the outer handler after a nested one) |
| The end | the handler's own counters in memory equal the interrupts the scoreboard counted |
| Every record | order is consecutive; `pc_rdata` equals the previous `pc_wdata`; `x0` is not written; a trapping instruction has no effect and goes to `mtvec`; a 16-bit instruction reports a 16-bit encoding |

**What "against Spike" means for interrupts.** Spike has no way to take an interrupt at a chosen instruction, and the installed Spike
has no library to link a DPI shim against (it ships the front-end library and the disassembler only), so the comparison is offline:
`ref/spike_ref.py` turns Spike's `--log-commits` for the same ELF into a reference file, and the scoreboard reads that. Because
the handler preserves every register the program uses, the core's retired stream with the handlers cut out is the program's own
stream, which Spike produced. Spike also supplies the expected `mepc`: the pc of the program instruction that follows the
interrupt point. What Spike cannot check is the handler's own instructions (they never run in Spike), which is why those are
checked against the architectural expectations above. If a DPI shim into a Spike library were available the handler would
also run in Spike, with the same interrupt arrival.

## 4. Coverage

`brv32p_cov` samples from the scoreboard's annotated retirements and its interrupt observations. Three groups, each a
SystemVerilog covergroup mirrored by plain counters (the Basic xsim licence refuses `xcrg`, the tool that merges coverage
databases, so `cov_merge.py` merges the counters instead; the covergroups give the per-run percentage):

| Group | Bins |
|---|---|
| `cg_instr` | instruction class (14: alu, shift, mul, div, load, store, branch taken, branch not taken, jal, jalr, csr, mret, trap, fence) x hazard (none, RAW at distance 1, RAW at distance 2, load-use, mul/div-use, CSR-use); classes that read no register have no hazard bins |
| `cg_irq`, `cg_irq_res` | interrupt cause (timer, external) x the instruction retired just before it, and x the instruction that retired first after the handler returned; and five situations: taken inside another handler (nested), taken right after an `mret`, taken with the other source also asserted, return address not word aligned, taken within 40 instructions of the previous return |
| `cg_mem` | the memory wait-state profile of the run (none, short, asymmetric, long) |

Bins that cannot be reached are excluded and say why in `brv32p_cov.svh`: an interrupt cannot follow a trapping instruction (the
handler runs with interrupts off), a program `mret` cannot be the resumed instruction (it runs with interrupts off), and the
pass sequence's `fence` runs with interrupts masked. The merged table and the list of empty bins are
`tests/uvm/logs/coverage_report.md`.

