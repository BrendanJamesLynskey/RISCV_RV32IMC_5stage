/*
 * amo_lrsc.S — LR.W and SC.W: the reservation rules that the spec fixes and that
 * Spike and the core agree on.
 *
 * SC succeeds (rd = 0, memory written) only if a reservation is valid and is for the
 * same word; whatever the outcome it clears the reservation; a failed SC writes nothing
 * and returns a non-zero rd (1). LR with a second LR moves the reservation (one hart,
 * one reservation). The reservation granule is one aligned word. A plain store or an
 * AMO between LR and SC leaves the reservation alone (allowed on one hart; the core
 * and Spike do the same). A trap or MRET clears it on the core (amo_resv_trap.S); that
 * is not checked here because Spike keeps it. Also an atomic-increment retry loop,
 * the register forms (rd = rs1, rd = x0) and the aq and rl bits.
 * Runs in lockstep with Spike.
 */

#include "riscv_test.h"
#include "test_macros.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  la      s0, tdat
  la      s1, tdat2

  li      TESTNUM, 2              # SC with no reservation (after reset): fails, writes nothing
  li      t1, 0x1111
  sw      t1, 0(s0)
  li      t2, 0x2222
  sc.w    t3, t2, (s0)
  li      t4, 1
  bne     t3, t4, fail
  lw      t5, 0(s0)
  bne     t5, t1, fail

  li      TESTNUM, 3              # LR then SC, same word: succeeds
  lr.w    t0, (s0)
  bne     t0, t1, fail
  sc.w    t3, t2, (s0)
  bnez    t3, fail
  lw      t5, 0(s0)
  bne     t5, t2, fail

  li      TESTNUM, 4              # SC clears the reservation: a second SC fails
  li      t2, 0x3333
  sc.w    t3, t2, (s0)
  li      t4, 1
  bne     t3, t4, fail
  lw      t5, 0(s0)
  li      t1, 0x2222
  bne     t5, t1, fail

  li      TESTNUM, 5              # SC to a different word than the LR: fails, and clears it
  sw      zero, 0(s1)
  lr.w    t0, (s0)
  li      t2, 0x4444
  sc.w    t3, t2, (s1)
  li      t4, 1
  bne     t3, t4, fail
  lw      t5, 0(s1)
  bnez    t5, fail
  sc.w    t3, t2, (s0)            # the failed SC cleared the reservation for s0 too
  bne     t3, t4, fail

  li      TESTNUM, 6              # a second LR moves the reservation
  lr.w    t0, (s0)
  lr.w    t0, (s1)
  li      t2, 0x5555
  sc.w    t3, t2, (s0)            # not the reserved word: fails (and clears)
  li      t4, 1
  bne     t3, t4, fail
  lr.w    t0, (s0)
  lr.w    t0, (s1)
  sc.w    t3, t2, (s1)            # the reserved word: succeeds
  bnez    t3, fail
  lw      t5, 0(s1)
  bne     t5, t2, fail

  li      TESTNUM, 7              # a plain store in between: the reservation stays (permitted)
  lr.w    t0, (s0)
  sw      t0, 0(s1)               # a different word
  li      t2, 0x6666
  sc.w    t3, t2, (s0)
  bnez    t3, fail
  lr.w    t0, (s0)
  sw      t0, 0(s0)               # the same word
  sc.w    t3, t2, (s0)
  bnez    t3, fail

  li      TESTNUM, 8              # an AMO in between: the reservation stays
  lr.w    t0, (s0)
  amoadd.w t6, t2, (s1)
  sc.w    t3, t2, (s0)
  bnez    t3, fail
  lr.w    t0, (s0)
  amoadd.w t6, t2, (s0)           # to the reserved word itself
  sc.w    t3, t2, (s0)
  bnez    t3, fail

  li      TESTNUM, 9              # rd = x0 and rd = rs1 forms of LR and SC
  li      t1, 0x7777
  sw      t1, 0(s0)
  lr.w    x0, (s0)
  li      t2, 0x8888
  sc.w    x0, t2, (s0)            # rd = x0: still stores
  lw      t5, 0(s0)
  bne     t5, t2, fail
  mv      a1, s0
  lr.w    a1, (a1)                # rd = rs1
  bne     a1, t2, fail
  li      t2, 0x9999
  sc.w    t3, t2, (s0)
  bnez    t3, fail
  lw      t5, 0(s0)
  bne     t5, t2, fail
  mv      a1, s0
  lr.w    t0, (s0)
  sc.w    a1, t2, (a1)            # SC rd = rs1
  bnez    a1, fail

  li      TESTNUM, 10             # SC rd = rs2: the result replaces the data after the store
  lr.w    t0, (s0)
  li      t2, 0xaaaa
  mv      a2, t2
  sc.w    a2, a2, (s0)
  bnez    a2, fail
  lw      t5, 0(s0)
  bne     t5, t2, fail
  sc.w    a2, a2, (s0)            # now no reservation: fails (rd = 1), memory still 0xaaaa
  li      t4, 1
  bne     a2, t4, fail
  lw      t5, 0(s0)
  bne     t5, t2, fail

  li      TESTNUM, 11             # aq and rl bits accepted on LR and SC
  lr.w.aq t0, (s0)
  li      t2, 0xbbbb
  sc.w.rl t3, t2, (s0)
  bnez    t3, fail
  lr.w.aqrl t0, (s0)
  sc.w.aqrl t3, t2, (s0)
  bnez    t3, fail
  lr.w.aq t0, (s0)
  sc.w.aq t3, t2, (s0)
  bnez    t3, fail

  li      TESTNUM, 12             # atomic increment with a retry loop, as a spin-lock or counter does
  sw      zero, 0(s0)
  li      s2, 50
1:
  lr.w    t0, (s0)
  addi    t0, t0, 1
  sc.w    t3, t0, (s0)
  bnez    t3, 1b
  addi    s2, s2, -1
  bnez    s2, 1b
  lw      t5, 0(s0)
  li      t1, 50
  bne     t5, t1, fail

  li      TESTNUM, 13             # a lock: acquire with LR/SC (test and set), release with a store
  sw      zero, 0(s1)
  li      s3, 3
2:
  lr.w    t0, (s1)
  bnez    t0, fail                # the lock must be free
  li      t1, 1
  sc.w    t3, t1, (s1)
  bnez    t3, 2b
  lw      t5, 0(s1)
  bne     t5, t1, fail
  sw      zero, 0(s1)             # release
  addi    s3, s3, -1
  bnez    s3, 2b

  li      TESTNUM, 14             # LR result is the word, sign-extended from 32 bits (no-op at XLEN 32), then used at once
  li      t1, 0x80000001
  sw      t1, 0(s0)
  lr.w    t0, (s0)
  addi    t0, t0, 1               # dependent use of the LR result, next instruction
  li      t2, 0x80000002
  bne     t0, t2, fail
  sc.w    t3, t0, (s0)
  addi    t3, t3, 5               # dependent use of the SC result
  li      t2, 5
  bne     t3, t2, fail
  lw      t5, 0(s0)
  li      t2, 0x80000002
  bne     t5, t2, fail

  TEST_PASSFAIL

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA
  .align 4
tdat:
  .word 0
tdat2:
  .word 0
RVTEST_DATA_END
