/*
 * lp_sets_odd.S: lp.sets with a register whose bit 0 is set (the address of the loop body,
 * plus one). JALR and MEPC drop bit 0 (IALIGN = 16), so the loop-back address must too.
 * Not part of the ISA suite: site/bugs.py copies it into a scratch tree to trace it on
 * the loop unit before and after the fix.
 */
#include "riscv_test.h"
#include "test_macros.h"

#define LP_SET(rs)    .insn r CUSTOM_1, 0, 2, x0, rs, x0
#define LP_SETS(rs)   .insn r CUSTOM_1, 0, 2, x1, rs, x0
#define LP_END        .insn i CUSTOM_1, 7, x0, x0, 0

RVTEST_RV32U
RVTEST_CODE_BEGIN
  .option push
  .option norvc
  li      TESTNUM, 1
  li      a0, 0
  la      t1, body
  addi    t1, t1, 1               # odd
  li      t2, 3
  LP_SET(t2)                      # three passes
  LP_SETS(t1)                     # loop-back address, with bit 0 set
body:
  addi    a0, a0, 1
  LP_END
  li      t1, 3
  bne     a0, t1, fail
  .option pop
  TEST_PASSFAIL
RVTEST_CODE_END
  .data
RVTEST_DATA_BEGIN
  TEST_DATA
RVTEST_DATA_END
