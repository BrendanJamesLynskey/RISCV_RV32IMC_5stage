# The A extension (LR.W, SC.W, AMO*.W)

The A extension supports the Linux boot (stage 1): a kernel built for `rv32ima` needs atomics. These requirements
extend the core specification ([specification.md](specification.md)) and are the reference the tests below are read against.

The core implements the RV32A instructions of the unprivileged specification (version 20191213, chapter "A"
standard extension for atomic instructions) for **one hart**: `LR.W`, `SC.W` and `AMOSWAP.W`, `AMOADD.W`,
`AMOXOR.W`, `AMOAND.W`, `AMOOR.W`, `AMOMIN.W`, `AMOMAX.W`, `AMOMINU.W`, `AMOMAXU.W`, each with the `aq` and `rl`
bits accepted. There is no Zacas, no Zabha and no Zawrs (those are separate extensions). `misa` reads
`0x40001105` (MXL 32, extensions A, C, I and M) when the A extension was added, and `0x40001107` since the B extension ([b_extension.md](b_extension.md)).

## 1. Requirements

| ID | Requirement | How it is verified | Status |
|---|---|---|---|
| REQ-A-1 | Every RV32A instruction executes as the unprivileged specification says, for one hart: an AMO returns the old word in `rd` and leaves `f(old, rs2)` in memory (`f` = swap, add, xor, and, or, signed or unsigned min and max, all 32-bit with wrap); LR returns the word; the `aq` and `rl` bits are accepted and change nothing. | riscv-tests `rv32ua-p-*` (nine AMOs and `lrsc`), plain and assembled with C, in lockstep with Spike; `tests/directed/amo_ops.S`: every operation on every pair of eight corner values, computed off-line by an independent model; riscv-formal checks on the retire stream with our own specs of LR and the nine AMOs (section 5) | Met |
| REQ-A-2 | **Reservation.** LR sets one reservation (address, valid). SC succeeds (`rd` = 0, memory written) only if the reservation is valid and is for the same address, and always clears it; a failed SC (`rd` = 1) writes nothing. The granule is **one aligned word** (address bits 31:2). A second LR moves the reservation. | `rv32ua-p-lrsc` (lockstep), `tests/directed/amo_lrsc.S` (lockstep): SC with none, after LR, after SC, to another word, after a second LR, with a store or an AMO in between, in a retry loop and a lock | Met |
| REQ-A-3 | The reservation is **cleared by a trap and by MRET** (the core's choice; the specification allows it and a context switch needs it: a reservation must not outlive the code that set it). A plain store or an AMO between LR and SC does **not** clear it (also allowed on one hart; Spike behaves the same). | `tests/directed/amo_resv_trap.S` (not in lockstep: Spike keeps the reservation across a trap): ECALL, an illegal instruction, a misaligned load, an MRET and a misaligned AMO each make the SC fail; a lost-update test with 2000 LR/SC increments interrupted by a timer whose handler updates the same word | Met |
| REQ-A-4 | Misaligned addresses trap: LR raises load-address-misaligned (mcause 4), SC and every AMO raise store/AMO-address-misaligned (mcause 6), `mtval` = the address; `rd` and memory are unchanged and no reservation is set. | `tests/directed/amo_misaligned.S` (lockstep): LR, SC and all nine AMOs at +1, +2 and +3, with the next instruction held back until the handler has run | Met |
| REQ-A-5 | An AMO is a read-modify-write that nothing can split: no interrupt is taken between its read and its write, and no other bus master can see the word between them. | By construction (section 2: one hart, no DMA on the data bus, an interrupt acts on the instruction in EX, the AMO completes in MEM); `amo_resv_trap.S` takes a timer interrupt every 40 cycles over a loop of LR/SC pairs; `amo_hazard.S` | Met for this system (see the limit in section 3) |
| REQ-A-6 | The cycle count of code that does not use the A extension is unchanged. | Cycle counts of every ISA and directed test, the DSP benchmark report and the constant-time study, before and after (section 4) | Met |
| REQ-A-7 | `misa` reports the A extension, with Spike's `--isa` string including `a` for the new tests and `--priv=m` kept. | the new tests run with `rv32imac` on both sides; the CSR unit bench reads `misa` against its model | Met |
| REQ-A-8 | The A instructions interact correctly with the pipeline: forwarding into the address and operand, a dependent instruction right after, back-to-back AMOs on one word, an AMO straight after a store to the word (still in the write buffer), cache misses, a branch mispredict with an AMO in its shadow, 32-bit AMOs across a word boundary between compressed instructions. | `tests/directed/amo_hazard.S` (lockstep); a random block (section 5) | Met |
| REQ-A-9 | An AMO to the uncached peripheral window either works or traps with an access fault. | Works: `tests/directed/amo_periph.S` (no lockstep: Spike has no peripherals) | Met (works; see section 2) |

## 2. How it is built

**Decode** (`rtl/core/decoder.v`). Opcode `0101111`, `funct3` = 010, `funct5` one of the eleven forms; `rs2` must be
`x0` for LR. Anything else in that opcode is an illegal instruction (mcause 2). The decoder gives every A instruction
the control bits of a word load (`MEM_RD`, the register write, address = `rs1` + 0): the hazard unit then treats its
result like a load's, with one bubble for an instruction that uses `rd`. No control bit was added (`CTRL_W` is
unchanged); the MEM stage tells the A instructions apart by the opcode and `funct5` in the instruction word, as it
does for the DSP extension.

