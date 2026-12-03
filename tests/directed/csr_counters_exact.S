/*
 * csr_counters_exact.S — what a read of a counter returns, cycle by cycle, around events, writes, the 32-bit
 * boundary and mcountinhibit. The counters count one cycle late in hardware (registered events, 32 + 32 bits with
 * a pending carry, rtl/core/csr.v; doc/performance_counters.md) and a read adds the pending event, so none of this
 * may differ from a counter that counts at once. Each result below is a difference of two reads, or a value read
 * back from a counter just written, so it does not depend on what ran before; the expected values are the ones
 * the counters gave before the late count was built, the exceptions being the two cases written out in
 * doc/performance_counters.md (a read or a write of one half in the cycle the low half wraps).
 *
 * Core only (no lockstep): Spike counts one cycle per instruction, and its event registers are not these.
 * A CSR read of a counter writes the counter back (the read-modify-write of every CSR instruction), which takes
 * that cycle's event away: this is why the value read behind a read is not always one more (case 2).
 */

#include "riscv_test.h"
#include "test_macros.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  .option push
  .option norvc                   # keep each sequence's timing as written

  .macro OUT r
  sw      \r, 0(s0)
  addi    s0, s0, 4
  .endm

  # Each pass runs the whole sequence; the second one, with the instruction cache and the branch predictor warm,
  # is the one checked (the first only fills the cache and trains the predictor)
  li      s11, 2
10:
  la      s0, out
  # --- case 2: back-to-back reads of minstret, and spaced by five nops
  li      TESTNUM, 2
  csrr    a0, minstret
  csrr    a1, minstret
  csrr    a2, minstret
  nop
  nop
  nop
  nop
  nop
  csrr    a3, minstret
  sub     a1, a1, a0
  sub     a2, a2, a0
  sub     a3, a3, a0
  OUT     a1                        # first read to second
  OUT     a2                        # first read to third
  OUT     a3                        # first read to the one after five nops
  # --- case 3: cycle and its user alias, back to back, and mcycle with the same spacing
  li      TESTNUM, 3
  csrr    a0, mcycle
  csrr    a1, cycle
  csrr    a2, mcycle
  csrr    a3, instret
  csrr    a4, minstret
  sub     a1, a1, a0
  sub     a2, a2, a0
  sub     a4, a4, a3
  sltiu   a1, a1, 16                # cycle counts as mcycle does: a few cycles apart, whatever the cache did
  sltiu   a2, a2, 32
  OUT     a1
  OUT     a2
  OUT     a4                        # instret and minstret read in turn: the same counter
  # --- case 4: a write, then reads straight behind it
  li      TESTNUM, 4
  li      t0, 1000
  csrw    minstret, t0
  csrr    a0, minstret
  csrr    a1, minstret
  OUT     a0
  OUT     a1
  li      t0, 5000
  csrw    mcycle, t0
  csrr    a0, mcycle
  csrr    a1, mcycle
  csrr    a2, cycle
  sub     a1, a1, a0
  sub     a2, a2, a0
  li      t0, 5000
  sub     a0, a0, t0
  sltiu   a0, a0, 32                # read a few cycles after the write, not before
  sltiu   a1, a1, 16
  sltiu   a2, a2, 32
  OUT     a0
  OUT     a1
  OUT     a2
  # --- case 5: minstret across the 32-bit boundary, read straight on (low half, high half, low half ...)
  li      TESTNUM, 5
  csrw    minstreth, zero
  li      t0, -3
  csrw    minstret, t0
  csrr    s1, minstret
  csrr    s2, minstreth
  csrr    s3, minstret
  csrr    s4, minstreth
  csrr    s5, minstret
  csrr    s6, minstreth
  csrr    s7, minstret
  csrr    s8, minstreth
  csrr    s9, minstret
  csrr    s10, minstreth
  OUT     s1
  OUT     s2
  OUT     s3
  OUT     s4
  OUT     s5
  OUT     s6
  OUT     s7
  OUT     s8
  OUT     s9
  OUT     s10
  # --- case 6: mcycle across the boundary, the high half set first (the carry must reach it, once)
  li      TESTNUM, 6
  li      t0, 5
  csrw    mcycleh, t0
  li      t0, -20
  csrw    mcycle, t0
  .rept 12
  nop
  .endr
  csrr    a0, mcycleh               # 20 cycles after the write: not yet wrapped
  csrr    a1, mcycle
  .rept 16
  nop
  .endr
  csrr    a2, mcycleh               # wrapped
  csrr    a3, mcycle
  csrr    a4, mcycleh
  sub     a1, a1, a0
  OUT     a0
  OUT     a2
  OUT     a4
  sltiu   a3, a3, 64                # the low half restarted from zero
  OUT     a3
  # --- case 7: hpm counter 4 counts event 11 (retired conditional branches): the loop's three, read at once
  li      TESTNUM, 7
  li      t0, 11
  csrw    0x324, t0
  csrw    0xB04, zero
  csrw    0xB84, zero
  li      t0, 3
1: addi    t0, t0, -1
  bnez    t0, 1b
  csrr    t1, 0xB04
  csrr    t2, 0xB04
  nop
  csrr    t3, 0xC04                 # the user alias
  OUT     t1
  OUT     t2
  OUT     t3
  # --- case 8: an hpm counter across the boundary, four events carrying the low half over
  li      TESTNUM, 8
  csrw    0xB04, zero
  li      t0, 7
  csrw    0xB84, t0
  li      t0, -2
  csrw    0xB04, t0
  li      t0, 4
