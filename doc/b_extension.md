# The B extension: Zba, Zbb and Zbs

The B extension is the ratified bit-manipulation extension. It is three extensions that are named and implemented
together: **Zba** (address generation), **Zbb** (basic bit manipulation) and **Zbs** (single-bit instructions).
These requirements extend the core specification ([specification.md](specification.md), REQ-ISA-7) and are the
reference the tests below are read against. The encodings are the standard ones (ratified version 1.0.0 of the
bit-manipulation extensions, the RV32 forms); GCC emits them with `-march=..._zba_zbb_zbs`, and Spike and riscv-formal
implement them, so lockstep and the formal checks need no model of this project's own.

## 1. What is implemented

| Extension | Instructions | Count |
|---|---|--:|
| Zba | `sh1add`, `sh2add`, `sh3add` | 3 |
| Zbb | `andn`, `orn`, `xnor`; `clz`, `ctz`, `cpop`; `max`, `maxu`, `min`, `minu`; `sext.b`, `sext.h`, `zext.h`; `rol`, `ror`, `rori`; `orc.b`, `rev8` | 18 |
| Zbs | `bclr`, `bclri`, `bext`, `bexti`, `binv`, `binvi`, `bset`, `bseti` | 8 |

That is the 29 instructions of the three extensions on RV32. `zext.h` is `pack rd, rs1, x0` (the RV32 encoding), and the
64-bit forms (`.uw`, `.w`, `slli.uw`, `add.uw`) do not exist on RV32. `misa` reads `0x40001107`: bit 1 (B) is set, with I,
M, A and C. The ISA string, with Zcb and Zicond ([zcb_zicond.md](zcb_zicond.md)), is `RV32IMACB_Zicond_Zicsr_Zifencei_Zcb_Zba_Zbb_Zbkb_Zbkc_Zbkx_Zbs_Zknd_Zkne_Zknh_Zkr_Zkt_Xbrvdsp`
(single-letter extensions in the canonical order I, M, A, C, B; the multi-letter ones in the alphabetical order the
specification asks for).

**Zbkb overlap.** Seven of the Zbb instructions were already in the core as part of Zbkb, the cryptography subset of
bit manipulation (`andn`, `orn`, `xnor`, `rol`, `ror`, `rori`, `rev8`), and so is `zext.h` (as `pack` with `x0`).
They keep their one implementation; the 21 instructions of B that were not there (3 Zba, 10 Zbb, 8 Zbs, counting
`zext.h` as present) are new.

## 2. Requirements

| ID | Requirement | How it is verified | Status |
|---|---|---|---|
| REQ-B-1 | Every Zba, Zbb and Zbs instruction executes as the bit-manipulation specification says, for every operand: shift amounts use the low five bits of `rs2`; `clz` and `ctz` of zero are 32; `min` and `max` compare signed, `minu` and `maxu` unsigned; `sext.b` and `sext.h` replicate the top bit of the byte or half; `orc.b` turns every non-zero byte into `0xFF`. | `riscv-tests` `rv32uzba`, `rv32uzbb` and `rv32uzbs` (29 tests), `tests/directed/zb.S` (every instruction on corner operands against a Python model of the specification), the unit bench `tests/units/test_zb.py`; the first three run on the core in lockstep with Spike | Met |
| REQ-B-2 | The B instructions interact correctly with the pipeline: forwarding from EX, MEM and WB into either operand, a result used as a branch operand or a load address in the next instruction, an instruction straight behind a load (the load-use stall) or a multiply or divide, and back to back. | `zb.S` (chains and behind a load and a multiply), the random `bitmanip` block (seeds 1 to 40 each plain, with AMO and with calls), all in lockstep with Spike and the pipeline trace check | Met |
| REQ-B-3 | The B extension does not change the result or the cycle count of code that does not use it. | The ISA and directed tests and the 40 plain random seeds (cycles and retired instructions per test, before and after); the benchmark and ML-KEM runs built without B | Met |
| REQ-B-4 | `misa` reports B: bit 1 set, value `0x40001107`. | The CSR unit bench against its model, `tests/directed/csr_illegal.S` in lockstep (Spike with Zba, Zbb and Zbs reads the same value), a mutant that clears the bit | Met |
| REQ-B-5 | The B extension keeps the timing margin of REQ-FPGA-5 on the board builds. | Vivado setup slack of the board-top and soak builds at 50 MHz | Met on the board-top and soak builds (+1.540 ns and +0.672 ns); the other board builds are not rebuilt (REQ-FPGA-5 stays Partly met) |
| REQ-B-6 | The decoder routes exactly the B encodings to the extension unit: a near miss (a reserved value of `funct7`, a `clz`-group `rs2` field other than 0, 1, 2, 4 or 5) is not taken for one. | The decoder unit bench against its model: the `funct7` values of the B opcodes with every `funct3`, and all 32 values of the `rs2` field of the `clz` group | Met |

