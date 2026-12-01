/*
 * btb_alias_div.S — a divide that the predictor takes for a taken branch must still complete.
 *
 * Found by the board soak (doc/board_soak.md): a program ran over a BTB entry and a counter that an earlier
 * program had trained at the same address, so the fetch stage predicted "taken" for a divide. The core treats a
 * taken prediction on a non-branch as a mispredict and flushes, and the same flush abandoned the divide itself
 * (the divider's kill input is the flush that clears the instruction behind it). The divide never finished; its
 * destination kept the old value and the next instructions ran on.
 *
 * Here the site holds a taken branch and is run until the predictor says taken. Its first word is then
 * overwritten with each of the four divide forms in turn (FENCE.I after each), and the result must be right.
 */

#include "riscv_test.h"
#include "test_macros.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  .option push
  .option norvc                   # every instruction 32-bit: the site and the patches are word aligned

  # Case 2: train the site: a taken branch, eight times
  li      TESTNUM, 2
  li      s0, 8
1:
  jal     ra, site
  addi    s0, s0, -1
  bnez    s0, 1b

  li      a1, 100
  li      a2, 7

  # Cases 3-6: patch in div, divu, rem, remu; a0 starts at a value that no result equals
  li      TESTNUM, 3
  la      t0, alt_div
  jal     ra, patch_run
  li      t1, 14
  bne     a0, t1, fail

  li      TESTNUM, 4
  la      t0, alt_divu
  jal     ra, patch_run
  li      t1, 14
  bne     a0, t1, fail

  li      TESTNUM, 5
  la      t0, alt_rem
  jal     ra, patch_run
  li      t1, 2
  bne     a0, t1, fail

  li      TESTNUM, 6
  la      t0, alt_remu
  jal     ra, patch_run
  li      t1, 2
  bne     a0, t1, fail

  TEST_PASSFAIL


  # copy the instruction at t0 over the site, FENCE.I, run it; a0 is set to a marker first
patch_run:
  mv      s1, ra
  lw      t1, 0(t0)
  la      t2, site
  sw      t1, 0(t2)
  fence.i
  li      a0, 0x5a5a5a5a
  jal     ra, site
  jr      s1

site:
  beq     zero, zero, site_t        # taken: the predictor learns this address
  nop
site_t:
  ret

alt_div:  div  a0, a1, a2
alt_divu: divu a0, a1, a2
alt_rem:  rem  a0, a1, a2
alt_remu: remu a0, a1, a2

  .option pop

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA
RVTEST_DATA_END
