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
tests/uvm/run_uvm.sh                              # the regression (8 programs x 7 tests, 56 runs), about 20 minutes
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

## 5. Results

`tests/uvm/logs/` holds the run: `results.tsv` (one line per run), `runs/` (each run's UVM report, and its coverage counters)
and `coverage_report.md`. The regression is 8 programs (`gen_random.py <seed> 150 --irq`, seeds 1 to 8) x 7 tests.

| Test | What it does |
|---|---|
| `t_plain` | the program alone, no interrupts, no wait states |
| `t_waits` | the program with random memory wait states (four profiles, changed every few hundred clocks) |
| `t_irq_timer`, `t_irq_ext` | timer interrupts only, external only |
| `t_irq_nested` | both; the timer handler re-enables interrupts for a stretch, and external requests are counted from the moment a timer interrupt is taken, so some land inside the handler |
| `t_irq_storm` | timer periods as short as the handler allows (260 clocks) and many external requests |
| `t_irq_rand` | everything random, including no interrupts at all |

**56 of 56 runs pass**: no `UVM_ERROR` or `UVM_FATAL`, every program reaches its `tohost` store, and the scoreboard reports no
mismatch. Over the 56 runs:

| Measure | Count |
|---|---|
| Program instructions retired (traps included) | 72,814 |
| Compared with Spike, instruction by instruction | 72,086 |
| Instructions that trapped (no Spike line for them; entry checked) | 728 |
| Interrupts taken: timer / external | 677 / 487 |
| Of them, taken inside another handler (nested) | 59 |
| Handler instructions retired and checked | 43,165 |
| Mirrored coverage bins hit | 104 of 126 |

The 22 empty bins are listed in `coverage_report.md`. Most are `jalr` (the generator emits few register jumps, and always right after
the `la` that computes the target), a load whose base was loaded just before, and a few CSR-use pairs. They are the next
constraints for the generator, not claims about the core. Coverage says that a situation was reached; the checks above say what
was checked when it was.

## 6. The mutation check

`tests/uvm/run_mutants.sh` applies each change in `tests/uvm/mutants.tsv` to a scratch copy of the RTL and runs a subset of the
tests (4 tests x 2 programs) on it. A mutant counts as killed if any run fails. Results are in `tests/uvm/logs/mutants.tsv`.

| Mutant | What it breaks | Result | Checks that fired (error count over the runs) |
|---|---|---|---|
| M1 | timer wins over external when both are pending | killed | IRQ_PRIORITY(14) |
| M2 | mret does not restore the interrupt enable | killed | IRQ_LOST_TIMER(5) IRQ_LOST_EXT(2) |
| M3 | an interrupt can be taken with a CSR instruction in MEM | killed | SPIKE_RDVAL(68) SPIKE_STORE(8) |
| M4 | an interrupt can be taken while EX is stalled (a divide in progress) | survived | - |
| M5 | mepc of an interrupt skips the interrupted instruction | killed | SPIKE_EXTRA(91032) SPIKE_PC(6096) IRQ_MEPC(274) IRQ_MRET(199) SPIKE_RDVAL(24) SPIKE_SHORT(4) IRQ_MCAUSE(3) TIMEOUT(1) SB_NOEND(1) IRQ_LOST_TIMER(1) |
| M6 | mret leaves MPIE clear: the next mret leaves interrupts off | killed | IRQ_LOST_TIMER(3) IRQ_LOST_EXT(2) |
| M7 | the external interrupt input is ignored (never taken) | killed | IRQ_PRIORITY(140) IRQ_LOST_EXT(4) |
| M8 | sltu compares signed | killed | SPIKE_RDVAL(640) SPIKE_STORE(44) |
| M9 | a write to mepc drops bit 1 (breaks returns to halfword-aligned code) | killed | SPIKE_PC(5853) SPIKE_EXTRA(1671) IRQ_MRET(73) IRQ_MEPC(44) SPIKE_RDVAL(40) SPIKE_STORE(1) |

**8 of 9 mutants killed.** Seven are interrupt faults (M1 to M7), two are ordinary instruction faults (M8, M9) that V2's lockstep also catches. The survivor, M4 (an interrupt taken while a divide holds EX), is probably an equivalent mutant: the stalled instruction has not committed, so squashing it and running it again after the handler is architecturally invisible; that is an argument, not a proof. M3 survived the first time, with the V2 mix of blocks; with more CSR blocks in the interrupt programs (`--irq` weights) it is killed, a case of a mutant improving the stimulus. M7 as first written (the pending test only) survived because the external source was taken together with timer interrupts; the stronger mutant (the input ignored) is killed by the priority and lost-interrupt checks.

## 7. How it compares with V1 and V2

| | V1 riscv-formal | V2 random streams (Icarus) | V4 UVM (xsim) |
|---|---|---|---|
| Instruction stream | every sequence up to the depth | 40 fixed programs from one generator | the same generator (`--irq`), 8 programs |
| Reference | the specification, as formal properties | Spike, offline | Spike, offline (same logs) |
| Where it looks | RVFI | the core's retire trace | RVFI (the port V1 proved) |
| Memory | arbitrary | fixed latency | random wait states on the AXI port |
| Interrupts | none (riscv-formal has no model) | none | timer, external, nested; entry, return, cause, no loss |
| Coverage | no | Rust tool on pipeline traces | covergroups on the retired stream |
| Where it runs | CI | CI | local only |

V2 and V4 compare against the same Spike, so V4 adds no new reference; what it adds is stimulus V2 could not make (interrupts, wait states)
and checks on the interrupt machinery. The RVFI port is shared with V1, so the V4 monitor is a second reader of the interface the formal proofs
are about. The pyuvm bench of V3 will model the same layering in Python; the SystemVerilog classes here map one to one
(driver, monitor, sequencer, scoreboard, covergroup).

## 8. What it found

**No RTL bug.** The bench found nothing wrong in the core in these runs, and the mutants above are the evidence that it could.
What building it found:

- **Four declarations in the wrong order.** Vivado's `xvlog` rejects a net or register used before its declaration (`pc_seq`, `pc_ex`,
  `pc_inc_ex` in the core, `bist_done` in the entropy source); Icarus, Yosys and Verilator accept it. The four declarations were
  moved up, nothing else changed (commit 988531c). A reminder that "compiles" depends on the tool.
