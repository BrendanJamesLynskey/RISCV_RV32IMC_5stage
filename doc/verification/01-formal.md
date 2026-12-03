# Formal verification of BRV32P: riscv-formal, SVA and sby

This walkthrough is stage V1 of the verification track. It teaches formal verification on the real core: what the
RISC-V Formal Interface (RVFI) is, what each riscv-formal check proves and does not prove, bounded model checking
(BMC) against induction, and how to read a counterexample. It ends with three exercises. The course parts to read
alongside it are Part 5 (SVA and formal) and Part 1.4 (the evidence ladder).

Everything runs locally with the open-source tools (`yosys`, `sby`, `boolector`, `yices`, `abc`):

```bash
tests/formal/run_subset.sh            # riscv-formal, fast subset (the CI gate)
tests/formal/run_subset.sh deep       # riscv-formal at the depths in tests/formal/brv32p/checks.cfg (hours)
tests/formal/run_subset.sh insn_add_ch0 reg_ch0    # named checks, at the fast depths
tests/formal/run_sva.sh               # AXI fabric and D-cache proofs
```

## 1. Which front end reads the core

Native Yosys (`read_verilog -sv`) reads the core. The RTL is plain Verilog-2001 plus `` `include ``, so neither
the slang plugin nor `sv2v` is needed. riscv-formal's own checks and the wrapper are SystemVerilog and are read
natively too.

One construct native Yosys cannot map: `always @(posedge clk or negedge rst_n)` where the reset branch also tests a
synchronous flush (`if (!rst_n || flush) ...`). The scripts therefore make a copy of `rtl/` with
`posedge clk or negedge rst_n` rewritten to `posedge clk` (a synchronous reset) and prove that copy. Reset is held
for the first cycle of every trace, so the two behave the same from reset on. The sources in `rtl/` are not
touched. This is a difference between what is proved and what is synthesised, and it is stated here for that reason.

## 2. What RVFI is

RVFI is one retire record per instruction, on a set of `rvfi_*` ports: the instruction word, its pc and next pc, the
source registers and the values read, the destination register and the value written, the memory access (address,
byte masks, data), a `trap` flag, an `intr` flag, and a strictly increasing order number. riscv-formal's checks
are written only against these ports, so one set of checks serves any core that provides them.

BRV32P provides them in `rtl/pkg/brv32p_rvfi.vh`, included at the end of `brv32p_core.v` under
`` `ifdef RISCV_FORMAL ``. Conventions on this core:

