/*
 * csrw_mret.S — a CSR write immediately followed by MRET.
 *
 * Found by a random stream (verif-random, seed 1). The CSR write happens in MEM; MRET
 * is in EX in the same cycle. The CSR file took the MRET branch of its priority chain and
 * dropped the write, so a trap handler that did "csrw mepc, x; mret" returned to the old
 * mepc and trapped again, forever. MRET must return to the value just written, and a
 * write to mstatus just before it must be seen by the MRET's own update.
 * Cases: 2 csrw mepc; mret   3 csrw mepc, one instruction between   4 csrw mstatus; mret
 */

#include "riscv_test.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  .option push
  .option norvc                   # keep each pair adjacent

  la      t0, handler2
  csrw    mtvec, t0
  li      TESTNUM, 2
  li      a0, 0
  ebreak                          # to handler2: csrw mepc, t1; mret
  li      a0, 1000                # skipped
cont2:
  li      t1, 7
  bne     a0, t1, fail
  la      t0, handler3
  csrw    mtvec, t0
  li      TESTNUM, 3
  li      a0, 0
  ebreak
  li      a0, 1000                # skipped
cont3:
  li      t1, 7
  bne     a0, t1, fail
  # Case 4: csrw mstatus (MPIE=1, MPP irrelevant); mret: MIE must come out 1
  la      t0, handler4
  csrw    mtvec, t0
  li      TESTNUM, 4
  ebreak
cont4:
  csrr    a1, mstatus
  andi    a1, a1, 8               # MIE
  beqz    a1, fail
  j       pass

  .align 2
handler2:
  la      t1, tgt2
  csrw    mepc, t1
  mret
tgt2:
  li      a0, 7
  j       cont2

  .align 2
handler3:
  la      t1, tgt3
  csrw    mepc, t1
  nop
  mret
tgt3:
  li      a0, 7
  j       cont3

  .align 2
handler4:
  la      t1, cont4
  csrw    mepc, t1
  li      t2, 0x1880              # MPIE = 1, MPP = M (Spike would return to U mode with MPP = 0)
  csrw    mstatus, t2
  mret

pass:
  RVTEST_PASS
fail:
  RVTEST_FAIL

  .option pop

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
RVTEST_DATA_END
