/*
 * zkr_seed.S — the Zkr entropy source's `seed` CSR (0x015): the OPST states, consuming a read, and the
 * access rules. Core only (no lockstep): the polling loops run a different number of times on Spike.
 * Runs against the simulation noise model (rtl/periph/zkr_noise_model.v), not a real source.
 * Cases: 2 first read is BIST   3 BIST ends, ES16 appears, reserved bits are 0
 *        4 a read consumes ES16: the next read is WAIT   5 sixteen ES16 values are not all the same
 *        6 a write to seed is ignored   7 read-only accesses (CSRRS/CSRRC rs1=x0, CSRRSI/CSRRCI 0) trap
 *        8 a read with a write (CSRRS rs1!=x0, CSRRWI) does not trap
 */

#include "riscv_test.h"
#include "test_macros.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  .option push
  .option norvc

  # Case 2: straight after reset the source is in BIST (the first 1024 raw samples, thousands of cycles)
  li      TESTNUM, 2
  csrrw   a0, 0x015, zero
  srli    t1, a0, 30
  bnez    t1, fail                  # OPST 00 = BIST
  slli    t1, a0, 2
  bnez    t1, fail                  # no entropy bits outside ES16

  # Case 3: poll until ES16 (bounded), reading only with a write; every non-ES16 value has 0 entropy bits
  li      TESTNUM, 3
  li      t3, 200000
1:addi    t3, t3, -1
  beqz    t3, fail
  csrrw   a0, 0x015, zero
  srli    t1, a0, 30
  li      t2, 2
  beq     t1, t2, 2f                # ES16
  li      t2, 3
  beq     t1, t2, fail              # DEAD must not happen with a healthy source
  slli    t1, a0, 2
  bnez    t1, fail                  # BIST/WAIT: the whole value is just OPST
  j       1b
2:slli    t1, a0, 2                 # bits 29:16 are reserved zero
  srli    t1, t1, 18
  bnez    t1, fail

  # Case 4: the ES16 value was consumed: the very next read is WAIT (01), with no entropy bits
  li      TESTNUM, 4
  csrrw   a1, 0x015, zero
  li      t1, 0x40000000
  bne     a1, t1, fail

  # Case 5: collect sixteen ES16 values; they are not all equal (the model is a biased coin, not a constant)
  li      TESTNUM, 5
  li      s0, 16
  li      s1, 0                     # OR of (value xor first)
  mv      s2, a0                    # first ES16 value (case 3)
3:li      t3, 200000
4:addi    t3, t3, -1
  beqz    t3, fail
  csrrw   a0, 0x015, zero
  srli    t1, a0, 30
  li      t2, 2
  bne     t1, t2, 4b
  xor     t1, a0, s2
  or      s1, s1, t1
  addi    s0, s0, -1
  bnez    s0, 3b
  beqz    s1, fail

  # Case 6: a write value is ignored (the source state does not depend on it)
  li      TESTNUM, 6
  li      t0, -1
  csrrw   a0, 0x015, t0
  srli    t1, a0, 30
  li      t2, 3
  beq     t1, t2, fail              # still not DEAD

  # Case 7: read-only accesses trap as illegal instruction; rd is not written
  la      t0, handler
  csrw    mtvec, t0
  li      s3, 0                     # traps taken
  li      TESTNUM, 7
  li      a0, 0x1234
  csrrs   a0, 0x015, zero
  bne     s3, zero, 5f
  j       fail
5:li      t1, 1
  bne     s3, t1, fail
  li      t1, 0x1234
  bne     a0, t1, fail              # rd unchanged
  csrrc   a0, 0x015, zero
  csrrsi  a0, 0x015, 0
  csrrci  a0, 0x015, 0
  li      t1, 4
  bne     s3, t1, fail
  li      t1, 0x1234
  bne     a0, t1, fail
  csrrs   zero, 0x015, zero         # rd = x0 does not make it a write: still read-only, traps
  li      t1, 5
  bne     s3, t1, fail
  li      t1, 2
  bne     s4, t1, fail              # mcause was illegal instruction (2)

  # Case 8: accesses that write do not trap
  li      TESTNUM, 8
  li      t0, 1
  csrrs   a0, 0x015, t0
  csrrc   a0, 0x015, t0
  csrrwi  a0, 0x015, 0
  csrrsi  a0, 0x015, 1
  csrrci  a0, 0x015, 1
  li      t1, 5
  bne     s3, t1, fail              # no new trap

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
