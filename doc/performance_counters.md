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
to an alias is ignored (a core with user mode would trap).

**What is writable.** The machine-level counters can be written, and a write replaces that cycle's increment.
That is how `tests/directed/csr_counters.S` reaches the carry without running for 4 billion cycles: it writes
`mcycle` to 16 below the wrap and runs 48 `nop`s. Writing the low half while it holds `0xFFFFFFFF` would also
carry into the high half in the same cycle (the increment runs first and only the written half is replaced);
nothing relies on it.

**Not implemented.** `time` (0xC01) and `mcounteren`. With no user mode there is nothing to enable, and the
timer peripheral is memory-mapped.

## How it is verified

- `tests/directed/csr_counters.S` runs on the RTL and on Spike. Spike counts one cycle per instruction, so the
  values differ and the test checks only what is true of both: the carry, the alias and a monotone read.
- `tests/isa/lockstep.py` masks the register write of any `csr` read of a counter (it compares the instruction,
  not the value), so a benchmark that reads `mcycle` can still be compared instruction by instruction.
  Spike is started with `_zicntr` in its ISA string so that it also accepts the user aliases.
- The formal flow (riscv-formal on the RVFI port) is unchanged: the CSR addresses are not in its CSR checks,
  and the counters do not feed any architectural state except through a `csr` read.
