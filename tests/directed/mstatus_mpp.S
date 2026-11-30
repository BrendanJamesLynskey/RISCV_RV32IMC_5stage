/*
 * mstatus_mpp.S — mstatus.MPP reads 0b11 on this machine-mode-only hart.
 *
 * Found by the V3 benches: MPP read 0. With M the only privilege mode implemented, MPP is
 * WARL and hardwired to M (0b11): it reads 0b11 after reset, after any write (including all
 * zeros), after a trap, and after MRET (MRET sets MPP to the least-privileged mode that is
 * supported, which is M). Spike must run with --priv=m to agree.
 * Cases: 2 reset value   3 csrw 0   4 csrw 0x88   5 csrs/csrc   6 after a trap   7 after mret
 */

#include "riscv_test.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  li      TESTNUM, 2
  csrr    a0, mstatus
  srli    a0, a0, 11
  andi    a0, a0, 3
  li      t1, 3
  bne     a0, t1, fail

  li      TESTNUM, 3
  csrw    mstatus, x0
  csrr    a0, mstatus
  li      t1, 0x1800
  bne     a0, t1, fail            # MIE = MPIE = 0, MPP = 3

  li      TESTNUM, 4
  li      t2, 0x88
  csrw    mstatus, t2
  csrr    a0, mstatus
  li      t1, 0x1888
  bne     a0, t1, fail

  li      TESTNUM, 5
  csrw    mstatus, x0
  li      t2, 0x1800
  csrc    mstatus, t2             # clearing MPP has no effect
  csrr    a0, mstatus
  bne     a0, t2, fail
  csrs    mstatus, 8
  csrr    a0, mstatus
  li      t1, 0x1808
  bne     a0, t1, fail
  csrc    mstatus, 8

  li      TESTNUM, 6
  la      t0, handler
  csrw    mtvec, t0
  ebreak
cont6:

  li      TESTNUM, 7
  la      t0, cont7
  csrw    mepc, t0
  csrw    mstatus, x0
  mret                            # MIE <- MPIE (0), MPIE <- 1, MPP stays M
cont7:
  csrr    a0, mstatus
  li      t1, 0x1880
  bne     a0, t1, fail
  j       pass

  .align 2
handler:
  la      t1, cont6
  csrw    mepc, t1
  csrr    a0, mstatus             # trap entry: MPIE <- MIE (0), MIE <- 0, MPP = M
  li      t2, 0x1800
  bne     a0, t2, fail
  mret

pass:
  RVTEST_PASS
fail:
  RVTEST_FAIL

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
RVTEST_DATA_END
