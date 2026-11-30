/*
 * amo_resv_trap.S — a trap or MRET clears the LR/SC reservation (the core's documented choice).
 *
 * After LR, an ECALL, an illegal instruction, a misaligned access, an MRET and a timer interrupt
 * each make the following SC fail (rd = 1, memory unchanged). The last part is a lost-update
 * check: an LR/SC increment loop is interrupted by a timer whose handler also updates the
 * counter word with a plain load and store; if a reservation survived an interrupt, the SC would
 * overwrite the handler's update and the total would be short. Spike keeps the reservation
 * across a trap, so this test is not compared with it (tests/isa/run_isa.sh NO_LOCKSTEP).
 */

#include "riscv_test.h"
#include "test_macros.h"

#define TIMER_BASE 0x20000200
#define MIE_MTIE   (1 << 7)
#define MSTATUS_MIE (1 << 3)

RVTEST_RV32U
RVTEST_CODE_BEGIN

  la      t0, handler
  csrw    mtvec, t0
  la      s0, tdat
  li      s2, 0                   # traps and interrupts taken
  li      s6, 0                   # 1: the handler is serving the timer

  .option push
  .option norvc                   # the handler skips 4-byte instructions

#define SC_MUST_FAIL(n)                    \
  li      t2, 0x7777;                      \
  sc.w    t3, t2, (s0);                    \
  li      t4, 1;                           \
  bne     t3, t4, fail;                    \
  lw      t5, 0(s0);                       \
  li      t1, 0x1234;                      \
  bne     t5, t1, fail;                    \
  li      t1, n;                           \
  bne     s2, t1, fail

  li      TESTNUM, 2              # sanity: LR then SC with nothing between succeeds
  li      t1, 0x1234
  sw      t1, 0(s0)
  lr.w    t0, (s0)
  sc.w    t3, t1, (s0)
  bnez    t3, fail

  li      TESTNUM, 3              # ECALL between LR and SC
  lr.w    t0, (s0)
  ecall
  SC_MUST_FAIL(1)

  li      TESTNUM, 4              # an illegal instruction in between
  lr.w    t0, (s0)
  .word   0xffffffff
  SC_MUST_FAIL(2)

  li      TESTNUM, 5              # a misaligned load in between
  lr.w    t0, (s0)
  addi    t6, s0, 1
  lw      t5, 0(t6)
  SC_MUST_FAIL(3)

  li      TESTNUM, 6              # an MRET in between (to the next instruction)
  lr.w    t0, (s0)
  la      t6, 1f
  csrw    mepc, t6
  mret
1:
  li      t2, 0x7777
  sc.w    t3, t2, (s0)
  li      t4, 1
  bne     t3, t4, fail
  lw      t5, 0(s0)
  li      t1, 0x1234
  bne     t5, t1, fail

  li      TESTNUM, 7              # a misaligned AMO (the trap is taken in MEM) between LR and SC
  lr.w    t0, (s0)
  addi    t6, s0, 2
  amoadd.w t5, t5, (t6)
  SC_MUST_FAIL(4)

  # Lost-update check with timer interrupts. Timer: prescaler 0, compare 40, auto-reload, enabled.
  li      TESTNUM, 8
  sw      zero, 0(s0)
  li      s2, 0
  li      s6, 1
  li      t0, TIMER_BASE
  sw      zero, 4(t0)
  li      t1, 40
  sw      t1, 8(t0)
  sw      zero, 12(t0)
  li      t1, 3
  sw      t1, 0(t0)
  li      t1, MIE_MTIE
  csrw    mie, t1
  csrsi   mstatus, MSTATUS_MIE

  li      s7, 2000                # increments
  li      s8, 0                   # failed SCs
1:
  lr.w    t0, (s0)
  addi    t0, t0, 1
  sc.w    t3, t0, (s0)
  beqz    t3, 2f
  addi    s8, s8, 1
  j       1b
2:
  addi    s7, s7, -1
  bnez    s7, 1b

  csrci   mstatus, MSTATUS_MIE
  li      t0, TIMER_BASE
  sw      zero, 0(t0)

  li      TESTNUM, 9              # the total is 2000 plus what each interrupt added
  lw      t5, 0(s0)
  li      t1, 1000
  mul     t2, s2, t1
  li      t1, 2000
  add     t2, t2, t1
  bne     t5, t2, fail

  li      TESTNUM, 10             # interrupts were taken, and some of them failed an SC
  li      t1, 10
  blt     s2, t1, fail
  beqz    s8, fail

  .option pop

  TEST_PASSFAIL

  .align  2
handler:
  bnez    s6, timer
  csrr    t6, mepc                # an exception: skip the instruction
  addi    t6, t6, 4
  csrw    mepc, t6
  addi    s2, s2, 1
  mret
timer:
  li      t5, TIMER_BASE
  li      t6, 1
  sw      t6, 16(t5)              # clear the match flag
  lw      t5, 0(s0)               # the handler updates the counter word with a plain load and store
  addi    t5, t5, 1000
  sw      t5, 0(s0)
  addi    s2, s2, 1
  mret

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA
  .align 4
tdat:
  .word 0
RVTEST_DATA_END