- **A posted store re-interrupts.** The first handler cleared the GPIO pending bit and returned. The core re-took the interrupt at once. Not a bug:
  an uncached store retires when it is in the D-cache's write buffer (`rtl/cache/dcache.v`), before the peripheral sees it, so the pending bit is still
  set when `mret` unmasks the interrupt. The handler now reads the register back. Every interrupt handler for this core needs that read.
- **The timer flag comes back.** With auto-reload off, the timer sets its match flag on every tick while `count >= compare`. A handler that clears the flag
  before it re-arms the timer finds it set again. The handler re-arms first.
- **A bug in the bench's own handler**, found by the `IRQ_MRET` check: a nested handler overwrote the one saved `mepc` slot. Nested interrupts
  are now only the external one.

## 9. Not done, and why

- **No DPI into Spike.** The installed Spike has only the front-end library, the disassembler and the host interface (`lib/` has no simulator library), so
  there is nothing to link a shim against; the stretch goal stays a stretch goal. For the same reason Spike cannot take an interrupt at a
  chosen instruction, so the handlers are checked against the architectural rules, not against Spike.
- **Not in CI.** xsim comes with Vivado, which GitHub's runners do not have. The committed logs are the evidence.
- **Coverage is not merged by xsim** (Basic licence, `xcrg` refused): the mirrored counters are what `cov_merge.py` merges.
- **No cache-internal checks.** The caches are exercised, with wait states, but only seen through the retired stream.
- **One interrupt line of each kind.** The UART's receive interrupt shares the external input and is not driven.

## 10. Exercises

Stubs are in `exercises/`, answers on the `solutions/V4` branch. `pytest exercises/<name>` fails until you finish;
`COURSE_SOLUTIONS=1 pytest exercises/<name>` runs the reference solution.

1. **`v4e1_sequence`: write a sequence.** The external-interrupt schedule of `irq_ext_seq` as a Python function: ranges, the `react` items on odd positions, one seed one schedule.
2. **`v4e2_override`: a factory override.** An `irq_driver_glitch` that forces one-clock pulses, and a test that swaps it in with `set_type_override_by_type` without touching the agent. (The test checks the structure of the SystemVerilog; to run it, add the file to the package and use `+UVM_TESTNAME=t_irq_glitch`.)
3. **`v4e3_hazard`: a new covergroup bin.** The hazard classification of `cg_instr` in Python.

Questions to check yourself:

<details><summary>Why does the scoreboard compare at retirement and not on the bus?</summary>
The bus carries cache fills, write buffering and speculative fetches; the same program produces different bus traffic with different caches. Retirement is the architectural
view Spike has. Anything below it appears only as time, which the memory agent varies on purpose.
</details>

<details><summary>Spike never runs the interrupt handler. Why is the program part of the stream still comparable?</summary>
The handler preserves every register the program uses and does not touch the program's memory, so removing the handler's instructions from the core's stream
leaves exactly the program's stream. What Spike cannot confirm is what the handler itself does, so those instructions are checked by rules (entry at <code>mtvec</code>,
<code>mepc</code>, <code>mcause</code>, the return).
</details>

<details><summary>The IRQ_LOST checks wait 4,000 clocks. Why not 100?</summary>
A handler with memory wait states keeps interrupts masked for about a thousand clocks (a dozen uncached accesses of up to a hundred clocks each), and one request
can queue behind another. A threshold below that reports a correct core. The cost is that a lost interrupt is reported late.
</details>

<details><summary>The mutant "mret leaves MPIE clear" is killed by a check that has nothing to do with <code>mret</code>. Which, and what does that say?</summary>
The lost-interrupt checks: after the second handler the core runs with interrupts off and no request is ever taken. A check that states a liveness property catches a whole family of
faults that the instruction-level checks cannot see, because nothing wrong is ever retired.
</details>
