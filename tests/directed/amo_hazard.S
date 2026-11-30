/*
 * amo_hazard.S — AMOs, LR and SC next to the instructions that feed them and use their results.
 *
 * An AMO is held in MEM for its read and its write, so the pipeline behind it waits, and its
 * result arrives like a load's (one bubble for a dependent instruction). Checks: a producer
 * right before the AMO (forwarded address and operand, also from a load), the result used by
 * the next instruction (ALU, branch, store data, address of a load and of another AMO), a chain of
 * AMOs on one word, an AMO straight after a store to the same word (still in the write buffer),
 * a load straight after an AMO, AMOs on lines that are not in the cache (misses) and in a
 * loop that evicts them, an AMO in the shadow of a mispredicted branch (must not run), and
 * AMOs mixed with compressed instructions so that a 32-bit AMO straddles a word boundary.
 * Runs in lockstep with Spike.
 */

#include "riscv_test.h"
#include "test_macros.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  la      s0, tdat

  li      TESTNUM, 2              # producer right before the AMO: address and operand from the previous instructions
  li      t1, 100
  sw      t1, 0(s0)
  mv      a0, s0                  # address produced one instruction before
  li      a1, 23                  # operand produced one instruction before
  amoadd.w a2, a1, (a0)
  li      t2, 100
  bne     a2, t2, fail
  lw      t3, 0(s0)
  li      t2, 123
  bne     t3, t2, fail

  li      TESTNUM, 3              # operand from a load right before (load-use into the AMO's rs2)
  la      t4, tval
  lw      a1, 0(t4)               # 1000
  amoadd.w a2, a1, (s0)
  li      t2, 123
  bne     a2, t2, fail
  lw      t3, 0(s0)
  li      t2, 1123
  bne     t3, t2, fail

  li      TESTNUM, 4              # address from a load right before
  la      t4, tptr
  lw      a0, 0(t4)               # = tdat
  amoswap.w a2, a1, (a0)
  li      t2, 1123
  bne     a2, t2, fail
  lw      t3, 0(s0)
  li      t2, 1000
  bne     t3, t2, fail

  li      TESTNUM, 5              # result used by the very next instruction (ALU)
  li      a1, 5
  amoadd.w a2, a1, (s0)
  addi    a3, a2, 1
  li      t2, 1001
  bne     a3, t2, fail

  li      TESTNUM, 6              # result used by a branch right after
  li      a1, 1
  amoswap.w a2, a1, (s0)
  beq     a2, a2, 1f
  j       fail
1:
  li      t2, 1005
  bne     a2, t2, fail

  li      TESTNUM, 7              # result is the data of the next store
  li      a1, 77
  amoswap.w a2, a1, (s0)          # a2 = 1, memory 77
  sw      a2, 4(s0)
  lw      t3, 4(s0)
  li      t2, 1
  bne     t3, t2, fail

  li      TESTNUM, 8              # result is the address of the next load, and of the next AMO
  la      t4, tptr
  sw      s0, 0(t4)
  li      a1, 0
  amoadd.w a2, a1, (t4)           # a2 = tdat (the pointer's value)
  lw      a3, 0(a2)               # load through the AMO's result
  li      t2, 77
  bne     a3, t2, fail
  amoadd.w a4, a1, (t4)
  amoswap.w a5, a1, (a4)          # AMO through the AMO's result: a5 = 77
  bne     a5, t2, fail
  lw      t3, 0(s0)
  bnez    t3, fail

  li      TESTNUM, 9              # a chain of AMOs on one word, each result the next operand
  li      t1, 1
  sw      t1, 0(s0)
  li      a1, 1
  amoadd.w a1, a1, (s0)           # mem 2, a1 1
  amoadd.w a1, a1, (s0)           # mem 3, a1 2
  amoadd.w a1, a1, (s0)           # mem 5, a1 3
  amoadd.w a1, a1, (s0)           # mem 8, a1 5
  amoadd.w a1, a1, (s0)           # mem 13, a1 8
  lw      t3, 0(s0)
  li      t2, 13
  bne     t3, t2, fail
  li      t2, 8
  bne     a1, t2, fail

  li      TESTNUM, 10             # an AMO straight after a store to the same word
  li      t1, 0x55
  sw      t1, 0(s0)
  amoadd.w a2, t1, (s0)
  bne     a2, t1, fail
  lw      t3, 0(s0)
  li      t2, 0xaa
  bne     t3, t2, fail
  sw      t1, 0(s0)               # a store straight after an AMO, then a load
  lw      t3, 0(s0)
  bne     t3, t1, fail

  li      TESTNUM, 11             # a load straight after an AMO sees the new value, and so does one after SC
  li      t1, 3
  sw      t1, 0(s0)
  amoadd.w a2, t1, (s0)
  lw      t3, 0(s0)
  li      t2, 6
  bne     t3, t2, fail
  lr.w    a2, (s0)
  sc.w    a3, t1, (s0)
  lw      t3, 0(s0)
  bne     t3, t1, fail
  bnez    a3, fail

  li      TESTNUM, 12             # AMOs on 64 different lines, none in the cache before: each one misses, then the sum is checked
  la      s1, big
  li      s2, 64
  li      t1, 0
