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
M, A and C. The ISA string is `RV32IMACB_Zicsr_Zifencei_Zba_Zbb_Zbkb_Zbkc_Zbkx_Zbs_Zknd_Zkne_Zknh_Zkr_Zkt_Xbrvdsp`
(single-letter extensions in the canonical order I, M, A, C, B; the multi-letter ones in the alphabetical order the
specification asks for).

**Zbkb overlap.** Seven of the Zbb instructions were already in the core as part of Zbkb, the cryptography subset of
bit manipulation (`andn`, `orn`, `xnor`, `rol`, `ror`, `rori`, `rev8`), and so is `zext.h` (as `pack` with `x0`).
They keep their one implementation; the 21 instructions of B that were not there (3 Zba, 10 Zbb, 8 Zbs, counting
`zext.h` as present) are new.

## 2. Requirements

| ID | Requirement | How it is verified | Status |
|---|---|---|---|
| REQ-B-1 | Every Zba, Zbb and Zbs instruction executes as the bit-manipulation specification says, for every operand: shift amounts use the low five bits of `rs2`; `clz` and `ctz` of zero are 32; `min` and `max` compare signed, `minu` and `maxu` unsigned; `sext.b` and `sext.h` replicate the top bit of the byte or half; `orc.b` turns every non-zero byte into `0xFF`. | `riscv-tests` `rv32uzba`, `rv32uzbb` and `rv32uzbs` (29 tests), `tests/directed/zb.S` (every instruction on corner operands against a Python model of the specification), the unit bench `tests/units/test_zb.py`, all in lockstep with Spike where a core is involved | Met |
| REQ-B-2 | The B instructions interact correctly with the pipeline: forwarding from EX, MEM and WB into either operand, a result used as a branch operand or a load address in the next instruction, an instruction straight behind a load (the load-use stall) or a multiply or divide, and back to back. | `zb.S` (chains and behind a load and a multiply), the random `bitmanip` block (seeds 1 to 40 each plain, with AMO and with calls), all in lockstep with Spike and the pipeline trace check | Met |
| REQ-B-3 | The B extension does not change the result or the cycle count of code that does not use it. | The ISA and directed tests and the 40 plain random seeds (cycles and retired instructions per test, before and after); the benchmark and ML-KEM runs built without B | Met |
| REQ-B-4 | `misa` reports B: bit 1 set, value `0x40001107`. | The CSR unit bench against its model, `tests/directed/csr_illegal.S` in lockstep (Spike with `b` reads the same value), a mutant that clears the bit | Met |
| REQ-B-5 | The B extension keeps the timing margin of REQ-FPGA-5 on the board builds. | Vivado setup slack of the board-top and soak builds at 50 MHz | @@B5STATUS@@ |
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
instruction its `funct3` names); that is stated in [verification/01-formal.md](verification/01-formal.md).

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
- **Not implemented:** the 64-bit forms (no RV64), Zbc (carry-less multiply: Zbkc's `clmul` and `clmulh` are there, `clmulr` is
  not, so Zbc is not claimed), Zbkb's `pack`, `packh`, `zip`, `unzip`, `brev8` (present, being Zbkb), Zcb and Zicond (planned
  next, REQ-ISA-8).

## 5. Cost and measurements

@@MEASUREMENTS@@

## 6. Verification

@@VERIFICATION@@
