# Random instruction streams and coverage

This walkthrough is stage V2 of the verification track. Directed and ISA tests check what someone thought of.
Random streams check what nobody did, and a coverage model says which situations the checking has actually
seen. The course parts to read alongside it are Part 2.3 (constrained random), 2.5 (coverage) and Part 7
(closure).

```bash
tests/random/run_random.sh 40 1 60     # 40 seeds from seed 1, 60 blocks each; lockstep with Spike
tests/isa/run_isa.sh                   # the ISA and directed tests; writes the .pipe traces too
cd tools/covtrace && cargo build --release
tools/covtrace/target/release/covtrace --holes directed=tests/isa/build/directed-*.pipe ...   # coverage tables
```

## 1. The generator

`tests/random/gen_random.py <seed> [blocks]` writes one assembly program. It is a generator of our own, about 250
lines: riscv-dv's Python generator (pygen) is built for a different trap environment and is not pinned here, and
the brief allows a small own generator in that case. One seed gives one program, always the same.

A program is a sequence of blocks, each of one category, chosen with weights:

| Block | What it makes |
|---|---|
| `arith` | random R-type, I-type, shift, M-extension instructions on registers loaded with corner values |
| `chain` | each instruction reads the previous result: forwarding from EX/MEM and MEM/WB, multiply and divide results used at once |
| `mem` | loads and stores of byte, half and word, a load followed straight away by a use, a store then a load of the same word |
| `branch` | forward branches (taken and not), bounded loops (the predictor learns them), `jal`, `jalr` through a register |
| `rvc` | explicit compressed instructions, compressed branches and jumps, so 32-bit instructions land on halfword boundaries |
| `csr` | `csrrw/s/c` and the immediate forms on `mscratch` |
| `trap` | `ecall`, `ebreak`, a misaligned load or store, an illegal word; the handler skips the instruction |
| `call` | only with `calls` (`CALLS=1 run_random.sh`, added 2 Dec 2026; the seeds without it are unchanged): subroutines nested up to seven deep, called by `jal`, `c.jal`, `jalr`, `c.jalr` through x1 or x5 and returning by `ret`, `c.jr`, `jr x5`; coroutine swaps; calls in loops and on a skipped path; an ECALL inside a subroutine; tail jumps. 200 seeds pass in lockstep with Spike |
| `bitmanip` | only with `zb` (`ZB=1 run_random.sh`, added 3 Dec 2026; the seeds without it are unchanged): every Zba, Zbb and Zbs instruction on corner-value registers, in chains whose results feed the next instruction, as a branch operand, as the address of a load (through `sh2add` or `add`), behind a load, a multiply and a divide, with shift amounts 0 to 31; combines with `amo` and `calls` (CI: seeds 1 to 40 of each of the three, 120 programs, and a nightly batch of 100) |
| `zcb` | only with `zc` (`ZB=1 ZC=1 run_random.sh`, added 3 Dec 2026; the seeds without it are unchanged): Zcb's `c.lbu`, `c.lhu`, `c.lh`, `c.sb`, `c.sh` on the data buffer (offsets 0 to 3, halves 0 and 2), `c.zext.b`, `c.sext.b`, `c.zext.h`, `c.sext.h`, `c.not` and `c.mul` on corner-value registers, in chains, straight behind a load, as a branch operand and mixed with 32-bit instructions so that those straddle fetch words; Zicond's `czero.eqz` and `czero.nez` with the condition zero and non-zero; combines with `amo` and `calls` (CI: seeds 1 to 40 of each of the three, and a nightly batch of 100) |

Control flow is forward-only apart from loops with a dedicated counter register, so every program stops. The
program installs its own trap handler (`rnd_trap`: `mepc += 4; mret`) and ends with the environment's pass
sequence, a store to `tohost`.

`tests/random/run_random.sh` builds each program, runs it on the core in Icarus, runs Spike with `--log-commits`,
and compares the two logs instruction by instruction (`tests/isa/lockstep.py`), the same way the ISA tests are
checked. `scripts/pipeview.py` also checks the pipeline trace against the retire trace. A failing seed is rerun
with `run_random.sh 1 <seed>`.

Which stream the coverage comes from: the retire trace (`+trace=`) is the list of retired instructions, the same
signals the RVFI port of V1 is built from. The Icarus flow does not build RVFI (it exists in formal builds only), so
the coverage model reads the `+pipe=` trace, not the RVFI log.

## 2. The coverage model

`tools/covtrace` is a small Rust crate (library plus the `covtrace` binary, 4 unit tests, no dependencies). It reads
`+pipe=` traces and counts hits in six bin sets, each a cross of two small enumerations. Five came first (below); the sixth, `cache`, follows the table:

