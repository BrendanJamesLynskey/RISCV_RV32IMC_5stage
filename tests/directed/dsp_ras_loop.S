/*
 * dsp_ras_loop.S — calls and returns inside Xbrvdsp hardware loops, checked in lockstep with Spike.
 *
 * The loop end resolves in EX like a branch and trains the BTB as a branch; calls and returns train it as
 * jumps and use the return-address stack. Cases:
 *   2  the body is a call and the loop end: the return lands on the loop-end instruction, 10 times
 *   3  the body starts with a call (lp_start is a call) and has a second call before the loop end
 *   4  a function whose body is a hardware loop with compressed code and a call to a leaf that returns
 *      with c.jr, called five times from an ordinary loop
 *   5  a loop of one pass (count 1) whose end follows a return: the loop end falls through on its first
 *      resolution while the return beside it is predicted from the stack
 */

#include "riscv_test.h"
#include "test_macros.h"

#define LP_SETUP(rs)  .insn i CUSTOM_1, 6, x0, rs, 0
#define LP_END        .insn i CUSTOM_1, 7, x0, x0, 0
#define LP_RD(rd)     .insn i CUSTOM_1, 3, rd, x0, 8

RVTEST_RV32U
RVTEST_CODE_BEGIN

  .option push
  .option norvc
  la      sp, stack_top

  # Case 2: call, loop end; 10 passes
  li      TESTNUM, 2
  li      a0, 0
  li      t0, 10
  LP_SETUP(t0)
  jal     ra, leaf1
  LP_END
  li      t1, 10
  bne     a0, t1, fail
  LP_RD(a1)
  bnez    a1, fail

  # Case 3: lp_start is a call; a second call before the loop end; 7 passes
  li      TESTNUM, 3
  li      a0, 0
  li      t0, 7
  LP_SETUP(t0)
  jal     ra, leaf1
  addi    a0, a0, 100
  jal     ra, leaf2
  LP_END
  li      t1, 7 * (1 + 100 + 1000)
  bne     a0, t1, fail

  # Case 4: a hardware loop inside a function, the function called five times
  li      TESTNUM, 4
  li      a0, 0
  li      s2, 5
1:
  jal     ra, hwfun
  addi    s2, s2, -1
  bnez    s2, 1b
  li      t1, 5 * 4 * (2 + 1)
  bne     a0, t1, fail

  # Case 5: count 1: the loop end falls through at once, just after a predicted return
  li      TESTNUM, 5
  li      a0, 0
  li      s2, 4
2:
  li      t0, 1
  LP_SETUP(t0)
  jal     ra, leaf1
  LP_END
  addi    s2, s2, -1
  bnez    s2, 2b
  li      t1, 4
  bne     a0, t1, fail

  TEST_PASSFAIL

leaf1:
  addi    a0, a0, 1
  ret
leaf2:
  addi    a0, a0, 1000
  ret

hwfun:
  addi    sp, sp, -16
  sw      ra, 12(sp)
  li      t0, 4
  LP_SETUP(t0)
  .option push
  .option rvc
  c.addi  a0, 2
  c.jal   cleaf
  c.nop
  .option pop
  LP_END
  lw      ra, 12(sp)
  addi    sp, sp, 16
  ret
  .option push
  .option rvc
cleaf:
  c.addi  a0, 1
  c.jr    ra
  .option pop
  .option pop

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA
  .align  4
stack:
  .skip   256
stack_top:
RVTEST_DATA_END
