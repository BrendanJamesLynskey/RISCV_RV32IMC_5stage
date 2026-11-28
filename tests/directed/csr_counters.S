/*
 * csr_counters.S — the 64-bit machine counters and their user aliases.
 *
 * Checks, on the core and on Spike (whose counters differ in value: Spike
 * counts one cycle per instruction), only things true for both:
 *   - mcycleh/minstreth are writable and the low half carries into the high half;
 *   - cycle/instret (0xC00/0xC02) and cycleh/instreth (0xC80/0xC82) read the same
 *     counters as the machine-level CSRs;
 * The counter values themselves differ between the two, so lockstep.py masks
 * the register write of any CSR read of a counter; only boolean results
 * (sltiu, seqz) are used after the reads.
 */

#include "riscv_test.h"
#include "test_macros.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  # Case 2: the low half carries into mcycleh
  li      TESTNUM, 2
  csrw    mcycleh, zero
  li      t0, -16
  csrw    mcycle, t0                # 16 below the wrap
  .rept 48
  nop
  .endr
  csrr    a0, mcycleh
  li      t1, 1
  bne     a0, t1, fail
  csrr    a0, mcycle                # wrapped: a small number
  sltiu   a0, a0, 200
  beqz    a0, fail

  # Case 3: the same for minstret
  li      TESTNUM, 3
  csrw    minstreth, zero
  li      t0, -16
  csrw    minstret, t0
  .rept 48
  nop
  .endr
  csrr    a0, minstreth
  li      t1, 1
  bne     a0, t1, fail
  csrr    a0, minstret
  sltiu   a0, a0, 200
  beqz    a0, fail

  # Case 4: the user aliases read the same counters (the high halves are 1 here)
  li      TESTNUM, 4
  csrr    a0, cycleh
  li      t1, 1
  bne     a0, t1, fail
  csrr    a0, instreth
  bne     a0, t1, fail
  csrr    a0, cycle
  csrr    a1, mcycle                # a later read of the same counter is not smaller (both small after the wrap)
  sltu    a1, a1, a0
  bnez    a1, fail
  csrr    a0, instret
  csrr    a1, minstret
  sltu    a1, a1, a0
  bnez    a1, fail

  TEST_PASSFAIL

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA
RVTEST_DATA_END
