/*
 * zkr_dead.S — a source that dies after start-up. run_isa.sh runs it with +zkr_stuck_at=1500: from raw
 * sample 1500 the noise model outputs a constant 1 (after the 1024-sample BIST). The repetition-count test
 * must take the source to DEAD, and DEAD must hold: every later read is DEAD (11) with no entropy bits,
 * for as long as the test looks (a reset is the only way out, proved in tests/formal/sva/zkr_props.sv).
 * Core only (no lockstep).
 */

#include "riscv_test.h"
#include "test_macros.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  .option push
  .option norvc

  # Case 2: reads until DEAD (bounded); at least one ES16 must have been seen first (healthy start-up)
  li      TESTNUM, 2
  li      s0, 0                     # ES16 values seen
  li      t3, 400000
1:addi    t3, t3, -1
  beqz    t3, fail
  csrrw   a0, 0x015, zero
  srli    t1, a0, 30
  li      t2, 3
  beq     t1, t2, 2f
  li      t2, 2
  bne     t1, t2, 1b
  addi    s0, s0, 1
  j       1b
2:beqz    s0, fail
  li      t1, 0xC0000000
  bne     a0, t1, fail              # DEAD, no entropy bits

  # Case 3: it stays DEAD, for a long time
  li      TESTNUM, 3
  li      t3, 20000
3:addi    t3, t3, -1
  beqz    t3, 4f
  csrrw   a0, 0x015, zero
  bne     a0, t1, fail
  j       3b
4:

  TEST_PASSFAIL

  .option pop

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA
RVTEST_DATA_END
