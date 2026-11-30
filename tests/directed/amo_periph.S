/*
 * amo_periph.S — AMOs, LR and SC in the uncached peripheral window.
 *
 * The window is not cached, and the bus has no exclusive access, so an AMO there is a bus read and
 * a bus write one after the other, and nothing else can come between them on a one-hart system. They work
 * (they do not trap; the specification allows either). The timer's compare register (no side
 * effects while the timer is off) is the target: every AMO operation, then LR/SC, with
 * the SRAM still correct around them, then long runs of them over cold code, so that an
 * instruction-fetch stall falls on every cycle of an access (the D-cache holds an uncached
 * result until the core takes it). Spike does not model the peripherals, so no lockstep.
 */

#include "riscv_test.h"
#include "test_macros.h"

#define TIMER_BASE 0x20000200

RVTEST_RV32U
RVTEST_CODE_BEGIN

  li      s0, TIMER_BASE
  addi    s0, s0, 8               # the compare register
  sw      zero, -8(s0)            # timer off
  la      s1, scratch

#define PER(n, op, init, operand, expect)  \
  li      TESTNUM, n;                      \
  li      t1, init;                        \
  sw      t1, 0(s0);                       \
  li      t2, operand;                     \
  op      t3, t2, (s0);                    \
  bne     t3, t1, fail;                    \
  lw      t4, 0(s0);                       \
  li      t5, expect;                      \
  bne     t4, t5, fail

  PER(2,  amoswap.w, 0x80000001, 0x12345678, 0x12345678)
  PER(3,  amoadd.w,  0x7fffffff, 1,          0x80000000)
  PER(4,  amoxor.w,  0xf0f0f0f0, 0xffff0000, 0x0f0ff0f0)
  PER(5,  amoand.w,  0xf0f0f0f0, 0xffff0000, 0xf0f00000)
  PER(6,  amoor.w,   0xf0f0f0f0, 0x0000ffff, 0xf0f0ffff)
  PER(7,  amomin.w,  0x80000000, 0x7fffffff, 0x80000000)
  PER(8,  amomax.w,  0x80000000, 0x7fffffff, 0x7fffffff)
  PER(9,  amominu.w, 0x80000000, 0x7fffffff, 0x7fffffff)
  PER(10, amomaxu.w, 0x80000000, 0x7fffffff, 0x80000000)

  li      TESTNUM, 11             # LR then SC in the window
  li      t1, 0x2222
  sw      t1, 0(s0)
  lr.w    t0, (s0)
  bne     t0, t1, fail
  li      t2, 0x3333
  sc.w    t3, t2, (s0)
  bnez    t3, fail
  lw      t4, 0(s0)
  bne     t4, t2, fail
  sc.w    t3, t1, (s0)            # no reservation now
  li      t5, 1
  bne     t3, t5, fail
  lw      t4, 0(s0)
  bne     t4, t2, fail

  li      TESTNUM, 12             # SRAM is cached and correct around them
  li      t1, 5
  sw      t1, 0(s1)
  amoadd.w t3, t1, (s1)
  amoadd.w t4, t1, (s0)
  amoadd.w t5, t1, (s1)
  li      t2, 5
  bne     t3, t2, fail
  li      t2, 10
  bne     t5, t2, fail
  lw      t6, 0(s1)
  li      t2, 15
  bne     t6, t2, fail

  li      TESTNUM, 13             # AMOs in the window followed by cold code: an instruction-fetch stall
  sw      zero, 0(s0)             # lands on every phase of the access, none may repeat or lose the write
  li      t1, 1
  .set    k, 0
  .rept   48
  amoadd.w t3, t1, (s0)
  .rept   (k % 9)
  nop
  .endr
  .set    k, k + 1
  .endr
  lw      t4, 0(s0)
  li      t5, 48
  bne     t4, t5, fail

  li      TESTNUM, 14             # the same with LR/SC pairs, and an AMO that follows at once
  sw      zero, 0(s0)
  .set    k, 0
  .rept   32
  lr.w    t3, (s0)
  addi    t3, t3, 1
  sc.w    t6, t3, (s0)
  bnez    t6, fail
  .rept   (k % 7)
  nop
  .endr
  amoadd.w t3, t1, (s0)
  .set    k, k + 1
  .endr
  lw      t4, 0(s0)
  li      t5, 64
  bne     t4, t5, fail

  TEST_PASSFAIL

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA
  .align 4
scratch: .word 0
RVTEST_DATA_END