2: addi    t0, t0, -1
  bnez    t0, 2b
  nop
  nop
  csrr    a0, 0xB84
  csrr    a1, 0xB04
  csrr    a2, 0xB84
  OUT     a0
  OUT     a1
  OUT     a2
  # --- case 9: mcountinhibit: bit 4 stops counter 4 straight away and lets it count again straight away
  li      TESTNUM, 9
  csrw    0xB04, zero
  csrw    0xB84, zero
  li      t0, 2
3: addi    t0, t0, -1
  bnez    t0, 3b                    # two branches
  li      t1, 0x10
  csrw    0x320, t1                 # inhibit: the loop's last branch is the cycle before, and has counted
  li      t0, 5
4: addi    t0, t0, -1
  bnez    t0, 4b                    # five branches that must not count
  csrr    a0, 0xB04
  csrw    0x320, zero               # counting again
  li      t0, 3
5: addi    t0, t0, -1
  bnez    t0, 5b                    # three that must
  csrr    a1, 0xB04
  csrr    a2, 0xB04
  OUT     a0
  OUT     a1
  OUT     a2
  # --- case 10: minstret inhibited (bit 2): reads straight behind the write, then released
  li      TESTNUM, 10
  li      t0, 4
  csrw    0x320, t0
  csrr    a0, minstret
  nop
  nop
  csrr    a1, minstret
  csrw    0x320, zero
  csrr    a2, minstret
  csrr    a3, minstret
  sub     a1, a1, a0
  sub     a2, a2, a0
  sub     a3, a3, a0
  OUT     a1
  OUT     a2
  OUT     a3
  # --- case 11: mcycle inhibited (bit 0)
  li      TESTNUM, 11
  li      t0, 1
  csrw    0x320, t0
  csrr    a0, mcycle
  nop
  csrr    a1, mcycle
  csrw    0x320, zero
  csrr    a2, mcycle
  csrr    a3, mcycle
  sub     a1, a1, a0
  sub     a2, a2, a0
  sub     a3, a3, a0
  OUT     a1
  OUT     a2
  OUT     a3
  addi    s11, s11, -1
  bnez    s11, 10b

  # --- the results, as stored above
  la      s0, out
  li      TESTNUM, 2
  lw      t0, 0(s0)
  li      t1, 0x0
  bne     t0, t1, fail
  lw      t0, 4(s0)
  li      t1, 0x0
  bne     t0, t1, fail
  lw      t0, 8(s0)
  li      t1, 0x5
  bne     t0, t1, fail
  li      TESTNUM, 3
  lw      t0, 12(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  lw      t0, 16(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  lw      t0, 20(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  li      TESTNUM, 4
  lw      t0, 24(s0)
  li      t1, 0x3e8
  bne     t0, t1, fail
  lw      t0, 28(s0)
  li      t1, 0x3e8
  bne     t0, t1, fail
  lw      t0, 32(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  lw      t0, 36(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  lw      t0, 40(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  li      TESTNUM, 5
  lw      t0, 44(s0)
  li      t1, 0xfffffffd
  bne     t0, t1, fail
  lw      t0, 48(s0)
  li      t1, 0x0
  bne     t0, t1, fail
  lw      t0, 52(s0)
  li      t1, 0xfffffffe
  bne     t0, t1, fail
  lw      t0, 56(s0)
  li      t1, 0x0
  bne     t0, t1, fail
  lw      t0, 60(s0)
  li      t1, 0xffffffff
  bne     t0, t1, fail
  lw      t0, 64(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  lw      t0, 68(s0)
  li      t1, 0x0
  bne     t0, t1, fail
  lw      t0, 72(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  lw      t0, 76(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  lw      t0, 80(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  li      TESTNUM, 6
  lw      t0, 84(s0)
  li      t1, 0x5
  bne     t0, t1, fail
  lw      t0, 88(s0)
  li      t1, 0x6
  bne     t0, t1, fail
  lw      t0, 92(s0)
  li      t1, 0x6
  bne     t0, t1, fail
  lw      t0, 96(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  li      TESTNUM, 7
  lw      t0, 100(s0)
  li      t1, 0x3
  bne     t0, t1, fail
  lw      t0, 104(s0)
  li      t1, 0x3
  bne     t0, t1, fail
  lw      t0, 108(s0)
  li      t1, 0x3
  bne     t0, t1, fail
  li      TESTNUM, 8
  lw      t0, 112(s0)
  li      t1, 0x8
  bne     t0, t1, fail
  lw      t0, 116(s0)
  li      t1, 0x2
  bne     t0, t1, fail
  lw      t0, 120(s0)
  li      t1, 0x8
  bne     t0, t1, fail
  li      TESTNUM, 9
  lw      t0, 124(s0)
  li      t1, 0x2
  bne     t0, t1, fail
  lw      t0, 128(s0)
  li      t1, 0x5
  bne     t0, t1, fail
  lw      t0, 132(s0)
  li      t1, 0x5
  bne     t0, t1, fail
  li      TESTNUM, 10
  lw      t0, 136(s0)
  li      t1, 0x0
  bne     t0, t1, fail
  lw      t0, 140(s0)
  li      t1, 0x0
  bne     t0, t1, fail
  lw      t0, 144(s0)
  li      t1, 0x0
  bne     t0, t1, fail
  li      TESTNUM, 11
  lw      t0, 148(s0)
  li      t1, 0x0
  bne     t0, t1, fail
  lw      t0, 152(s0)
  li      t1, 0x0
  bne     t0, t1, fail
  lw      t0, 156(s0)
  li      t1, 0x0
  bne     t0, t1, fail

  .option pop

  TEST_PASSFAIL

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA
out: .space 256
RVTEST_DATA_END