- Only committed instructions retire. Nothing flushed by a mispredict, a trap or an interrupt produces a record.
- An instruction that traps (ECALL, EBREAK, illegal, misaligned load or store) retires with `rvfi_trap = 1`, no
  register or memory effect, and `rvfi_pc_wdata = mtvec`. (The core's own `retire_*` trace does not count it.)
- An interrupt is taken at the instruction in EX. The first instruction of the handler carries `rvfi_intr = 1`.
- `rvfi_order` increases by one per record.
- A 16-bit instruction is reported with its 16-bit encoding (upper half zero) and `pc_wdata = pc + 2`.
- Memory fields describe the access at retirement, not at the bus. The core's `dmem_rdata` arrives already
  aligned and extended by the D-cache, so `rvfi_mem_rdata` carries its low bytes in the access's byte lanes.
- A source register is reported only if the instruction reads it (decoded from its 32-bit form), with the value the
  instruction used. For a division that is the value the divider captured in its first cycle: while a division
  waits in EX the forwarding sources move on, so the value at the end of EX is not the one it used.

The RVFI code does not reach synthesis. Check: preprocess `rtl/` with and without the change
(`iverilog -E`) and diff the output with blank lines removed. The only differences are the two real fixes
listed in the README (the AXI fabric flags and the loop-start line) and a `localparam` of the same value for the
divider's last step.

## 3. The configuration, and what it leaves out

riscv-formal proves the ISA checks on the core's own memory interface, so the I-cache, the D-cache and the AXI
fabric are not in these proofs; they are covered in section 6. Every input (`imem_rdata`, `imem_ready`,
`dmem_rdata`, `dmem_ready`, `ext_irq`, `timer_irq`) is free, subject to these assumptions
(`tests/formal/brv32p/wrapper.sv`):

1. When a load completes, `dmem_rdata` is aligned to bit 0 and extended for the width and sign of the access,
   which is what the D-cache delivers.
2. For `pc_fwd`, `pc_bwd`, `reg`, `causal`, `unique` and `liveness`: the instruction memory returns the same word
   for the same address (eight words of arbitrary contents, aliased over the address space). Without it these
   checks span several instructions and "find" a pc that holds two different instructions in turn.
3. For `liveness` only: the memory system never holds the core for more than `MAXWAIT` consecutive cycles
   (3 in the full run, 1 in the CI subset). Each port alone is not enough: the two ready signals could alternate and
   never coincide. This is an assumption about the caches, and the liveness result holds only under it.

The multiplier and divider are replaced by cheap stand-ins in formal builds (`RISCV_FORMAL_ALTOPS`, the trick
riscv-formal's own specs use): the product is `(a + b) ^ K`, and the divider takes two cycles, not 33. These
checks cover operand selection, control, hazards and write-back of the M extension, not the product or quotient.
The arithmetic is covered by the ISA tests in lockstep with Spike and by the ML-KEM runs.

The custom instructions have no riscv-formal spec. They retire through the same RVFI port, so the generic checks
(`reg`, `pc_fwd`, `pc_bwd`, `causal`, `unique`) cover them. An instruction-specific check is written for one of
them as exercise 1 (`sadd`); the rest are out of scope for V1.

## 4. The checks, and what each proves

| Check | Claim | Does not prove |
|---|---|---|
| `insn_<name>`, one per RV32I, M and C instruction | whenever the core retires that instruction, its register write, next pc, memory access and trap flag are what the ISA says, given the operand values the core reports | that the operand values are right (that is `reg`); the product or quotient (altops) |
| `reg` | the value reported for a source register is the last value written to it, through forwarding and the register file | |
| `pc_fwd`, `pc_bwd` | the next instruction retires at the pc the previous one reported as its next pc, and the other way round; skipped across an interrupt | that the reported next pc is the ISA's (that is the instruction check) |
| `causal` | an instruction's result never depends on a younger instruction | |
| `unique` | every `rvfi_order` number appears once | |
| `liveness` | under the stall bound and for any interrupts, an instruction that retires is followed by the next within the depth | progress beyond the depth, or without the assumption |

Not run in V1: `csrw` and the `csrc_*` checks (they need per-CSR RVFI ports: a follow-up); the `imem` and `dmem`
checks (they need a model of the bus the core drives; the D-cache proof of section 6 covers the cache side).

## 5. Bounded model checking and induction

`sby` in `bmc` mode asks: is there an input sequence of at most N cycles from reset that breaks the assertion? If
none, the property holds for N cycles and says nothing about N+1. Each check has a depth chosen from the pipeline:
five stages, plus fetch, plus the stalls the assumptions allow.

- `insn`: the check fires at one chosen cycle, so the depth must exceed the pipeline latency. The CI subset uses
  12, the full run 20. Below the latency the assertion is never reached and the proof is vacuous.
- `reg`, `pc_fwd`, `pc_bwd`, `causal`, `unique`: they relate two records, so the depth is a retirement plus the next
  one plus stalls: 14 in CI, 25 to 30 in the full run.
- `liveness`: "the next instruction retires within the depth". A divide takes three cycles, an interrupt flushes and
  refetches, and each stall adds to it, so the horizon is long: 28 in CI (with MAXWAIT 1), 40 in the full run
  (MAXWAIT 3). The first attempt at 14, then 20 and 24, failed: not a core bug, a horizon that was too short.
  A trace at 20 shows an interrupt flushing a division in EX and the handler's own division starting after it.

`sby` in `prove` mode adds k-induction: assume the property holds for k consecutive cycles from any state, show it
holds at the next. If that succeeds the property holds for all time. The catch is "from any state": the checker may
begin in a state the design never reaches, and fail. The fix is a lemma (an assertion that says why the state is
unreachable); `abc pdr` finds such lemmas itself. The AXI fabric proof uses `abc pdr` and is unbounded; the D-cache
proof is bounded, because its arrays defeat both.

## 6. SVA-style proofs on the bus and the D-cache

Native Yosys reads only immediate asserts, so the properties are written as `always @(posedge clk) if (...) assert (...)`
with explicit previous-cycle registers where SVA would use `$past`. No slang, no sv2v. The method is
assume-guarantee: the module under test is surrounded by assumptions that its neighbours follow the protocol, and
the proof is that its own outputs do.

- `tests/formal/sva/axi_fabric_props.sv`, `axi_interconnect`. Assumed: the caches hold VALID and the payload until
  READY; the slaves answer only requests that were made. Proved, unbounded (`abc pdr`) and BMC to depth 30: VALID and
  payload stay until READY on AR, AW and W of both slaves; each address or data beat is offered once; one slave and one
  channel at a time; a response goes to the master that asked; BREADY and RREADY only on a master's behalf.
- `tests/formal/sva/dcache_flat.sv`, `dcache` against a flat memory model of one tracked word (an anyconst address).
  Claim: any load that completes at that word returns what memory holds there, with the store still in the write
  buffer applied on top, for any interleaving of loads and stores of any width, fills and drains. Bounded to
  depth 11 (a full line fill, then a hit; a write-miss fill, then a read), 2 sets, peripheral window excluded.
  Depth 14 was started and did not finish in 25 minutes.

## 7. Results

All results are in `tests/formal/logs/`; the SVA-style runs were on 28 Nov 2026 and the riscv-formal run on 3 Dec 2026, with oss-cad-suite 2026-11-12 (Yosys 0.70, boolector).

**riscv-formal, CI subset as of 3 Dec 2026, with the B extension, Zcb and Zicond: 115 of 115 checks pass** (run again after Zcb and Zicond changed the RV32C expander, `zk_unit` and added `insn_ex`: the same 115 pass; riscv-formal has no specification for Zcb or Zicond, so the list is unchanged) (`riscv_formal_fast_results.txt`; each check's sby last line is in
`riscv_formal_fast_sby_last_lines.txt`). The 115 are 109 instruction checks (the 70 of RV32I, M and C, the 10 specs of LR and the nine AMOs, and the 29 of the
B extension: `tests/formal/insns_b.txt`, with riscv-formal's own specifications of `sh1add` ... `bseti`) and `reg`, `pc_fwd`, `pc_bwd`, `causal`, `unique` and `liveness`.
All 29 B instructions pass at depth 12: the RVFI retire record of each (the result, the `rs1` and `rs2` reads, no memory access, `pc + 4`) equals the
specification for every operand within the bound. The other six checks relate records to one another (a register read equals the last write, the pc chain, order numbers, liveness) and pass with the
B instructions in the instruction list. Wall time for the whole subset: about 84 minutes
at three parallel runs on the shared machine (the run of 28 Nov, before the A and B extensions, was 76 checks in about 55 minutes). The 76 checks of 28 Nov
were the 70 instruction checks and the six above; the CI gate was 86 checks with the A-extension specs before this change.

| Group | Depth (CI) | Result |
|---|---|---|
| `insn_*` (109 instructions) | 12 | pass |
| `reg`, `pc_fwd`, `pc_bwd` | 14 | pass |
| `causal`, `unique` | 14 | pass |
| `liveness` (MAXWAIT 1) | 28 | pass |

Limits that apply to the B checks as to the rest: the decoder does not trap on a reserved encoding next to a B instruction (a word with an unassigned `funct7` runs as the base instruction its
`funct3` names), and the specification of riscv-formal describes only what the encodings it recognises must do, so a reserved encoding is not checked; riscv-formal has no specification for SC.W.

The full-depth run (`run_subset.sh deep`: `insn` 20, `reg` 25, `pc_fwd` and `pc_bwd` 30, `liveness` 40) was **not run**
in this stage.

**SVA-style proofs** (`sva_results.txt`):

| Proof | Engine and depth | Result | Time |
|---|---|---|---|
| AXI fabric, VALID/READY and routing | `abc pdr`, unbounded | pass | 15 s |
| AXI fabric, same properties | BMC, 30 | pass | 6 s |
| D-cache against a flat memory, one word | BMC, 11 | pass | 4 min 28 s |

The same fabric properties on the unfixed fabric fail in BMC (step 4): the second AW/W beat and the AR withdrawn
before READY (section 8; README, "Found by formal verification").

**Counterexamples this stage found** (all fixed; details in the README):

1. branch checks (`beq`, `bne`, `blt`, `bge`, `bltu`, `bgeu`), depth 12: odd pc after `lp.sets`;
2. fabric properties, step 4: VALID held after the handshake.

**What failed and was not a core bug:** `pc_fwd` (free instruction memory), `div`/`divu`/`rem`/`remu` and `reg` (RVFI
reported the wrong operand for a division), `liveness` at depths 14, 20 and 24 (horizon too short).

**Exercise 2's mutant**: `insn_sra`, `insn_srai` and `insn_c_srai` fail; `insn_srl`, `insn_slt` and `insn_add` pass
(`exercise2_mutant_results.txt`).


## 8. Reading a counterexample

`sby` writes a VCD per failure, `<task>/engine_0/trace.vcd`, and prints the failed assertion with file and line.
Open it with GTKWave. Work backwards from the failing step:

1. which assertion, in which module (`rvfi_insn_check.sv:198` is `assert(spec_trap == trap)`);
2. the `rvfi_*` ports on the failing cycle: the instruction, its pc, what was reported;
3. the `spec_*` outputs: what the specification expected;
4. the core's own signals, backwards, until the first cycle where they and the specification part.

For the six branch failures of this stage (README, "Found by formal verification"), step 2 shows
`rvfi_pc_rdata = 0xfffffcbd`, an odd address. The specification says a branch from an odd pc traps; the core had
not. Step 4 finds the instruction that loaded the hardware loop's start address from a register with bit 0 set.

Two failures during this work were not core bugs, and reading the trace is how that was told. The `pc_fwd` failure
showed the same pc holding two different instructions in turn: free instruction memory, fixed by assumption 2. The
division failures showed `rvfi_rs1_rdata` different from the operand the divider used: the RVFI port was wrong,
fixed in `brv32p_rvfi.vh`. A counterexample is evidence about the model as well as the design.

## 9. Exercises

Stubs are in `exercises/`; the reference solutions are on the branch `solutions/V1`. Run them with
`python -m pytest exercises/<name> -q`: the stubs fail until you finish them. `COURSE_SOLUTIONS=1` runs the
solutions instead.

1. `v1e1_sadd_spec`: write the riscv-formal spec of `sadd` (the saturating add of the DSP extension) and make
   `tests/formal/run_spec_check.sh` pass against the real core. You decide what `spec_valid` must match, and
   whether the instruction can trap.
2. `v1e2_find_bug`: `exercises/v1e2_find_bug/mutant/` holds a copy of `alu.v` with one fault. Run the subset on it
   with `OVERLAY=exercises/v1e2_find_bug/mutant tests/formal/run_subset.sh fast`, name every check that fails,
   and say what is wrong.
3. `v1e3_induction`: a valid/ready source whose hold property is true but fails k-induction. Add the assertions
   that make it inductive.

### Check yourself

<details><summary>Why must the CI depth for <code>insn</code> be 12 and not 5, the pipeline depth?</summary>
The check fires at one cycle, and the instruction must already have retired. Five stages plus fetch alignment and
the reset cycle take more than five cycles; below that the assertion is never reached and the proof passes without
checking anything (it is vacuous). Cover a retirement to find the shortest depth that reaches it.
</details>

<details><summary>The AXI fabric property fails <code>smtbmc yices</code> induction but passes <code>abc pdr</code>. Is the property false?</summary>
No. The induction step started from a state the design cannot reach. BMC passing and PDR proving it show the property
holds. A failed induction is a counterexample to the property only if BMC also fails.
</details>

<details><summary>Why does <code>pc_fwd</code> skip the instruction after an interrupt?</summary>
The interrupt is not an instruction. The previous record's next pc is the next instruction of the program; the
handler's first instruction is at <code>mtvec</code>. <code>rvfi_intr</code> marks the jump, and the check does not compare across it.
</details>

<details><summary>Liveness failed at depth 20 and passed at 28. Did the core get faster?</summary>
No. The property is "the next instruction retires within the depth". A longer depth admits a longer wait. The
failing trace showed why the wait was long (an interrupt flushing a division, then the handler's own division); the
horizon was too short for the stall pattern allowed, so the depth was raised and the stall bound stated.
</details>
