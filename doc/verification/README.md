# Verification of BRV32P: layers and evidence

What each layer of checking proves, what it does not, and where the log is. A result is claimed here only
if a log or a CI job backs it.

| Layer | What it proves | What it does not prove | Evidence |
|---|---|---|---|
| ISA tests in lockstep with Spike | every RV32I/M/C instruction, hazards and the directed extension tests match Spike instruction by instruction | instructions or operand values not in a test | CI job `isa` |
| Directed tests with mutants | each seeded RTL fault is caught by a directed test | faults nobody seeded | `tests/directed` |
| riscv-formal on RVFI (V1) | the retire stream obeys the RV32IMC specification for every instruction sequence up to the check's depth, with arbitrary memory behaviour | arithmetic of mul/div (stand-ins, see 01-formal.md), the caches, the bus, anything past the depth | [01-formal.md](01-formal.md), CI job `formal`, `tests/formal/logs/` |
| SVA-style proofs on the fabric and D-cache (V1) | the AXI fabric obeys AXI4-Lite VALID/READY rules (unbounded); the D-cache returns the data a flat memory holds, one tracked word, to a bounded depth | other words at once, the I-cache | [01-formal.md](01-formal.md), `tests/formal/logs/` |

Stages V2 (random streams and coverage), V3 (cocotb/pyuvm unit benches) and V4 (UVM) add rows as they land.

Gate for the Fmax work: every `fmax-*` pull request must pass `tests/formal/run_subset.sh` before it is merged.
