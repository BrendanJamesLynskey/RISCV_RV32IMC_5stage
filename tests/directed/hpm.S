/*
 * hpm.S — the hardware performance counters' registers (Zihpm): selecting an event, counting it, the
 * inhibit register, the 64-bit halves, and the user aliases. Core only (no lockstep): Spike's event
 * registers are not these.
 */

#include "riscv_test.h"
#include "test_macros.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  # Case 2: the reset default of mhpmevent3..16 is event N-2
  li      TESTNUM, 2
  csrr    a0, 0x323
  li      t1, 1
  bne     a0, t1, fail
  csrr    a0, 0x330
  li      t1, 14
  bne     a0, t1, fail

  # Case 3: counter 4 counts retired conditional branches (event 11): a loop of exactly 10
  li      TESTNUM, 3
  li      t0, 11
  csrw    0x324, t0
  csrw    0xB04, zero
  csrw    0xB84, zero
  li      t0, 10
1: addi    t0, t0, -1
  bnez    t0, 1b
  nop
  nop
  csrr    a0, 0xB04
  li      t1, 10
  bne     a0, t1, fail
  csrr    a0, 0xC04                 # the user alias reads the same counter
  bne     a0, t1, fail

  # Case 4: mcountinhibit stops it
  li      TESTNUM, 4
  nop
  nop
  nop
  csrr    a2, 0xB04
  li      t0, 0x10                  # bit 4 = counter 4
  csrw    0x320, t0
  li      t0, 10
2: addi    t0, t0, -1
  bnez    t0, 2b
  nop
  nop
  csrr    a0, 0xB04
  bne     a0, a2, fail
  csrw    0x320, zero

  # Case 5: event 0 counts nothing; the high half carries (written just below the wrap)
  li      TESTNUM, 5
  csrw    0x324, zero
  csrw    0xB04, zero
  li      t0, 10
3: addi    t0, t0, -1
  bnez    t0, 3b
  nop
  nop
  csrr    a0, 0xB04
  bnez    a0, fail
  li      t0, 11
  csrw    0x324, t0
  li      t0, -4
  csrw    0xB04, t0
  csrw    0xB84, zero
  li      t0, 8
4: addi    t0, t0, -1
  bnez    t0, 4b
  nop
  nop
  csrr    a0, 0xB84
  li      t1, 1
  bne     a0, t1, fail
  csrr    a0, 0xC84
  bne     a0, t1, fail

  TEST_PASSFAIL

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA
RVTEST_DATA_END