### Why each requirement

- **REQ-B-1** (every instruction, every operand). The instructions are small and the operand corners are where they go wrong:
  `clz` of zero, `ctz` of zero, a shift index above 31 (only the low five bits count), `min` and `max` on the sign boundary
  where a signed and an unsigned compare disagree, `sext.b` of 0x80. A test on a few random operands passes a design that
  has one of these wrong, which is why the criterion names riscv-tests, a directed test of the corners and a unit bench.
- **REQ-B-2** (the pipeline). A result of the extension unit is forwarded like an ALU result, and a mistake in the hazard
  conditions would show only for an instruction that reads it in the next cycle, behind a load, or as a branch operand,
  so the random block and the directed chains put B results in those places.
- **REQ-B-3** (no change for code that does not use B). The feature must not cost code that ignores it; the criterion is the
  cycle count of every existing test, which is exact, unlike a timing claim.
- **REQ-B-4** (`misa`). Software that probes for the extension reads `misa`; the value has to match what is implemented, and a
  mutant that clears the bit has to fail a test.
- **REQ-B-5** (timing). The count instructions are the widest logic in the execute stage. REQ-FPGA-5 keeps 0.5 ns of slack at
  the board clock, so the extension may spend margin but not the whole of it.
- **REQ-B-6** (decode). The decoder sends an instruction to the extension unit by its encoding, so a pattern that is too wide
  takes over words the core executes as base instructions (an OP word with an unassigned `funct7` runs as the instruction its
  `funct3` names), and one that is too narrow leaves a B instruction to run as the wrong base instruction. The near misses are
  tested as well as the encodings themselves.

## 3. How it is built

**Decode** (`rtl/core/decoder.v`). A new term `is_zb` marks the OP and OP-IMM encodings of Zba, Zbb and Zbs that Zbkb did
not already route, and the same write-back select as `is_zk` (the extension result, `WB_DSP`) takes them to the
extension unit. No control bit was added (`CTRL_W` is unchanged). The decoder does not raise an illegal-instruction trap for
the reserved values of these opcodes, as it did not before (an OP word with an unassigned `funct7` still executes as the base
instruction its `funct3` names), so a reserved encoding next to a B one is not trapped.

**Execution** (`rtl/core/zk_unit.v`, the unit that already holds Zbkb). One combinational result, in EX, from the forwarded
operands, taken through the extension write-back select. It holds no state.

- `sh1add`, `sh2add`, `sh3add`: `(rs1 << n) + rs2`, a 32-bit adder after a 3-way shift mux (n from `funct3`).
- `min`, `max`, `minu`, `maxu`: a signed and an unsigned compare of the operands, `funct3[0]` choosing which, and a 2:1 select.
- `bclr`, `bset`, `binv`, `bext` and the immediate forms: a one-hot mask from the five-bit index (`rs2[4:0]` or the
  immediate), and one AND-NOT, OR, XOR or bit select.
- `clz` and `ctz` share one leading-zero counter: `ctz` counts on the bit-reversed operand. The counter halves its search
  window five times (16, 8, 4, 2, 1 bits), each step a zero test and a 2:1 select; zero gives 32.
- `cpop`: a tree of small adders, 16 two-bit sums, 8 three-bit, 4 four-bit, 2 five-bit, one six-bit.
- `sext.b`, `sext.h`: sign replication; `orc.b`: four 8-input ORs, each fanned out to a byte.
- `andn`, `orn`, `xnor`, `rol`, `ror`, `rori`, `rev8`, `zext.h`: Zbkb's logic, unchanged. `rol` still shares the `ror` rotator.