**Execution** (`rtl/core/brv32p_core.v`, block "A extension"). The read-modify-write is done in MEM, with the
pipeline held. Phase 0 reads the word through the data-cache port and keeps it in `amo_old`; MEM is held (`amo_stall`)
for that cycle even when the cache answers at once. Phase 1 writes `f(amo_old, rs2)` through the same port, and
the instruction leaves MEM when the cache accepts the write. LR is the read alone; SC is the write alone, and only if
the reservation holds (a failed SC does not touch the cache). `rd` receives `amo_old` (AMO), the loaded word (LR) or
`!sc_ok` (SC).

Why this is atomic: there is one hart and no other master on the data port or on the bus (the DMA of a larger SoC is
not in this core's SoC), and the cache is write-through with a write buffer that keeps stores in order. Between the
two phases nothing else uses the port, and an interrupt is taken at the instruction in EX with the instruction in MEM
completing first, so no interrupt can fall between the read and the write. Because the AXI bus has no exclusive
access, the operation could not be made atomic on the bus in any other way.

**Reservation** (one `valid` bit and a 30-bit address in the core). Set when LR leaves MEM; cleared when SC leaves MEM
(success or not), when a trap is taken and when MRET acts. The compare is on address bits 31:2 (a word granule, the
smallest the specification allows; Spike's default is the same). Only the core's own LR, SC, trap and MRET touch it.

**The data cache and the peripheral window.** No cache change was needed. A read miss fills the line (a line is read
whole), so the write phase always hits; the store goes through the write buffer like any store. An AMO to the
uncached peripheral window (`0x2000_0000`..) is a bus read followed by a bus write, which works for registers that
behave like memory; for registers with side effects (a UART data register) it does the read and the write as
written, and that is the programmer's concern. It is not atomic against a bus master other than the core, and there
is none. The specification lets a platform refuse AMOs in a region with an access fault; this core does not, because
it has no access-fault cause today and a peripheral register is a legal place for a software spin-lock bit.

**`misa`** (`rtl/core/csr.v`, address 0x301) is new: read-only `0x40001105` (`0x40001107` since the B extension), writes ignored (the fields are fixed,
which is legal WARL behaviour). Before this change reading `misa` returned 0 ("not implemented"). Spike's `misa` is
writable, so a test that writes it would differ; none does.

**The retire interface** (`rtl/pkg/brv32p_rvfi.vh`, formal builds only) reports an AMO as one record with a read and
a write of the same word, LR as a read and SC as a write only if it succeeded, and `rd_wdata` as the old word (AMO,
LR) or the SC status.

## 3. Choices and where the core is not the maximum the specification allows

- **Granule: one word.** Not the 16 bytes Linux's RISC-V port is content with (it needs only forward progress).
- **Trap and MRET clear the reservation.** Spike does not, so `amo_resv_trap.S` is not in lockstep and the random
  streams never put a trap between an LR and its SC (the generator closes every LR with an SC in the same block).
- **A plain store between LR and SC does not clear the reservation.** The specification only requires failure for a
  store from another hart or device; there is none. Software must not depend on the store to the reserved word
  making the SC fail, and the constrained LR/SC loops of the specification do not store between the two.
- **Forward progress.** Any LR/SC loop that obeys the specification's constraints (at most 16 instructions between,
  no loads, stores or taken backward branches inside) succeeds the first time in the absence of a trap, and after
  an interrupt on the retry; the core cannot starve a retry loop because there is no other agent.
- **Atomicity is for this system.** A second hart, a DMA writing the same memory, or a cache shared between harts would
  make this implementation wrong. For such a system the right change is a bus with exclusive access or a locked access
  port; that is future work and is not claimed here.
- **No access-fault cause.** A misaligned access traps (mcause 4 or 6) as the base ISA does here; the specification
  would let an AMO to a region that cannot do AMOs raise an access fault instead, and the core has no such region.
- **CPI breakdown.** The stall cycle in which an AMO holds MEM for its read is not a cache or fetch stall, and
  `perf_events.v` (not changed) files a stall with neither cause under the mod-q unit's second MEM cycle (`mqmul2`, `gsmul2`). Code without
  A instructions is unaffected; for code with them, that cause (and the hardware counter for it) also counts the
  AMO read cycles. A separate event for it is future work.
- **Not implemented:** `aq`/`rl` ordering (nothing can be reordered: in-order core, one port, write-through in order),
  `Zacas`, `Zabha`, 64-bit forms (no RV64).

## 4. Cost, and what did not change

An AMO costs about four cycles on a cached word when issued back to back (200 `amoadd.w` in a loop, warm caches:
4.2 cycles each, against 1.4 for an ALU instruction and 4.3 for a plain `sw`): the read is one MEM cycle, the write
goes through the write buffer, and the limit is the write-through store, as for `sw`. An `lr.w` + `sc.w` pair costs
about 4.6 cycles. A dependent instruction after an AMO costs the load-use bubble and no more (4.6 against 4.2 per
AMO plus a dependent `add`). These numbers are from `tests/` style loops measured with the `slti x0,x0,N` marks.

Cycle counts of code that does not use the A extension did not change: the only shared signals are `mem_stall`, which
gained one term (`amo_stall`, false unless an A instruction is in MEM), and the data and write-data ports, which
select the new value only for an A instruction. Measured before and after, with the same sources:

| What | Before (main, 4856da8) | After | Difference |
|---|---|---|---|
| The 120 existing ISA and directed tests (cycles and retired instructions, each) | as in `results.txt` | same | 0 in all 120 |
| DSP benchmark report (`tests/bench/run_bench.sh`, 76 lines, every kernel's cycles) and the whole benchmark run | 2,584,436 cycles, 2,103,843 retired | 2,584,436 cycles, 2,103,843 retired | report identical, line for line |
| Random streams 1 to 40 (60 blocks, no A block), cycles and retired per seed | as run | same | identical, 40 of 40 |
| Constant-time study, ML-KEM-512 Decaps, build `ref`, cases `valid` and `p100` (`tests/bench/run_ct.sh`) | 1,720,250 cycles each, spread 0 | 1,720,250 cycles each, spread 0 | 0 (the other cases were not run: they run the same code) |
| CPI breakdown (causes sum to cycles lost) and hardware counters against it (`run_cpi_micro.sh`, `run_hpm_mix.sh`) | pass | pass | |


Fmax was **not** measured (no Vivado run was made for this change; a place-and-route needs a heavy slot and the
board build is not part of this piece). The A block adds an adder, two comparators and a 9-way select in MEM, in
front of the data cache's write data, and a 30-bit compare for SC, all off the existing critical paths as far as the
structure shows (the multiplier and the forwarding path are elsewhere); that is an expectation, not a result.

## 5. Verification

What was run, with counts (the numbers are from this branch; the logs are uploaded by CI):

| Check | Result |
|---|---|
| riscv-tests `rv32ua-p-*`: nine AMOs and `lrsc`, assembled without C and with C, each in lockstep with Spike and with the pipeline-trace check | 20 of 20 pass |
| Directed `amo_ops`, `amo_lrsc`, `amo_misaligned`, `amo_hazard` in lockstep with Spike; `amo_resv_trap`, `amo_periph` self-checking | 6 of 6 pass (9,452 + 494 + 470 + 951 instructions in lockstep) |
| Whole ISA runner (`tests/isa/run_isa.sh`) | 146 of 146 applicable tests pass at this change (120 before it; 3 more upstream tests are not applicable, as before; later changes added directed tests, so this is the count at this change, not today's) |
| Random streams with the `amo` block (`AMO=1 tests/random/run_random.sh`), 60 and 120 blocks, lockstep and pipe check | 300 of 300 pass (seeds 201 to 300 at 60 blocks, 1001 to 1200 at 120 blocks; an earlier batch found two generator bugs, a pointer register overwritten, and the generator was fixed before these were run); each program holds several LR/SC pairs, failing SCs, AMOs of every operation and misaligned A accesses |
| Random streams, existing generator (no `amo` block): the generator output for the same seeds is byte for byte the same as before | 40 of 40 pass |
| Mutants of the A block (SC always succeeds, SC does not clear the reservation, SC failing still writes, LR does not set it, trap and MRET do not clear it, signed MIN compares unsigned, SC address ignored, 8-byte granule, wrong misaligned cause, AMO result taken before the read is captured, the D-cache hold ignored) | 11 of 11 caught (one needed a new test case, `amo_periph` over cold code, which is why it is there) |
| Unit benches (`tests/units`: ALU, divider, decoder with the A opcode, RV32C, hazard unit, CSR file with `misa`) | 12 of 12 pass (the benches' own coverage check included) |
| riscv-formal: the specs of LR and the nine AMOs (`tests/formal/insns_a`), `insn` check, depth 12, with the existing `lw` and `sw` checks | 12 of 12 pass; with two seeded faults in the RTL (AMOADD subtracting, AMOMIN unsigned) the AMOADD and AMOMIN checks fail |
| riscv-formal, whole fast subset (the CI gate: 86 checks, depths in `run_subset.sh`) | 86 of 86 pass (the 10 A specs, the 70 other `insn` checks, and `reg`, `pc_fwd`, `pc_bwd`, `liveness`, `unique`, `causal`, with the A instructions legal and the retire records for them as described in section 2), run locally with `IMEM_REGISTERED=1` as in `ci-formal.yml` |
| Verilator lint (`scripts/lint.sh`), SoC Verilog testbench, `site/build.py --check` | clean; pass; up to date |


How strong it is, and what it does not prove:

- **Lockstep with Spike** compares every retired instruction's register write and store, so the old value
  returned by an AMO, the SC result and the stored value are all checked against an independent model for the
  instructions run, in both the plain and the compressed assemblies. It does not check the loaded value of LR
  separately from the register write, nor the address of a load (the log lacks them; the data is checked through
  `rd`).
- **The directed tests were checked by mutation.** Each of these faults, put into a copy of the RTL, makes at least one
  test fail: SC always succeeding; SC not clearing the reservation; trap and MRET not clearing it; MIN with an
  unsigned compare; the SC address ignored; a granule of 8 bytes; the misaligned cause 4 for an AMO; the AMO result
  taken before the read is captured. The one test that catches the missing trap clear is `amo_resv_trap.S`, which
  is why it exists although Spike cannot be its reference.
- **riscv-formal.** The vendored riscv-formal has no A specs. `tests/formal/insns_a` holds specs of LR and the nine
  AMOs written from the unprivileged specification (`gen_a_insns.py`), in the shape of its own `insn_*.v`; the
  check builds them into the `insn` check for the core's retire stream, and the rest of the subset (`reg`, `pc_fwd`,
  `pc_bwd`, `liveness`, `unique`, `causal`) runs with the A instructions legal. `SC.W` has no spec, because its
  result depends on the reservation, which the retire interface does not carry; it is checked by the tests above.
  Formal results are bounded (the depths in `tests/formal/brv32p/checks.cfg`) and cover the core with free memory
  and no caches: the cache is not part of this proof.
- **Not covered:** a second master; the A instructions in the pyuvm D-cache environment (an AMO is a load then a
  store at the cache port, both of which that environment drives, but the sequence itself is not in it); Fmax;
  the QEMU model's A extension against this core on a real kernel (the next step); mutants of the new decode and
  `misa` in the unit-bench mutation set (the benches themselves were extended, the mutant list was not).

## 6. Proposed text for README, specification and site

(Other pull requests are merging on `README.md`, `doc/specification.md` and `site/`, so these are proposals only.)

**README.md, in the ISA line and the feature list:** "RV32IMAC: the A extension (LR.W, SC.W and the nine AMO*.W,
single hart, word-granule reservation cleared by SC, traps and MRET) is described in
[doc/a_extension.md](doc/a_extension.md); `misa` reads `0x40001105`." Add `doc/a_extension.md` to the document list
and `tests/directed/amo_*.S` to the directed-test list. In the lockstep row of the results table, add `amo_periph` (Spike has
no peripherals) and `amo_resv_trap` (Spike keeps an LR/SC reservation across a trap, the core clears it) to the tests
that check themselves instead of running in lockstep.

**doc/specification.md, ISA table:** change REQ-ISA-1 to "The core implements RV32IMAC" and add REQ-ISA-6: "The A
extension: LR.W, SC.W and the AMO*.W of the unprivileged specification for one hart; acceptance: `rv32ua-p-*`
plain and with C in lockstep, the `amo_*` directed tests, riscv-formal specs of LR and the nine AMOs; **Met**", with
the detail in [a_extension.md](a_extension.md). Update REQ-ISA-5's neighbour for Linux (REQ-SW-4) to say that the A
extension is in place.

**site, ISA / verification page:** "Atomics: LR/SC and the nine AMO word operations, single hart. An AMO is a read and
a write in the MEM stage with the pipeline held, so no interrupt or other master falls between them. One word
reservation, cleared by SC, traps and MRET. Checked against Spike on the riscv-tests atomic suite, six directed
tests (every operation on corner values, reservation rules, misaligned traps, hazards, reservation across
interrupts, peripheral window), a random-stream block, and riscv-formal specs written for the purpose. Fmax not
yet measured with the change."
