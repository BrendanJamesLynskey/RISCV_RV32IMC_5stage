# Performance counters: Zicntr and Zihpm

The core counts its own time. A program reads the counters with an ordinary `csrr`, so a benchmark can
time itself, a dashboard can show them, and a test can check that two builds cost the same cycles.

## Step 1: the 64-bit cycle and instruction counters (Zicntr)

| CSR | Address | What it reads |
|---|---|---|
| `mcycle`, `mcycleh` | 0xB00, 0xB80 | clock cycles since reset, low and high half of a 64-bit counter |
| `minstret`, `minstreth` | 0xB02, 0xB82 | instructions retired since reset, low and high half |
| `cycle`, `cycleh` | 0xC00, 0xC80 | read-only aliases of `mcycle`, `mcycleh` |
| `instret`, `instreth` | 0xC02, 0xC82 | read-only aliases of `minstret`, `minstreth` |

**Why two halves.** A register is 32 bits wide, so a 64-bit count is read in two reads. At 100 MHz the low half
wraps every 43 seconds, so the high half matters for anything that runs longer than that. The usual way to read
it without a torn value is: read the high half, read the low half, read the high half again, and retry if the
two high reads differ. On this core the low half carries into the high half in the same cycle, so the retry
fires only when a read lands exactly on a carry.

**Why aliases.** The privileged architecture has the machine-level counters (`mcycle`) and read-only user-level
ones (`cycle`). User code, such as a C library's `clock()` or a benchmark compiled for user mode, reads the
aliases. This core has machine mode only, so the aliases are the same registers under a second address. A write
to an alias is an illegal-instruction trap (mcause 2), as for any read-only CSR; a read, or a CSRRS/CSRRC with rs1 = x0, does not trap.

**What is writable.** The machine-level counters can be written, and a write replaces that cycle's increment.
That is how `tests/directed/csr_counters.S` reaches the carry without running for 4 billion cycles: it writes
`mcycle` to 16 below the wrap and runs 48 `nop`s. Writing the low half while it holds `0xFFFFFFFF` would also
carry into the high half in the same cycle (the increment runs first and only the written half is replaced);
nothing relies on it.

**Not implemented.** `time` (0xC01) and `mcounteren`. With no user mode there is nothing to enable, and the
timer peripheral is memory-mapped. An access to either, or to `mhpmcounter17` and up, raises illegal instruction.

## Step 3: counted one cycle late, read exactly (timing)

On the FPGA the worst setup path was the redirect and counter loop (`doc/fmax_study.md`, step 1a): the forwarding
compare, the mispredict, the performance events, and the clock enable of a 64-bit counter. The counters are therefore
built so that an event reaches two flip-flops and nothing wider.

| Part | Before | Now |
|---|---|---|
| Counter | one 64-bit register, a 64-bit increment, enabled by the event (and by `mcountinhibit`) | two 32-bit halves, `cnt_lo` and `cnt_hi`, in `rtl/core/csr.v` |
| Event | the enable of the 64-bit register in the same cycle | registered as `cnt_pend` (one bit per counter) and added to the low half in the next cycle |
| Carry | out of the 64-bit increment, same cycle | registered as two bits, the event (`cy_ev`) and "the low half, with any pending event added, was all ones and the high half was not written" (`cy_ok`), and their AND (`cnt_cy`) added to the high half in the next cycle; the AND sits after the flip-flops so that the late event reaches a flip-flop through no carry logic |
| Read | the register | the value the next cycle stores: the low half plus `cnt_pend`, the high half plus `cnt_cy` |

The counter is late by one cycle in the flip-flops and **not** late to software: every read, the dashboard's
`perf_cnt` and the testbenches' hierarchical references (`u_csr.mcycle`, `u_csr.minstret`, `u_csr.hpmc[n]`) see the
value a counter that counted at once would hold. The cost is a one-bit incrementer in front of the read multiplexer
instead of behind the event, not a cycle of latency. The registered event takes `mcountinhibit` as it was in the cycle
of the event, and a write to the low half stops the event being registered, so a write still replaces that
cycle's increment. The carry follows the same rules as before: a write to the low half in the cycle it wraps still carries
into the high half (the increment ran first, only the written half is replaced), and a write to the high half in that
cycle replaces the carry. Nothing about the counters' values changes; the timing of the pipeline does not change at all.

## Step 4: a read does not write the counter back (a bug fix)