The unit is one cycle in EX like the rest of `zk_unit`; `clz`, `ctz` and `cpop` did not need a second cycle, because the
board builds kept their margin (section 5). There is no change to the hazard unit: a B result is ready at the end of EX, so a
dependent instruction is served by forwarding with no bubble.

**`misa`** (`rtl/core/csr.v`): `0x40001107`.

## 4. Choices and what is not implemented

- **One cycle for every instruction.** The count instructions are the widest logic (a 32-input adder tree, a 32-bit priority
  encoder); the measured slack (section 5) allowed one cycle. A two-cycle path was not built because it was not needed.
- **No illegal-instruction trap for reserved encodings.** As for the base instructions already in the core (see section 3).
- **Not implemented:** the 64-bit forms (no RV64), and Zbc (carry-less multiply: Zbkc's `clmul` and `clmulh` are present but `clmulr`
  is not, so Zbc is not claimed). Zcb and Zicond are separate extensions, not part of B.

## 5. Cost and measurements

Every figure below is labelled: **simulation** (Verilator, cycle-exact for the RTL, GCC 13.2.0, the method of
[industry_benchmarks.md](industry_benchmarks.md)) or **tool estimate** (Vivado 2025.2). Nothing here was measured on the board.
"Before" is `main` at `a169590` with its default build (`-march=rv32imac_zicsr`); "after" is this change with the same
sources built for B (`-march=rv32imac_zicsr_zba_zbb_zbs`; the compiler uses `sh1add`, `sh2add`, `sh3add`, `zext.h`, `sext.h`, `max`, `bexti` and `bset` on CoreMark).

### Performance (simulation)

| Workload | Before | With B | Change |
|---|--:|--:|--:|
| CoreMark/MHz, `-O2`, performance run, 100 iterations | 2.658 (376,253 cycles per iteration) | **2.738** (365,268) | +3.0% |
| CoreMark/MHz, `-O3 -funroll-loops` | 3.009 (332,283) | **3.132** (319,265) | +4.1% |
| CoreMark validation runs (CRCs checked), `-O2`, `-O3 -funroll-loops` | 2.649, 3.002 | 2.724, 3.126 | +2.8%, +4.1% |
| Instructions in CoreMark's timed region, `-O2`, `-O3 -funroll-loops` | 31,323,089; 28,066,386 | 30,375,311; 27,059,808 | -3.0%; -3.6% |
| CPI of the timed region, `-O2`, `-O3 -funroll-loops` | 1.201; 1.184 | 1.203; 1.180 | about the same |
| CoreMark `.text`, `-O2`, `-O3 -funroll-loops` | 8,728; 24,158 bytes | 8,582; 22,778 | -1.7%; -5.7% |
| Embench IoT 1.0 speed per MHz, `-O2`, 19 of 19 benchmarks | 0.780 (geometric SD 1.505) | **0.809** (1.526) | +3.7% |
| Kernel suite (`tests/bench/run_bench.sh`, 70 timed lines, one ELF), cycles; instructions | 2,576,931; 2,103,843 | 2,469,851; 2,003,781 | -4.2%; -4.8% |
| ML-KEM-512 Decaps, reference arithmetic, 64-bit Keccak | 1,487,067 cycles | 1,428,290 | -4.0% |
| ML-KEM-512 Decaps, Xbrvdsp kernels, 64-bit Keccak | 1,173,520 | 1,139,644 | -2.9% |
| ML-KEM-512, all four operations, reference arithmetic; Xbrvdsp kernels | 5,489,489; 4,500,607 | 5,271,056; 4,358,614 | -4.0%; -3.2% |
| ML-KEM-512 Decaps, the fastest build (Xbrvdsp kernels, bit-interleaved Keccak with Zbkb); all four operations | 761,315; 2,835,898 | 758,377; 2,818,504 | -0.4%; -0.6% |

All runs are RTL simulation, 100 iterations for CoreMark, the testbench of `tests/isa/tb_isa.v` with the same caches (8 KB two-way I-cache, 2 KB two-way D-cache) before and after.
"Before" re-runs reproduce the figures of [industry_benchmarks.md](industry_benchmarks.md) exactly (CoreMark 2.658 and 3.009, Embench 0.780). Checks:
the CoreMark validation builds match Spike instruction by instruction (30,509,391 at `-O2` and 27,111,838 at `-O3 -funroll-loops`, `LOCKSTEP=1`); the kernel suite, the three ML-KEM
builds match Spike (3,946,442, 3,220,435 and 2,101,965 instructions, whole programs) and give the model's bytes; all 19 Embench benchmarks pass their own checks.

