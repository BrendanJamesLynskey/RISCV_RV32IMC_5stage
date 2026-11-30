/*
 * rvc_reserved.S — reserved compressed encodings trap; compressed HINTs are legal no-ops.
 *
 * Found by the V3 RV32C bench: the expander turned 1,632 reserved encodings into a nop or a
 * defined instruction instead of raising illegal instruction. Spike traps on them. Here each
 * reserved encoding must enter the handler with mcause 2; each HINT must not.
 *   reserved: c.srli/c.srai/c.slli with shamt[5] = 1 (NSE on RV32), c.lwsp with rd = x0,
 *             c.lui with nzimm = 0 (rd != x2), c.addi16sp with nzimm = 0, c.jr with rs1 = x0
 *   HINT:     c.addi/c.li/c.lui/c.slli/c.mv/c.add with rd = x0 (and imm != 0), c.addi, c.slli,
 *             c.srli and c.srai with shamt 0 / imm 0 and rd != x0
 * mtval is not read here: this core reports 0 for an illegal instruction, Spike reports the
 * encoding, and the lockstep compare must see the same register writes on both.
 */

#include "riscv_test.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  la      t0, handler
  csrw    mtvec, t0
  li      s2, 0                   # traps taken

.macro RESERVED n, enc
  li      TESTNUM, \n
  addi    s3, s2, 1
  .hword  \enc
  bne     s2, s3, fail            # the handler must have run exactly once
.endm

.macro HINT n, enc
  li      TESTNUM, \n
  mv      s3, s2
  .hword  \enc
  bne     s2, s3, fail            # no trap
.endm

  RESERVED  2, 0x9001             # c.srli x8, 32
  RESERVED  3, 0x9401             # c.srai x8, 32
  RESERVED  4, 0x1282             # c.slli x5, 32
  RESERVED  5, 0x1002             # c.slli x0, 32
  RESERVED  7, 0x4002             # c.lwsp x0, 0(sp)
  RESERVED  8, 0x6181             # c.lui x3, 0
  RESERVED  9, 0x6001             # c.lui x0, 0
  RESERVED 10, 0x6101             # c.addi16sp 0
  RESERVED 11, 0x8002             # c.jr x0
  HINT     20, 0x0001             # c.nop
  HINT     21, 0x0005             # c.addi x0, 1
  HINT     22, 0x4005             # c.li x0, 1
  HINT     23, 0x6005             # c.lui x0, 1
  HINT     24, 0x0006             # c.slli x0, 1
  HINT     25, 0x802E             # c.mv x0, x11
  HINT     26, 0x902E             # c.add x0, x11
  HINT     27, 0x0281             # c.addi x5, 0
  HINT     28, 0x0282             # c.slli x5, 0
  HINT     29, 0x8001             # c.srli x8, 0
  HINT     30, 0x8401             # c.srai x8, 0
  j       pass

  .align 2
handler:
  csrr    t0, mcause
  li      t1, 2
  bne     t0, t1, fail            # only illegal instruction is expected
  csrr    t0, mepc
  addi    t0, t0, 2               # a reserved encoding is 16 bits
  csrw    mepc, t0
  addi    s2, s2, 1
  mret

pass:
  RVTEST_PASS
fail:
  RVTEST_FAIL

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
RVTEST_DATA_END
