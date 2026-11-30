/*
 * amo_misaligned.S — a misaligned LR.W, SC.W or AMO*.W traps and does nothing else.
 *
 * LR.W raises load address misaligned (mcause 4); SC.W and every AMO raise store/AMO
 * address misaligned (mcause 6), at addresses +1, +2 and +3, with mtval = the address.
 * The destination register keeps its value, memory is not written, and an aligned access
 * next to the failed one works (no trap). The misaligned AMO is the instruction a trap
 * stops in MEM: the instruction after it must not run before the handler.
 * Runs in lockstep with Spike.
 */

#include "riscv_test.h"
#include "test_macros.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  la      t0, handler
  csrw    mtvec, t0
  la      s0, tdat
  li      s2, 0                   # traps taken
  li      t3, 0x5a5a5a5a          # what rd must still hold after a trap
  li      t2, -1

  .option push
  .option norvc                   # the handler skips 4-byte instructions

#define CHECK_TRAP(n, cause, offset)        \
  li      t1, n;                            \
  bne     s2, t1, fail;                     \
  li      t1, cause;                        \
  bne     s3, t1, fail;                     \
  addi    t1, s0, offset;                   \
  bne     s4, t1, fail;                     \
  li      t1, 0x04030201;                   \
  lw      t5, 0(s0);                        \
  bne     t5, t1, fail;                     \
  li      t1, 0x08070605;                   \
  lw      t5, 4(s0);                        \
  bne     t5, t1, fail

  # one misaligned access per operation and offset; n counts the traps
#define MIS(testnum, n, cause, offset, ...) \
  li      TESTNUM, testnum;                 \
  mv      t4, t3;                           \
  addi    a0, s0, offset;                   \
  __VA_ARGS__;                              \
  bne     t4, t3, fail;                     \
  CHECK_TRAP(n, cause, offset)

  MIS(2,  1,  4, 1, lr.w   t4, (a0))
  MIS(3,  2,  4, 2, lr.w   t4, (a0))
  MIS(4,  3,  4, 3, lr.w   t4, (a0))
  MIS(5,  4,  6, 1, sc.w   t4, t2, (a0))
  MIS(6,  5,  6, 2, sc.w   t4, t2, (a0))
  MIS(7,  6,  6, 3, sc.w   t4, t2, (a0))
  MIS(8,  7,  6, 1, amoswap.w t4, t2, (a0))
  MIS(9,  8,  6, 2, amoadd.w  t4, t2, (a0))
  MIS(10, 9,  6, 3, amoxor.w  t4, t2, (a0))
  MIS(11, 10, 6, 1, amoand.w  t4, t2, (a0))
  MIS(12, 11, 6, 2, amoor.w   t4, t2, (a0))
  MIS(13, 12, 6, 3, amomin.w  t4, t2, (a0))
  MIS(14, 13, 6, 1, amomax.w  t4, t2, (a0))
  MIS(15, 14, 6, 2, amominu.w t4, t2, (a0))
  MIS(16, 15, 6, 3, amomaxu.w t4, t2, (a0))
  MIS(17, 16, 6, 1, amoadd.w.aqrl t4, t2, (a0))

  li      TESTNUM, 18             # the instruction after a trapping AMO does not run early:
  li      s5, 0                   # the handler sees s5 = 0
  addi    a0, s0, 2
  amoadd.w t4, t2, (a0)
  li      s5, 1                   # (skipped to here by the handler: runs after it)
  li      t1, 1
  bne     s5, t1, fail
  bnez    s6, fail                # s6 = s5 as the handler saw it
  li      t1, 17
  bne     s2, t1, fail

  li      TESTNUM, 19             # aligned accesses do not trap
  li      t6, 0
  lr.w    t4, (s0)
  li      t1, 0x04030201
  bne     t4, t1, fail
  sc.w    t4, t1, (s0)
  bnez    t4, fail
  amoadd.w t4, t6, (s0)
  bne     t4, t1, fail
  addi    t1, s0, 4
  amoswap.w t4, t6, (t1)
  li      t1, 0x08070605
  bne     t4, t1, fail
  li      t1, 17
  bne     s2, t1, fail

  .option pop

  TEST_PASSFAIL

  .align  2
handler:                          # record the trap and skip the instruction
  csrr    s3, mcause
  csrr    s4, mtval
  mv      s6, s5                  # what s5 held when the trap was taken
  csrr    t6, mepc
  addi    t6, t6, 4
  csrw    mepc, t6
  addi    s2, s2, 1
  mret

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA
  .align 4
tdat:
  .word 0x04030201
  .word 0x08070605
RVTEST_DATA_END
