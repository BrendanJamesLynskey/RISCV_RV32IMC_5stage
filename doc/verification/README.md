# Verification of BRV32P: layers and evidence

What each layer of checking proves, what it does not, and where the log is. A result is claimed here only
if a log or a CI job backs it.

| Layer | What it proves | What it does not prove | Evidence |
|---|---|---|---|
| ISA tests in lockstep with Spike | every RV32I/M/C instruction, hazards and the directed extension tests match Spike instruction by instruction | instructions or operand values not in a test | CI job `isa` |
| Directed tests with mutants | each seeded RTL fault is caught by a directed test | faults nobody seeded | `tests/directed` |
| riscv-formal on RVFI (V1) | the retire stream obeys the RV32IMC specification for every instruction sequence up to the check's depth, with arbitrary memory behaviour | arithmetic of mul/div (stand-ins, see 01-formal.md), the caches, the bus, anything past the depth | [01-formal.md](01-formal.md), CI job `formal`, `tests/formal/logs/` |
| SVA-style proofs on the fabric and D-cache (V1) | the AXI fabric obeys AXI4-Lite VALID/READY rules (unbounded); the D-cache returns the data a flat memory holds, one tracked word, to a bounded depth | other words at once, the I-cache | [01-formal.md](01-formal.md), `tests/formal/logs/` |

| Random streams in lockstep with Spike (V2) | 40 fixed-seed programs of mixed hazards, compressed code, CSR traffic and traps match Spike instruction by instruction | instruction mixes the generator does not draw; interrupts (no IRQ agent yet); cache events | [02-random-and-coverage.md](02-random-and-coverage.md), CI job `random`, `tests/random/logs/` |
| Functional coverage from pipeline traces (V2) | which hazard, stall, branch, trap and operand-corner cells the tests reach, per source (directed, ISA, random), with the empty cells listed | that a hit cell was checked (only lockstep checks); cache cells (no data) | [02-random-and-coverage.md](02-random-and-coverage.md), `tools/covtrace` |

| UVM environment around the whole SoC, in xsim (V4) | 56 runs (8 random programs x 7 tests, some with random memory wait states) pass: 72,086 program instructions match Spike, and 1,164 interrupts (timer, external, 59 nested) are checked for mepc against Spike's next pc, the cause, the entry and return of the handler, and that no request is lost; coverage crosses instruction class x hazard and interrupt cause x the instruction it landed on | the handlers' own instructions against Spike (Spike cannot take an interrupt at a chosen instruction, and there is no library to link); interrupt sources other than the timer and one GPIO pin; cache internals | [04-uvm.md](04-uvm.md), `tests/uvm/logs/`. **Local only**: xsim needs Vivado, which CI does not have |

Stage V3 (cocotb/pyuvm unit benches) adds its row when it lands.

Gate for the Fmax work: every `fmax-*` pull request must pass `tests/formal/run_subset.sh` before it is merged.