What the gain is: the compiler emits 112 B instructions in CoreMark's `-O2` code (static: 45 `zext.h`, 29 `sh2add`, 20 `sext.h`,
11 `sh1add`, 3 `max`, 2 `bexti`, 1 `sh3add`, 1 `bset`; 112 of 3,019 instructions), each replacing two or three base ones (an address
scaled and added, a 16-bit mask or sign extension done with a shift pair, a clamp). The CPI does not move, so the speed-up is the
instruction count. The largest single gains are where a library routine is bit-heavy: `nettle-sha256` +34% (rotates, `andn`: 0.90 to 1.20 per MHz),
`crc32` +19%, `nettle-aes` +10%, `huffbench` +4%; nothing in the 19 takes more than 3% more cycles (`wikisort` +2.7%, `nbody` +1.2%).
Those small slowdowns have an equal or smaller instruction count: with B the code moves, and I-cache and straddle effects change by a
few thousand cycles (the same appears in the kernel suite, where `mix` is 4% slower with the same instruction count). A few kernels are the other way
by the same effect, so the kernel suite's per-line changes (-27.6% for `aes_invmix`, +5.0% for `mix_sadd`) are not all the extension's.

**Code that does not use B does not change.** The non-B build of CoreMark on the new RTL takes the same cycles as on the old (376,253 and 332,283 per iteration at `-O2` and `-O3 -funroll-loops`, and the same 31,323,089 instructions in the timed region, as before); the 151 ISA and directed tests that existed and the 40 plain random seeds retire in the same cycles
before and after, test by test (REQ-B-3).


### Area and timing (tool estimates)

Vivado 2025.2, one run each, as in [fmax_study.md](fmax_study.md): out of context (`scripts/vivado_ooc.tcl`, the whole SoC, xc7a100tcsg324-1, 10 ns);
board top (`scripts/vivado_board.tcl` with the bring-up image) and the soak build (`board/soak/vivado_soak.sh`), both at the 50 MHz core clock, the slack being that of `g_mmcm.clk0`.

| Build | LUTs (OOC) | Flip-flops (OOC) | Block RAM / DSP48 | WNS at 10 ns, Fmax (OOC) | Board top: LUTs / FFs | Board top: setup slack at 50 MHz | Soak: setup slack at 50 MHz |
|---|--:|--:|--:|--:|--:|--:|--:|
| Before (`main`, `a169590`; figures of 3 Dec 2026 from [branch_prediction.md](branch_prediction.md)) | 15,124 | 10,885 | 11 / 17 | -6.657 ns, 60.0 MHz | 16,806 / 13,681 | +0.910 ns | +0.695 ns |
| Before, `main` re-run in the same session as the after build | 15,146 | 10,932 | 11 / 17 | -7.324 ns, 57.7 MHz | not re-run | not re-run | not re-run |
| After (B extension) | 15,534 | 10,944 | 11 / 17 | -7.196 ns, 58.2 MHz | 17,269 / 13,681 | +1.540 ns | +0.672 ns |

Reading the table. The out-of-context numbers are single runs, and Vivado's run-to-run spread is about 1.5 MHz (REQ-FPGA-2): the build before this change gave 60.0 MHz in the run documented on 3 Dec 2026 and 57.7 MHz
when `main` was run again in the same session as the build with B (58.2 MHz), so the two tie. The LUT difference is about 400 (388 against the same-session re-run, 410 against the documented figure), which is the new logic:
the shifted adder, two comparators, the leading-zero counter, the population-count tree, the bit-index decoder and the larger result select. The flip-flop figures differ by 12 (59 against the documented run); no register was added, so the difference is
place and route's. The worst path in every build is the one named in [fmax_study.md](fmax_study.md), from the forwarding compare on `rd_addr_mem` through the mispredict decision to the clock enable of a 64-bit event counter, not through the new logic.