1:
  sw      s2, 0(s1)               # store (miss, fill) then AMO on the same line
  amoadd.w a2, s2, (s1)
  bne     a2, s2, fail
  add     t1, t1, s2
  addi    s1, s1, 16
  addi    s2, s2, -1
  bnez    s2, 1b
  la      s1, big
  li      s2, 64
  li      t3, 0
2:
  lw      a2, 0(s1)
  add     t3, t3, a2
  addi    s1, s1, 16
  addi    s2, s2, -1
  bnez    s2, 2b
  slli    t1, t1, 1               # the words now hold twice the value that was stored
  bne     t3, t1, fail

  li      TESTNUM, 13             # an AMO as the first access to its line (a read miss: the AMO fills it)
  la      s1, big2
  li      a1, 9
  amoadd.w a2, a1, (s1)
  bnez    a2, fail
  lw      t3, 0(s1)
  bne     t3, a1, fail
  amoxor.w a2, a1, (s1)
  bne     a2, a1, fail
  lw      t3, 0(s1)
  bnez    t3, fail

  li      TESTNUM, 14             # an AMO in the shadow of a mispredicted branch does not run
  li      t1, 5
  sw      t1, 0(s0)
  li      a1, 1000
  li      t4, 0
  beq     t4, zero, 3f            # taken; the static predictor fetches the fall-through first
  amoadd.w a2, a1, (s0)
  amoadd.w a2, a1, (s0)
3:
  lw      t3, 0(s0)
  bne     t3, t1, fail
  bne     t4, zero, 4f            # not taken; a predictor that guessed taken fetched the AMO below
  j       5f
4:
  amoswap.w a2, a1, (s0)
5:
  lw      t3, 0(s0)
  bne     t3, t1, fail
  li      t4, 3
6:                                # a loop whose last branch mispredicts with an AMO behind it
  amoadd.w a2, t4, (s0)
  addi    t4, t4, -1
  bnez    t4, 6b
  lw      t3, 0(s0)
  li      t2, 11                  # 5 + 3 + 2 + 1
  bne     t3, t2, fail

  li      TESTNUM, 15             # an AMO straddling a word boundary, between compressed instructions
  li      t1, 40
  sw      t1, 0(s0)
  .option push
  .option rvc
  c.nop
  amoadd.w a2, t1, (s0)           # 32-bit, at a 2 mod 4 address
  c.nop
  amoadd.w a3, t1, (s0)
  c.nop
  c.nop
  lr.w    a4, (s0)
  c.nop
  sc.w    a5, a4, (s0)
  c.mv    a6, a5
  .option pop
  li      t2, 40
  bne     a2, t2, fail
  li      t2, 80
  bne     a3, t2, fail
  li      t2, 120
  bne     a4, t2, fail
  bnez    a5, fail
  bnez    a6, fail

  TEST_PASSFAIL

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA
  .align 4
tdat:
  .word 0
  .word 0
tval:
  .word 1000
tptr:
  .word tdat
  .align 6
big:
  .skip 1024
  .align 6
big2:
  .skip 64
RVTEST_DATA_END