**The bug.** Every CSR instruction wrote its result back to the CSR, including a plain `csrr` (which is CSRRS with
rs1 = x0), CSRRC with rs1 = x0, and CSRRSI or CSRRCI with a zero immediate: `csr_en` in `brv32p_core.v` did not tell
a read from a write. The privileged specification says these forms must not write the CSR and must not cause any
write side effect. For a counter the write replaced the increment of the cycle it happened in, so:

- a read of `mcycle` lost one cycle (two back-to-back reads of `mcycle` differed by 0, not 1, when nothing else
  moved it);
- a read of `minstret` lost the instruction retiring in that cycle (back-to-back reads gave the same value);
- a `csrr` of a low half in the cycle it wraps carried into the high half without wrapping the low half, so the high
  half read one too high afterwards.

Every counter was therefore short by about one count per CSR read. Spike lockstep masks counter reads (`lockstep.py`),
so no comparison could see it. It was found during the Fmax counter rework (step 3), while checking that reads were
exact, and was left in place then so that step 3 changed no figure; it is fixed here.

**The fix.** The decoder (`rtl/core/decoder.v`) gives the read-only forms `CTRL_CSR_OP[1:0] = 2'b00` (it already
worked out which forms write, for the illegal-instruction rule below). `csr.v` writes only when `csr_en` and
`csr_op[1:0] != 0` (`csr_wr`): no register write, no counter write, no replacement of the cycle's increment, no
`mepc` forwarding to an `mret`, and no `mstatus` forwarding. Two rules are unchanged and still checked: a write to a
read-only or unimplemented CSR is illegal-instruction (PR #89), so the read-only form of a read-only CSR (`csrr
mhartid`, `csrr cycle`) does not trap; and Zkr's `seed` still traps on a read without a write. The result still goes
to the destination register: only the write-back to the CSR is gone. The pipeline's timing does not change.

**What a counter read means.** A read is taken in MEM and sees every instruction that retired before the previous
cycle, plus the pending event (step 3). The instruction in WB in the same cycle retires in that cycle and is not
yet in the value, so a read of `minstret` is 0 or 1 behind a count of instructions before it (1 when WB holds a
valid instruction, 0 behind a bubble). Back-to-back reads therefore differ by exactly 1 per instruction in a
steady stream, which is what `csr_counters_exact.S` checks, but the absolute value is not Spike's and a read after a
bubble can be one higher than the same read in a steady stream. Spike lockstep therefore still masks counter reads:
`minstret` could be compared as a difference from the first read, but the 0-or-1 offset makes that comparison fail
on a pipeline that is correct. Adding the instruction in WB to the read would remove the offset at the price of a
second incrementer in front of the read multiplexer; that is a separate decision.

**Figures that moved.** Only values read from a counter: CoreMark's tick count and Embench's `mcycle` difference
each gain 1 (the start read no longer takes a cycle away). Cycle counts taken from the testbench's markers, and every
figure derived from the pipeline trace, do not change, because the pipeline did not change.

## How it is verified

- `tests/directed/csr_counters_exact.S` (core only, not in lockstep) pins what a read returns around events, writes,
  the 32-bit boundary and `mcountinhibit`: back-to-back reads of `minstret`, `cycle` and `mcycle`, a write and a read
  straight behind it, the low half just below the wrap read in turn with the high half, `mcycle` across the boundary,
  an `mhpmcounter` counting retired branches read straight behind them and across the boundary, and `mcountinhibit`
  set and cleared next to events. The values are those of a read that writes nothing back (step 4): back-to-back reads
  of `minstret` differ by 1, 2, 8 where they used to differ by 0, 0, 5. Cases 12 to 16 are new: back-to-back reads of
  `mcycle`, `instret`, `minstret` and an hpm counter; a read of the low half in the cycle it wraps; `csrrs` and
  `csrrc` with x0 and `csrrsi` and `csrrci` with 0 on `mscratch`, `mstatus`, `mie`, `mepc`, `mcountinhibit` and
  `mhpmevent4` (value unchanged, nothing else moves); `csrr` of `mhartid`, `misa`, `cycle` and `cycleh` (no trap); and
  `mcountinhibit` read in its three read-only forms while `minstret` is stopped.
- The CSR unit bench (`tests/units/test_csr.py`) drives the read-only forms (op 0 and 4) at every address and at the
  32-bit boundary against its cycle-accurate model, with 13 new bins; five new mutants (a read-only form that
  writes the register file, writes a counter, or forwards to `mepc_out` or `mret`; the decoder keeping the op of a
  read-only form) are killed except one equivalent one (a read of `mstatus` beside an `mret` takes the same MPIE bit
  as the stored one).
- `tests/directed/csr_counters.S` runs on the RTL and on Spike. Spike counts one cycle per instruction, so the
  values differ and the test checks only what is true of both: the carry, the alias and a monotone read.
- `tests/isa/lockstep.py` masks the register write of any `csr` read of a counter (it compares the instruction,
  not the value), so a benchmark that reads `mcycle` can still be compared instruction by instruction.
  Spike is started with `_zicntr` in its ISA string so that it also accepts the user aliases.
- The formal flow (riscv-formal on the RVFI port) is unchanged: the CSR addresses are not in its CSR checks,
  and the counters do not feed any architectural state except through a `csr` read.

## Step 2: the event counters (Zihpm) and where the cycles go

`mhpmcounter3` to `mhpmcounter16` (0xB03 to 0xB10, high halves 0xB83 to 0xB90, user aliases 0xC03.. and
0xC83..) count events chosen by `mhpmevent3` to `mhpmevent16` (0x323 to 0x330); `mcountinhibit` (0x320) stops
any counter (bit 0 cycles, bit 2 instructions, bit N counter N). After reset counter N counts event N-2, so a
program can read them with no set-up.

| Event | Counts | Event | Counts |
|---|---|---|---|
| 1 | load-use bubbles | 8 | D-cache miss cycles |
| 2 | mul-use bubbles (a multiply, mod-q or `acc.rd*` result not yet ready) | 9 | straddle cycles |
| 3 | csr-use bubbles | 10 | other (pipeline fill) |
| 4 | multiply/divide busy | 11 | retired conditional branches |
| 5 | mispredict flush cycles | 12 | mispredicted branches |
| 6 | trap, MRET, FENCE.I cycles | 13 | I-cache stalls begun |
| 7 | I-cache miss cycles | 14 | D-cache stalls begun |
| | | 15 | mispredicted jumps (JAL/JALR redirects; part of 12) |
| | | 16 | returns predicted from the return-address stack, and right |

Events 15 and 16 have no counter by default: select them with `mhpmevent` (any value from 1 to 16 is
accepted). They measure the jump prediction of [branch_prediction.md](branch_prediction.md#jumps-calls-and-returns),
and `tests/directed/ras_events.S` checks their exact counts on four patterns.

Events 1 to 10 are the causes of `doc/cpi_breakdown.md`. They are not independent signals: every cycle in which
no instruction retires is charged to exactly one of them, so together with `minstret` they add up to `mcycle`
exactly. `rtl/core/perf_events.v` is a hardware copy of `tests/bench/cpi_breakdown.py`'s tag pipeline: each stage
carries the reason it holds a bubble, and a bubble reaching write-back is charged to that reason.

**Verified.** `tests/bench/hpm_check.py` replays a run's pipeline trace through the script and requires the core's
own counters to match at every marker: `mcycle`, `minstret` and the ten cause counters, cycle for cycle. It
passes on the CPI micro-test (38 snapshots) and on `tests/bench/hpm_mix.S` (a program that meets divides, mul-use,
load-use, csr-use, mispredicts, D- and I-cache misses, straddles, FENCE.I and ECALL/MRET: 9 snapshots; at the
end, 15,391 cycles, 4,086 instructions, of which 1,584 cycles waiting on the divider, 7,849 on the D-cache, 624
on load-use). Those end-of-program figures are from an earlier version of the program; on 2 Dec 2026 the whole run is 24,101 instructions in 66,759 cycles before call and return prediction and 51,762 after it (Icarus), and the counters match the trace at every marker in both (0 differences). One cycle is outside the trace (the hardware counts the first clock after reset; the testbench's
first line is half a cycle later), and the checker requires exactly that constant offset at every marker.
`tests/directed/hpm.S` tests the registers themselves.

**Spike and formal.** Spike reads event registers as 0 and counts differently, so `lockstep.py` masks the register
write of a counter CSR read (0xB00.. 0xB1F, 0xB80.., 0xC00.., 0xC80.., 0x320..0x33F). The counters feed nothing
architectural except a CSR read, so riscv-formal's checks (which do not model the counters) see only a read of an
unconstrained value; `perf_events.v` is in the formal file list.
