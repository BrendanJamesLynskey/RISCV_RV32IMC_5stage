# BRV32P test plan

What is checked, by which test, against which coverage points, with what status. The requirements (the `REQ-*` ids)
are in [../specification.md](../specification.md); the layers and what each proves are in [README.md](README.md).
Terms are the plain industry ones: a *feature* is a behaviour the core must have, a *test* is a run that checks it,
a *coverage point* is a bin that says the test reached the situation, a *sign-off* is the stage's exit criterion.
Status: **closed** (checked, evidence in the repository), **partial** (checked with a stated gap), **open** (not
checked yet, with the stage that will).

## 1. Features, tests and coverage

| Feature | Tests | Coverage points | Status |
|---|---|---|---|
| RV32I base: arithmetic, logic, shifts, compares | `rv32ui` ISA tests in lockstep with Spike; riscv-formal `insn_*` (RV32I); `tests/units/test_alu.py`, `test_decoder.py`; random `arith` and `chain` blocks | alu bench: 11 ops, 9 operand corners, 3 result classes; covtrace `value` 50 of 54 | closed |
| M: multiply, divide | `rv32um`; riscv-formal (multiply and divide are stand-ins, not proved); `test_muldiv.py` (the divider: 33-cycle latency, `hold`, `kill`, division by zero, overflow); random `chain` | muldiv bench: 4 ops, 9 cases | partial: the multiplier is inline in the core, checked by lockstep only |
| C: compressed | `rv32uc`; `test_rvc.py` (all 49,152 encodings); riscv-formal; random `rvc` blocks (branches into compressed code) | rvc bench: 26 instructions, 2 flags | done: all 1,633 reserved encodings must trap (the reserved-RVC-encoding bug, fixed); `test_rvc.py` and `tests/rvc_reserved/` |
| Loads and stores, all widths | `rv32ui`; directed `misaligned`; pyuvm D-cache environment (every width, sign, partial store); random `mem` blocks | dcache env: 24 access x outcome bins, 4 sign bins | closed |
| Branches and jumps, prediction | `rv32ui` branches under the five predictor kinds (CI); random `branch`; `tests/bench/` model of the predictors; jumps, calls and returns (2 Dec 2026): `tests/units/test_bp.py` (21 bins, 17 mutants killed), directed `ras_calls`, `dsp_ras_loop`, `ras_events`, random `call` blocks (`CALLS=1`) | covtrace `branch` 11 of 12 | closed |
| Forwarding and hazards | `test_hazard.py`; every ISA test's pipeline-trace check; random `chain` | hazard bench: 10 forwarding, 7 stall, 4 flush bins; covtrace `fwd` 45 of 52, `stall` 28 of 33 | closed |
| CSR file, `mcycle`, `minstret`, `mhpm*`, `mcountinhibit` | `test_csr.py` (30,000 cycles against a model); `test_decoder.py` (every CSR address and funct3 against an independent list of implemented CSRs); directed `csrw_mret`, `csr_counters`, `hpm`, `csr_illegal`; counter replay `hpm_check.py`; random `csr` block | csr bench: 20 CSRs, 3 ops, 13 events (mret with a CSR write, trap with a CSR write, inhibit, event reassignment) | done: `mstatus.MPP` reads M (the `mstatus.MPP` bug, fixed; `tests/directed/mstatus_mpp.S`) |
| Traps and exceptions | directed `misaligned`, `csrw_mret`, `csr_illegal` (WFI, unimplemented CSRs, read-only writes); random `trap` blocks (ecall, ebreak, misaligned, illegal); riscv-formal `causal`, `liveness` | covtrace `trap` 6 of 7 | closed |
| Interrupts: timer, external, nested | directed `timer_irq`, `dsp_irq` (self-checking: Spike has no timer); FreeRTOS tick on RTL and model | UVM bench (V4): timer, external, nested bins in `brv32p_cov` | done in the UVM bench (local, xsim): 1,164 interrupts (677 timer, 487 external, 59 nested) checked against Spike; not in CI ([04-uvm.md](04-uvm.md)) |
| Data cache | pyuvm environment (section 3 of `03-cocotb-pyuvm.md`); SVA proof of one tracked word against flat memory (bounded); directed `periph_uncached`; cache sweeps | 56 bins: hit, miss, eviction (under hold, slow memory, back to back), uncached, bypass, LRU | closed (REQ-MEM-3) |
| Instruction cache | directed `fence_i_warm`, `fence_i_fill`; ISA tests (every fetch goes through it) | covtrace `cache`: instruction-cache misses | partial: no proof, no environment of its own |
| AXI fabric | SVA proof, unbounded (`abc pdr`); the AXI monitor of the pyuvm environment (no X on VALID, AW with W, one read open) | none | closed |
| Peripherals: GPIO, UART, timer | SoC testbenches (Verilog and cocotb); directed `periph_uncached` | none | partial: the GPIO interrupt is untested (REQ-INT-4) |
| Xbrvdsp, Zk*, GF, mod-q extensions | directed tests with a Spike model of each; ML-KEM whole runs in lockstep; decoder bench (every documented encoding legal, every near miss illegal) | decoder bench: 21 encoding rules | closed |
| Zkr entropy source | `tests/run_zkr_tests.sh`; SVA proofs of the sticky `DEAD` state and the seed access rules | none | closed |
| Secure boot | secure-boot runs (good image, one flipped bit, a rogue ROM); SVA proofs of the fuse block and the gate | none | closed (simulation only) |
| Constant-time (Zkt) | cycle-count test on AES and syndromes; Decaps timing harness | none | closed (cycles only) |