| Bin set | Cells | Counted when |
|---|---|---|
| `value` | instruction class x result corner (zero, one, all ones, int max, int min, other), 9 classes that write a data value | the instruction is in write-back |
| `fwd` | forwarding source (EX/MEM or MEM/WB) and operand (rs1, rs2) x consumer class, 13 classes | an instruction leaves EX |
| `stall` | stall cause x stage held, flush cause x stage squashed | the cycle has both signals high |
| `branch` | control class (branch, jal, jalr, and the compressed ones) x predicted or mispredicted | an instruction leaves EX |
| `trap` | trap cause: illegal, breakpoint, load or store misaligned, ecall, timer, external interrupt | a trap is entered |

The `cache` set (outcome hit, miss, evict, uncached x load, store, plus instruction-cache misses; 9 cells) was added in stage V3, when the
trace gained six cache-event fields (`doc/verification/03-cocotb-pyuvm.md`). A trace without them shows "no data", not empty cells. The branch cells say "predicted", not "predicted taken": the trace
records the prediction at fetch and the outcome in EX, and does not tie one to the other.

## 3. Results

Directed tests (re-run for stage V3 with the cache-event fields: 21 tests), the upstream ISA tests and 40 random programs, from `tests/random/logs/coverage_tables.txt`:

| bin set | directed | isa | random | all |
|---|---|---|---|---|
| branch | 9/12 | 11/12 | 10/12 | 11/12 (91.7%) |
| cache | 9/9 | 5/9 | 5/9 | 9/9 (100.0%) |
| fwd | 33/52 | 40/52 | 39/52 | 45/52 (86.5%) |
| stall | 23/33 | 17/33 | 22/33 | 28/33 (84.8%) |
| trap | 5/7 | 0/7 | 5/7 | 6/7 (85.7%) |
| value | 24/54 | 36/54 | 49/54 | 50/54 (92.6%) |

Forty random seeds (about 24 thousand retired instructions) cover more value and trap cells than all the
directed tests and the ISA tests, and match the ISA tests on branches and forwarding. The empty cells are the
useful part: `covtrace --holes` lists them. Some cannot be hit by design (a `csr_use` never holds EX; only
a multi-cycle divide or a data stall does), some are the next random constraint to write (`mul x int_max`,
`lui_auipc x all_ones`, the external interrupt: the random streams do not drive the IRQ lines yet, which is the
interrupt agent of V4).

`tools/covtrace/crosscheck.py` recounts the same traces in Python, with no shared code, and compares every
stall, flush and trap cell, the retired count and the value-bin total. The value bins count data results only, so the
Python side leaves out the write-backs of jumps (`jal`, `jalr`, `c.j`, `c.jal`, `c.jr`, `c.jalr`): they write a link
address, or `x0`, and have no corner value to hit. The two agree on every trace tried.

## 4. A bug the random streams found

Seed 1, the first random program, did not finish. The core executed the same four instructions forever. The
trap handler did `csrw mepc, t5` and then `mret`. The CSR write is done in MEM; the `mret` is in EX in the same
cycle. The CSR file took the `mret` branch of its priority chain and dropped the write, so `mret` went back to the
old `mepc`, trapped again, and so on. Spike returned to the new `mepc`. Found by lockstep (a mismatch of the first
handler return), minimised to `tests/directed/csrw_mret.S` (three cases: `csrw mepc; mret`, with one instruction
between, and `csrw mstatus; mret`), fixed in `rtl/core/csr.v`: the `mret` and a CSR write in the same cycle both
take effect, and `mepc_out` returns the value being written. The riscv-formal checks cannot see it: riscv-formal
has no model of `mret`. The directed test fails on the old core (`tests/random/logs/csrw_mret_before_fix.txt`)
and passes on the new one. After the fix all 113 ISA, directed and new tests pass and the 40 random seeds match
Spike.

## 5. Exercises

Stubs are in `exercises/`, answers on the `solutions/V2` branch. `pytest exercises/<name>` fails until you
finish; `COURSE_SOLUTIONS=1 pytest exercises/<name>` runs the reference solution.

1. **`v2e1_hole`: hit an empty cell.** The table says no test makes a multiply write `0x7fffffff`
   (`mul x int_max`). Write the constraint: assembly for `block(r)` that does it. The test runs it on Spike and
   looks for the cell.
2. **`v2e2_bin`: a covergroup-equivalent bin.** Write `corner(v)` in Python, the six bins of covtrace's
   `corner()` and a seventh, `pow2`. Mind the order: the first matching bin wins.

Questions to check yourself:

<details><summary>Why does a passing random run prove less than a passing formal check?</summary>
It proves only that the cases the generator produced behave like Spike. Formal covers every case up to the depth;
random covers the cases it happened to draw, and the coverage table says which kinds it drew.
</details>

<details><summary>Why compare with Spike at every retirement, not only at the end?</summary>
The first mismatch is the bug's address. At the end the difference may have moved, been overwritten, or never
shown (a program that loops forever has no end to compare).
</details>

<details><summary>The "fwd" bin `mem_wb.rs2 x div` is empty. Is that a hole in the tests or in the design?</summary>
Neither is certain from the table: it is reachable (a `div` whose second operand was written two instructions
earlier), so it is a hole in the tests. A cell that cannot be reached by design is a bin to remove, with the reason.
</details>
