# Verification of BRV32P: layers and evidence

What each layer of checking proves, what it does not, and where the log is. A result is claimed here only
if a log or a CI job backs it.

| Layer | What it proves | What it does not prove | Evidence |
|---|---|---|---|
| ISA tests in lockstep with Spike | every RV32I/M/C instruction, hazards and the directed extension tests match Spike instruction by instruction | instructions or operand values not in a test | CI job `isa` |
| Directed tests with mutants | each seeded RTL fault is caught by a directed test | faults nobody seeded | `tests/directed` |
| riscv-formal on RVFI (V1) | the retire stream obeys the RV32IMC specification for every instruction sequence up to the check's depth, with arbitrary memory behaviour | arithmetic of mul/div (stand-ins, see 01-formal.md), the caches, the bus, anything past the depth | [01-formal.md](01-formal.md), CI job `formal`, `tests/formal/logs/` |
| SVA-style proofs on the fabric and D-cache (V1) | the AXI fabric obeys AXI4-Lite VALID/READY rules (unbounded); the D-cache returns the data a flat memory holds, one tracked word, to a bounded depth | other words at once, the I-cache | [01-formal.md](01-formal.md), `tests/formal/logs/` |

| A extension (LR/SC, AMOs) | the nine AMO*.W and LR/SC match Spike (riscv-tests `rv32ua`, six directed `amo_*` tests, a random `amo` block), the reservation rules, trap and MRET clearing it, misaligned traps, hazards; riscv-formal specs of LR and the nine AMOs hold on the retire stream to the check's depth; each seeded fault is caught | SC.W in riscv-formal (its result needs the reservation); a second bus master; Fmax | [../a_extension.md](../a_extension.md), CI jobs `isa`, `random`, `formal` |

| Random streams in lockstep with Spike (V2) | 40 fixed-seed programs of mixed hazards, compressed code, CSR traffic and traps match Spike instruction by instruction | instruction mixes the generator does not draw; interrupts (no IRQ agent yet); cache events | [02-random-and-coverage.md](02-random-and-coverage.md), CI job `random`, `tests/random/logs/` |
| Functional coverage from pipeline traces (V2) | which hazard, stall, branch, trap and operand-corner cells the tests reach, per source (directed, ISA, random), with the empty cells listed | that a hit cell was checked (only lockstep checks) | [02-random-and-coverage.md](02-random-and-coverage.md), `tools/covtrace` |

| Unit benches (V3) | each of the ALU, divider, decoder (base ISA, scalar crypto and the documented extension encodings), RV32C expander (all 49,152 encodings), hazard unit and CSR file equals its Python model on every vector, and every declared coverage bin is hit | the multiplier (inline in the core, not a unit); anything the models share with the RTL by being written from the same understanding | [03-cocotb-pyuvm.md](03-cocotb-pyuvm.md), CI job `benches`, `tests/units/logs/` |
| pyuvm D-cache environment (V3) | the D-cache behind the real AXI fabric returns what a flat memory holds under random, eviction-storm and peripheral-bypass traffic, with slow memory and the core holding MEM; it fills and evicts as the LRU policy says; no store is lost; the peripheral window sees exactly the core's accesses | the I-cache; more than one core; a cache with a different `WAYS` or line size | [03-cocotb-pyuvm.md](03-cocotb-pyuvm.md), CI job `benches`, `tests/pyuvm/logs/` |
| Mutation check (V3) | the benches fail on 104 of 108 seeded faults in seven blocks; each survivor is explained | faults nobody seeded; that a killed mutant was killed for the right reason | [03-cocotb-pyuvm.md](03-cocotb-pyuvm.md), nightly workflow, `tests/units/logs/mutation.md` |
| Cache events in the trace (V3) | which cache hit, miss, eviction and uncached cells the tests reach | whether a hit cell was checked | [03-cocotb-pyuvm.md](03-cocotb-pyuvm.md), `tools/covtrace` |
| UVM environment around the whole SoC, in xsim (V4) | 56 runs (8 random programs x 7 tests, some with random memory wait states) pass: 72,086 program instructions match Spike, and 1,164 interrupts (timer, external, 59 nested) are checked for mepc against Spike's next pc, the cause, the entry and return of the handler, and that no request is lost; coverage crosses instruction class x hazard and interrupt cause x the instruction it landed on | the handlers' own instructions against Spike (Spike cannot take an interrupt at a chosen instruction, and there is no library to link); interrupt sources other than the timer and one GPIO pin; cache internals | [04-uvm.md](04-uvm.md), `tests/uvm/logs/`. **Local only**: xsim needs Vivado, which CI does not have |

The test plan, with each feature's tests, coverage points and the staged sign-off table, is [testplan.md](testplan.md).

Two compliance bugs found by the V3 benches are fixed: reserved compressed encodings now trap (exhaustive check
`tests/rvc_reserved/run_rvc_reserved.sh`, directed `tests/directed/rvc_reserved.S`) and `mstatus.MPP` reads `0b11`
(`tests/directed/mstatus_mpp.S`); every Spike run uses `--priv=m`. See "Bugs found and fixed" in the top-level README.

Gate for the Fmax work: every `fmax-*` pull request must pass `tests/formal/run_subset.sh` before it is merged.