## 2. Where the checks come from

| Stage | What it adds | Where |
|---|---|---|
| V1 | riscv-formal on the retire stream (115 checks in the CI gate), SVA proofs of the fabric and the D-cache | [01-formal.md](01-formal.md) |
| V2 | random programs in lockstep with Spike (40 per pull request, 300 nightly), coverage from the pipeline traces | [02-random-and-coverage.md](02-random-and-coverage.md) |
| V3 | eight unit benches with models and bins, the D-cache pyuvm environment, mutation testing, cache events in the trace, the nightly page | [03-cocotb-pyuvm.md](03-cocotb-pyuvm.md) |
| V4 | SystemVerilog UVM in xsim: the interrupt agent, a per-retirement Spike comparison, the same cache environment in SV | [04-uvm.md](04-uvm.md) (local only: xsim needs Vivado) |

## 3. Sign-off

A stage is signed off when every row's threshold is met; a row that is not is a stated gap, not a rounding.

| Stage | Criterion | Threshold | Result |
|---|---|---|---|
| V1 | riscv-formal fast subset (CI gate: 115 checks, with the A-extension and B-extension specs) | 115 of 115 pass | 115 of 115 (depth 12 to 28; the full-depth run was not made); the 28 Nov 2026 run of `01-formal.md` was 76 of 76, before the A and B extensions |
| V1 | AXI fabric SVA | pass, unbounded | pass |
| V1 | D-cache SVA | pass to the stated depth | pass (one tracked word, bounded) |
| V2 | fixed-seed random batch in lockstep | 100% of 40 seeds | 40 of 40 |
| V2 | coverage per bin set, all sources together | at least 80% of cells, every empty cell listed | branch 91.7, fwd 86.5, stall 84.8, trap 85.7, value 92.6 |
| V3 | unit benches | 100% of tests pass | 37 of 37 (with the cache environment at two sizes) |
| V3 | unit and cache coverage | every declared bin hit | 361 of 361 bins |
| V3 | mutation check | at least 90% killed per block, every survivor explained | 191 of 198 (96%); the 7 survivors are equivalent faults, explained |
| V3 | REQ-MEM-3, eviction under load | at least 100 evictions in a run with slow memory and hold, all checked | 483 evictions in one run |
| V3 | nightly | the nightly workflow's numbers are published | `site/data/nightly_history.json`, first scheduled run pending |
| V4 | UVM regression (8 programs x 7 tests) | 100% of runs pass, no scoreboard mismatch | 56 of 56; 72,086 instructions compared with Spike (local only) |
| V4 | UVM mirrored coverage | every reachable bin hit, every empty bin listed | 104 of 126; the 22 empty bins listed in `tests/uvm/logs/coverage_report.md` (generator constraints): **gap** |

The sign-off figures are read from the logs named in the stage's document; none is an estimate.