The slack of the board builds went up for the board-top build (+0.910 to +1.540 ns) and down by 23 ps for the soak build (+0.695 to +0.672 ns); both keep the +0.5 ns of REQ-FPGA-5. These too are one run each, and the specification records about 0.5 ns of
run-to-run movement, so the increase is not a claim that B helps. What the build can say is where the extension's own paths sit: in the routed checkpoints of both builds, the worst setup slack of any path through the 114 named nets of
`zk_unit` is **+3.142 ns** (board top) and **+3.420 ns** (soak), against a worst path in the whole core clock of +1.540 and +0.672 ns. The count instructions did not need a second cycle or a tree restructure; the plan to move them into a two-cycle path stays unused. (The 114 are the nets
Vivado kept under the unit's name after flattening; a path through logic merged into a neighbour is not in the count.)
Vivado `report_power` (vectorless, at the 100 MHz constraint) gave 240 mW with B and 266 mW for `main` re-run in the same session (285 mW in the run documented before): the estimator's number moves by tens of milliwatts between runs of one design, so no power change is claimed.


## 6. Verification

What was run, with counts (3 Dec 2026; the logs are uploaded by CI):

- **riscv-tests.** `rv32uzba` (3), `rv32uzbb` (18) and `rv32uzbs` (8): 29 of 29 pass and match Spike instruction by instruction (Spike with `--isa=rv32i_zicsr_zifencei_zba` and the like). The suites are in `tests/isa/run_isa.sh`.
  The whole script passes **181 of 181 ISA and directed tests** (151 before this change, 30 new: these 29 and `directed/zb`), three upstream tests not applicable as before.
- **Directed test** `tests/directed/zb.S`, written by `tests/directed/gen_zb.py`: every one of the 29 instructions on corner operands (1,022 compares), the expected values from `refmodels.zb`, a Python model of the specification,
  chains where each result feeds the next instruction from EX, MEM and WB, and a result behind a load and behind a multiply. 6,960 instructions retire in lockstep with Spike.
  `csr_illegal.S` now expects `misa` = `0x40001107`, and matches Spike with B.
- **Random streams.** The generator has a `bitmanip` block (`zb`; `ZB=1 tests/random/run_random.sh`): all 29 instructions appear (between 194 and 879 times in the 80 programs of the plain and AMO variants). Seeds 1 to 40 of
  each of the three B variants (plain, with AMO, with calls) and of the three existing variants, 240 programs in all, match Spike instruction by instruction and pass the pipeline-trace check: **240 of 240**. The 40 existing plain seeds retire in the same
  cycles as before this change. CI runs the B variants on every push and a nightly batch of 100.
- **riscv-formal.** The 29 instructions have specifications in the vendored riscv-formal (`insn_sh1add` and the rest); `tests/formal/insns_b.txt` adds them to the instruction list of the core's `insn` checks. The fast subset of the CI gate, 115 checks (the 70 base and C instructions, the ten A specs, these 29, and `reg`, `pc_fwd`, `pc_bwd`, `causal`, `unique`, `liveness`), runs at depth 12 to 28: **115 of 115 pass** (`tests/formal/logs/riscv_formal_fast_results.txt`, about 84 minutes at three parallel runs).
- **Unit benches.** The `zb` bench (`tests/units/test_zb.py`): 47 of 47 coverage bins, every instruction against the model; the decoder bench routes exactly the B encodings (87 of 87 bins); the CSR bench reads `misa` = `0x40001107`. All eight benches pass (15 tests), 278 bins with the D-cache environment's 56 make 334 of 334.
- **Mutation.** 35 mutants of the B datapath, 9 of the decoder's routing and one of `misa`: 168 of 174 killed over the whole set; the six survivors are equivalent faults, explained in [verification/03-cocotb-pyuvm.md](verification/03-cocotb-pyuvm.md); two of them are in `zb` (`mm_le`, `clz_step16`).
- **Lint.** Verilator `-Wall` is clean with 5.020 (`--unroll-count 1024`, as CI) and with 5.055 (oss-cad-suite).
- **Benchmarks in lockstep.** The B builds of CoreMark (validation), the kernel suite and ML-KEM-512 match Spike (section 5).
- **Not covered:** the board. No B instruction has run on the board: the board images and the soak ROM are built without B, so the board results of the other requirements stand and REQ-B-1 to REQ-B-4 have no board entry. The unit bench's model and the riscv-formal specifications are independent
  of the RTL but not of each other for a misreading of the specification the same way; the Spike comparison is the third reference.

