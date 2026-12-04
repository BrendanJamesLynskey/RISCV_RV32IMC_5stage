# Zcb and Zicond

Two small standard extensions that the compiler uses directly, added on top of the B extension ([b_extension.md](b_extension.md)):

- **Zcb**, compressed instructions for byte and halfword accesses and for the common one-operand operations. It is a 16-bit encoding of
  eleven operations the core already performs, so the whole of it is an expansion in the RV32C expander: `c.lbu`, `c.lhu`, `c.lh`,
  `c.sb`, `c.sh`, `c.zext.b`, `c.sext.b`, `c.zext.h`, `c.sext.h`, `c.not` and `c.mul`. `c.zext.w` is RV64 only and is not implemented (its encoding stays reserved).
- **Zicond**, conditional zero: `czero.eqz rd, rs1, rs2` (`rd` = 0 if `rs2` is 0, else `rs1`) and `czero.nez` (`rd` = 0 if `rs2` is not 0, else `rs1`). A
  conditional select without a branch (`czero.eqz` and `czero.nez` ORed give `rs2 ? rs1 : rs3`).

These requirements extend the core specification ([specification.md](specification.md), REQ-ISA-8). The encodings are the standard ones
(Zcb 1.0.0, Zicond 1.0.0); GCC emits them with `-march=..._zcb_zicond`, and Spike implements both, so lockstep needs no model of this project's own.
Zcb needs the C extension (it has it) and, for the extensions it names, Zbb (`c.sext.b`, `c.zext.h`, `c.sext.h`: the core has B) and M (`c.mul`).
`misa` is unchanged (`0x40001107`: Zcb and Zicond have no `misa` bit). The ISA string is
`RV32IMACB_Zicond_Zicsr_Zifencei_Zcb_Zba_Zbb_Zbkb_Zbkc_Zbkx_Zbs_Zknd_Zkne_Zknh_Zkr_Zkt_Xbrvdsp`.

## 1. Requirements

