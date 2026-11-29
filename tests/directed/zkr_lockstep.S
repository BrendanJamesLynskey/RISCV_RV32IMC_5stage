/*
 * zkr_lockstep.S — seed accesses in lockstep with Spike. The values differ (Spike's entropy is not the
 * core's), so lockstep.py masks the register write of every seed access; what is compared is the
 * instruction stream: the same instructions run, and the read-only forms trap on both sides with the same
 * cause. No branch depends on a seed value, so the streams do not diverge. Needs Spike with Zkr.
 */

#include "riscv_test.h"
#include "test_macros.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  .option push
  .option norvc

  la      t0, handler
  csrw    mtvec, t0
  li      s3, 0
  li      TESTNUM, 2
  csrrw   a0, 0x015, zero
  csrrw   a1, 0x015, zero
  li      t0, 5
  csrrw   a2, 0x015, t0
  csrrwi  a3, 0x015, 3
  csrrs   a4, 0x015, t0
  csrrc   a5, 0x015, t0
  # read-only forms trap (illegal instruction); the handler skips them
  csrrs   a0, 0x015, zero
  csrrc   a0, 0x015, zero
  csrrsi  a0, 0x015, 0
  csrrci  a0, 0x015, 0
  li      t1, 4
  bne     s3, t1, fail
  li      t1, 2
  bne     s4, t1, fail

  TEST_PASSFAIL

handler:
  addi    s3, s3, 1
  csrr    s4, mcause
  csrr    t5, mepc
  addi    t5, t5, 4
  csrw    mepc, t5
  mret

  .option pop

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA
RVTEST_DATA_END