| ID | Requirement | How it is verified | Status |
|---|---|---|---|
| REQ-ZC-1 | Every Zcb instruction expands to the base instruction the specification names: `c.lbu`, `c.lhu`, `c.lh` to `lbu`, `lhu`, `lh` with the zero-extended two-bit offset (`uimm[1:0]` from bits 5 and 6 for bytes, `uimm[1]` from bit 5 for halves), `c.sb` and `c.sh` likewise to `sb` and `sh`, `c.zext.b` to `andi rd, rd, 255`, `c.sext.b` and `c.sext.h` to `sext.b` and `sext.h`, `c.zext.h` to `zext.h`, `c.not` to `xori rd, rd, -1`, `c.mul` to `mul rd, rd, rs2`, all on `x8` to `x15`. | The RV32C unit bench: every one of the 49,152 compressed encodings against a model built from the tables; `tests/directed/zcb.S` (every instruction, every legal offset, bytes with the top bit set and clear, corner operands) in lockstep with Spike | Met |
| REQ-ZC-2 | The encodings Zcb leaves reserved stay reserved: the rest of the space of `funct3` = 100 in quadrant 0, `c.sh` with bit 6 set, the `c.zext.w` encoding and the two others of the one-operand group, and `c.subw` and `c.addw` (RV64) raise illegal instruction. | All 49,152 compressed encodings against the tables (`tests/rvc_reserved/run_rvc_reserved.sh`: 0 differ) and the RV32C bench; mutants that accept a reserved one | Met |
| REQ-ZC-3 | `czero.eqz` and `czero.nez` execute as the specification says for every operand, with `rd`, `rs1` and `rs2` the same register or not and `x0` as the condition. | `riscv-tests` `rv32uzicond` (2 tests), `tests/directed/zicond.S` (corner values, aliasing, chains) in lockstep with Spike, the unit bench `test_zb.py` against a Python model | Met |
| REQ-ZC-4 | The new instructions interact correctly with the pipeline: a Zcb load straight into a use (the load-use stall), forwarding of every result from EX, MEM and WB, a 16-bit instruction next to a 32-bit one so that 32-bit instructions straddle fetch words, a result as a branch operand. | `zcb.S`, `zicond.S` and the random `zcb` block (seeds 1 to 40 each plain, with AMO and with calls) in lockstep with Spike and the pipeline trace check | Met |
| REQ-ZC-5 | Code that uses neither extension is unchanged in result and in cycles. | The ISA and directed tests and the 40 plain random seeds (cycles and retired instructions per test, before and after); CoreMark built without them | Met |
| REQ-ZC-6 | The extensions keep the timing margin of REQ-FPGA-5 on the board builds. The compressed expander is in the fetch path, the part of the core with the least slack for an addition. | Vivado setup slack of the board-top and soak builds at 50 MHz | Met (3 Dec 2026, tool estimate, one run each): with the counters counted one cycle late ([performance_counters.md](performance_counters.md), PR #98) the board-top build has +1.464 ns and the soak build +1.351 ns; without it they had +1.110 ns and +0.263 ns, and the soak build was below the +0.5 ns (the worst path was the existing redirect and counter loop, not the new logic) |

### Why each requirement

- **REQ-ZC-1** (every expansion). A compressed instruction has no result of its own: the expander turns it into the 32-bit word the rest of the core executes, so the only way to be wrong is in the expansion (a swapped offset bit, a wrong `funct3`, an immediate of 255 against 127). The model is built from the specification's tables, not from the RTL, and covers the whole 16-bit space, so there is no encoding it does not see.
- **REQ-ZC-2** (reserved stays reserved). Zcb is carved out of encodings that were reserved, and a decoder that accepts one encoding too many turns a program that should trap (a `c.zext.w` on RV32, a `c.sh` with bit 6 set) into one that runs. The criterion is exhaustive because the reserved space is small enough to check all of it.
- **REQ-ZC-3** (Zicond). Two instructions with one rule each; the corners are `rs2` zero and non-zero, `rs2` = `0x80000000` (a value whose only set bit is the top one, which a sign test would mistake for zero or negative), and the three registers the same.
- **REQ-ZC-4** (pipeline). The expander output is registered into ID, so a compressed instruction is, to everything after it, an ordinary one, and the risk is the interaction with fetch: 16-bit instructions change which 32-bit ones straddle a fetch word. The directed and random tests mix both on purpose.
- **REQ-ZC-5** (no change for code that does not use them). The same argument as REQ-B-3: the cycle count of every existing test is an exact criterion.
- **REQ-ZC-6** (timing). The expander feeds the ID register in the same cycle as the instruction cache's output and the straddle logic; the core's fetch path was the worst before it was split in two stages ([fmax_study.md](fmax_study.md)). A new case in the expander is a risk to that path, not to the execute stage, which is why it has its own requirement.

## 2. How it is built

**Zcb** (`rtl/core/compressed_decoder.v`). Two groups of cases added to the expander, in the encodings that were reserved:

- Quadrant 0, `funct3` = 100 (`ci[12:10]` selects): 000 `c.lbu`, 001 `c.lhu` (`ci[6]` = 0) or `c.lh` (`ci[6]` = 1), 010 `c.sb`, 011 `c.sh` (`ci[6]` = 1 is reserved); the others are reserved. The offset is `{ci[5], ci[6]}` for the byte forms and `{ci[5], 0}` for the halves. The expansion is the base `lbu`, `lhu`, `lh`, `sb`, `sh`.
- Quadrant 1, `funct3` = 100, `ci[11:10]` = 11, `ci[12]` = 1: `ci[6:5]` = 10 is `c.mul` (`mul rd', rd', rs2'`), `ci[6:5]` = 11 selects by `ci[4:2]`: 000 `c.zext.b` (`andi 255`), 001 `c.sext.b`, 010 `c.zext.h`, 011 `c.sext.h`, 101 `c.not` (`xori -1`); 100 (`c.zext.w`), 110 and 111 are reserved, as are `ci[6:5]` = 00 and 01 with `ci[12]` = 1 (`c.subw`, `c.addw`).

The expansions of `c.sext.b`, `c.sext.h` and `c.zext.h` are Zbb instructions, which run in `zk_unit`. That unit read the original encoding (`raw_ex`: 16 bits for a compressed instruction, kept for the retire trace), which was
right while no compressed instruction went there. It now reads `insn_ex`, a new register that carries the expanded word from ID to EX (32 flip-flops; for a 32-bit instruction it equals `raw_ex`). The loads and stores, `c.zext.b`, `c.not` and `c.mul` run on the ALU, the load/store path and
the multiplier from the decoded control and immediate as any expanded instruction does.

**Zicond** (`rtl/core/decoder.v`, `rtl/core/zk_unit.v`). `is_zicond` marks the OP encodings with `funct7` = 0000111 and `funct3` = 101 or 111, and the same write-back select as the B and crypto instructions (`WB_DSP`) takes them to `zk_unit`, where the result is `rs1` masked to zero when `(rs2 == 0) XOR funct3[1]`: a 32-input zero detect and an AND. One cycle, no state, no hazard-unit change.

## 3. Choices and what is not implemented

- **Zcb without `c.zext.w`.** It is RV64 only. Its encoding (`ci[4:2]` = 100) stays an illegal instruction on RV32, as the specification says.
- **Zcmp, Zcmt and Zcmop** (push and pop, table jumps) are separate extensions and are not implemented.
- **No `misa` bit and no new CSR.** Software that wants to know checks the ISA string or tries the instruction.
- **The expanded instruction is carried in a register for `zk_unit`, rather than rebuilt in EX.** Rebuilding it from the 16 bits in EX needs selects in front of a unit that the forwarding network feeds; the register costs 32 flip-flops and no logic in EX.

## 4. Cost and measurements

Every figure below is labelled: **simulation** (Verilator, cycle-exact for the RTL, GCC 13.2.0, the method of [industry_benchmarks.md](industry_benchmarks.md)) or **tool estimate** (Vivado 2025.2). Nothing here was measured on the board.
"Before" is the B build of [b_extension.md](b_extension.md) (`-march=rv32imac_zicsr_zba_zbb_zbs`, on the RTL before this change); "after" is this change with the same sources built with `_zcb_zicond` added.
The B-only build gives the same cycles on the new RTL as on the old (CoreMark 365,268 and 319,265 cycles per iteration), so the comparison is the program, not the RTL: code that uses neither extension is unchanged (REQ-ZC-5).

### Performance (simulation)

| Workload | Before (B build) | With Zcb and Zicond | Change |
|---|--:|--:|--:|
| CoreMark/MHz, `-O2`, performance run, 100 iterations | 2.738 (365,268 cycles per iteration) | **2.764** (361,765) | +1.0% |
| CoreMark/MHz, `-O3 -funroll-loops` | 3.132 (319,265) | **3.090** (323,653) | -1.4% |
| CoreMark validation runs (CRCs checked), `-O2`, `-O3 -funroll-loops` | 2.724, 3.126 | 2.751, 3.083 | +1.0%, -1.4% |
| Instructions in CoreMark's timed region, `-O2`, `-O3 -funroll-loops` | 30,375,311; 27,059,808 | 30,375,311; 27,059,808 | 0 |
| CPI of the timed region, `-O2`, `-O3 -funroll-loops` | 1.203; 1.180 | 1.191; 1.196 | -1.0%; +1.4% |
| CoreMark `.text`, `-O2`, `-O3 -funroll-loops` | 8,582; 22,778 bytes | 8,298; 22,510 | -3.3%; -1.2% |
| Embench IoT 1.0 speed per MHz, `-O2`, 19 of 19 benchmarks | 0.809 (geometric SD 1.526) | **0.814** (1.528) | +0.6% |
| Embench, the 19 timed calls together (cycles) | 101,051,840 | 100,492,439 | -0.6% |
| Kernel suite (70 timed lines, one ELF), cycles; instructions | 2,469,851; 2,003,781 | 2,466,725; 2,004,695 | -0.1%; +0.05% |
| ML-KEM-512 Decaps, reference arithmetic; Xbrvdsp kernels (64-bit Keccak) | 1,428,290; 1,139,644 cycles | 1,427,724; 1,138,177 | -0.04%; -0.1% |
| ML-KEM-512 Decaps, the fastest build (Xbrvdsp kernels, bit-interleaved Keccak with Zbkb) | 758,377 | 756,175 | -0.3% |

The CoreMark validation builds match Spike instruction by instruction with Zcb and Zicond enabled on both sides (30,509,589 instructions at `-O2`, 27,111,974 at `-O3 -funroll-loops`); the kernel suite and the three ML-KEM builds match Spike (3,941,522, 3,215,503 and 2,097,564 instructions, whole programs)
and give the model's bytes; all 19 Embench benchmarks pass their own checks.

What the numbers say. The compiler emits 140 Zcb instructions in CoreMark's `-O2` code (static: 34 `c.lbu`, 28 `c.lh`, 25 `c.zext.b`, 23 `c.zext.h`, 9 `c.sext.h`, 8 `c.mul`, 7 `c.sh`, 3 `c.lhu`, 2 `c.sb`, 1 `c.not`), 134 at `-O3 -funroll-loops`, and no `czero`: GCC 13.2 does not
generate Zicond instructions, so Zicond has no benchmark effect with this compiler. Zcb changes no instruction count, only the size of 140 of them (from 4 bytes to 2): the 16-bit instructions in the code rise from 1,695 to 1,837 of 3,019, and code shrinks 3.3% (`-O2`) and 1.2% (`-O3`).
What it does to speed is a change of code layout, and it goes both ways: at `-O2` CoreMark gains 1.0% (the CPI falls from 1.203 to 1.191), at `-O3 -funroll-loops` it loses 1.4% with the same instruction count: the conditional branches mispredicted rise from 386,453 to 520,644 per 100 iterations (8.0% to 10.8%) and the CPI rises from 1.180 to 1.196. The predictor is the same RTL and the conditional branches are the same 4,843,127; the BTB is indexed by address, so moving branches changes which of them share an entry, an explanation that fits the numbers but was not measured separately. Embench's geometric mean gains 0.6%, with `edn` 6.8% faster and `crc32` 4.8% slower at unchanged instruction counts, again layout. Zcb is a size feature (and a small speed one on average);
it is not a speed-up the way B is, and this section does not present it as one.

### Area and timing (tool estimates)

Vivado 2025.2, one run each, on the build with B (before) and with Zcb and Zicond (after), as in [b_extension.md](b_extension.md#5-cost-and-measurements): out of context (10 ns), the board top and the soak build at the 50 MHz core clock, the slack being that of `g_mmcm.clk0`.

| Build | LUTs (OOC) | Flip-flops (OOC) | WNS at 10 ns, Fmax (OOC) | Board top: LUTs / FFs | Board top: setup slack at 50 MHz | Soak: setup slack at 50 MHz |
|---|--:|--:|--:|--:|--:|--:|
| `main` re-run, no B (same session as the B build) | 15,146 | 10,932 | -7.324 ns, 57.7 MHz | not re-run | not re-run | not re-run |
| B extension (before this change) | 15,534 | 10,944 | -7.196 ns, 58.2 MHz | 17,269 / 13,681 | +1.540 ns | +0.672 ns |
| After (Zcb and Zicond) | 15,844 | 10,878 | -7.022 ns, 58.7 MHz | 17,515 / 13,691 | +1.110 ns | +0.263 ns |
| `main` with the counters counted one cycle late, no Zcb or Zicond (PR #98) | 15,753 | 10,989 | -5.163 ns, 66.0 MHz | not re-run | +1.960 ns | +1.079 ns |
| After, with the counters counted one cycle late (Zcb, Zicond and PR #98) | 15,684 | 10,954 | -5.134 ns, 66.1 MHz | 17,630 / 13,742 | **+1.464 ns** | **+1.351 ns** |

**On its own the soak build did not keep the +0.5 ns of REQ-FPGA-5: +0.263 ns, one run; with the counters counted one cycle late (PR #98: the counters' pending event and carry are registered, so the event logic no longer ends at a 64-bit clock enable) it has +1.351 ns and the board top +1.464 ns, and REQ-ZC-6 is met.** The first measurement's worst path is the one that has been the worst in every build since the counters were added: from the forwarding compare on `rd_addr_mem` through the mispredict decision to the clock enable of a 64-bit event
counter (21 logic levels), not through the expander or the extension unit. The worst setup slack of any path through the 114 named nets of `zk_unit` is +3.951 ns (board top) and +3.120 ns (soak); the nets of the expander (`u_cdec`) did not survive flattening under their names, so the slack through it is not reported separately.
The out-of-context Fmax (58.7 MHz) is the same as the build before inside the noise, and the board-top build keeps its margin (+1.110 ns), so the shortfall is placement: the soak build with the dashboard has been at +0.220 ns before (`doc/fmax_study.md`), and the specification records about 0.5 ns of run-to-run movement.
It was not re-run with other placement directives, because that would hide the result rather than cure it. The LUT cost is 310 against the B build (the expander cases and Zicond's mask, plus 32 flip-flops' worth of `insn_ex` that place and route partly absorbed:
the flip-flop total is 66 lower in this run); the shortfall was closed by the counter part of `doc/fmax_study.md`, step 1a (the redirect and counter path), which is the path that limited it: the same two board builds, re-run with it, are the last row above, and the out-of-context build re-run on the combined tree (4 Dec 2026, one run, tool estimate) reaches 66.1 MHz (WNS -5.134 ns, 15,684 LUTs, 10,954 flip-flops, 11 RAMB tiles, 17 DSP), a tie with `main` at 66.0 MHz inside the run-to-run noise. Its worst path (18 logic levels, 14.9 ns, 74% routing) is the forwarding compare on `rd_addr_mem` through branch resolve, the BTB target and the loop unit's redirect compare into the clock enable of `raw_ex`, the register of the instruction word, not through the expander or `zk_unit`. Slack moves by about 0.5 ns from run to run, so the margin is the evidence, not the exact figures.


## 5. Verification

What was run, with counts (3 Dec 2026; the logs are uploaded by CI):

- **riscv-tests and directed tests.** `rv32uzicond` (`czero.eqz`, `czero.nez`): 2 of 2 pass and match Spike. `tests/directed/zcb.S` (written by `tests/directed/gen_zcb.py`): every Zcb instruction, every legal offset (bytes 0 to 3, halves 0 and 2) of words whose bytes have the top bit set and clear,
  stores read back whole, the one-operand forms and `c.mul` on 14 corner values (and `c.mul` on seven multipliers), chains and a load straight into a use; 1,446 instructions retire in lockstep with Spike. `tests/directed/zicond.S`: both instructions on corner values with `rs2` zero and non-zero, aliasing and chains behind a load;
  1,269 instructions in lockstep. The expected values come from a Python model of the specifications. The whole of `tests/isa/run_isa.sh` passes **186 of 186 ISA and directed tests** (182 on `main` with the counters counted one cycle late, 4 new; 4 Dec 2026 on the merged tree, Spike with the Xbrvdsp library for the seven DSP, GF and mod-q tests), three upstream tests not applicable as before.
- **All compressed encodings.** `tests/rvc_reserved/run_rvc_reserved.sh` checks the expander's `illegal_c` for all 49,152 encodings of the 16-bit space against the RV32C tables with Zcb: 19,329 are illegal, **0 differ from the tables**. The RV32C bench expands the same 49,152 encodings against the model (39 coverage bins: the 26 of RV32C and the 11 of Zcb, and two flags).
- **Random streams.** The generator has a `zcb` block (`zc`; `ZB=1 ZC=1 tests/random/run_random.sh`): all 13 new instructions appear (240 to 2,037 times each in the 80 programs of the plain and AMO variants), with 16-bit and 32-bit instructions mixed so that 32-bit ones straddle fetch words.
  Seeds 1 to 40 of each of the three Zcb variants (plain, with AMO, with calls) and of the six existing variants, 360 programs, match Spike instruction by instruction and pass the pipeline-trace check: **360 of 360**. CI runs the Zcb variants on every push and a nightly batch of 100.
- **riscv-formal.** The fast subset of the CI gate, 115 checks (the same list as for the B extension: riscv-formal has no specification for Zcb or Zicond), runs at depth 12 to 28 on the core with the changed expander, `insn_ex` and `zk_unit`: **115 of 115 pass** (`tests/formal/logs/riscv_formal_fast_results.txt`). The retire stream of the 16-bit forms is the expanded base instruction's, which riscv-formal sees as the instruction it is.
- **Unit benches.** The `zb` bench (Zicond joined it: 51 of 51 bins), the RV32C bench (39 of 39), the decoder bench (87 of 87, with Zicond's `funct7` against every `funct3`); all eight benches pass (15 tests), 307 bins (with the counters' CSR bench at 51) with the D-cache environment's 56 make **363 of 363**.
- **Mutation.** 20 new mutants (12 in the expander, 5 in `zk_unit`, 3 in the decoder), all killed: **206 of 212 killed** over the whole set, measured on the tree merged with the counters counted one cycle late (18 more CSR mutants, 4 Dec 2026); the six survivors are the equivalent ones of the B extension, the divider and the D-cache, explained in [verification/03-cocotb-pyuvm.md](verification/03-cocotb-pyuvm.md).
- **Lint.** Verilator `-Wall` is clean with 5.020 (`--unroll-count 1024`, as CI) and with 5.055 (oss-cad-suite).
- **Benchmarks in lockstep.** The CoreMark validation builds with Zcb and Zicond match Spike (30,509,589 instructions at `-O2`, 27,111,974 at `-O3 -funroll-loops`); the kernel suite and ML-KEM-512 builds match Spike and give the model's bytes (section 4).
- **Not covered:** the board. No Zcb or Zicond instruction has run on the board: the board images and the soak ROM are built without them. riscv-formal has no specification for either extension, so the formal proof covers the retire stream of the rest of the core with the changed expander and `insn_ex`, not these instructions;
  the Spike comparison and the exhaustive expander check are their references. GCC 13.2 does not generate `czero.eqz` or `czero.nez` on its own (CoreMark and Embench contain none), so Zicond has no benchmark effect with this compiler: it is checked by the directed, random and unit tests only.

