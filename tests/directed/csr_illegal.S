/*
 * csr_illegal.S — WFI, unimplemented CSRs and read-only CSR writes.
 *
 * WFI (rd = rs1 = 0) retires as a NOP and falls through; the privileged spec allows that (it is a hint).
 * An access to a CSR address this core does not implement is an illegal instruction (mcause 2): no
 * CSR access, rd unchanged. A write to a read-only CSR (address bits [11:10] = 0b11) is illegal too.
 * CSRRS/CSRRC with rs1 = x0 and CSRRSI/CSRRCI with a zero immediate do not write, so they are legal on
 * a read-only CSR. mtval is not read here: this core reports 0 for an illegal instruction, Spike reports
 * the instruction bits (the same difference as in directed/rvc_reserved).
 * Spike's WFI stalls until an interrupt is pending in mip & mie (its timer is always pending), so mie.MTIE is set
 * around the WFI; the core, which retires WFI as a NOP, is unaffected.
 * The user aliases hpmcounter3..16 (0xC03...) are read here only through the machine-mode counters: Spike with
 * --priv=m traps on the aliases, the core reads them (see doc/specification.md). The unimplemented addresses are ones Spike (--priv=m, Zicntr) does not implement either.
 * Cases: 2 wfi   3 read of an unimplemented CSR   4 write of one   5 write to a read-only CSR
 *        6 reads of read-only CSRs   7 implemented CSRs unchanged   8 a trapped access leaves state alone
 */

#include "riscv_test.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  .option norvc                    # one trap = one 4-byte instruction: the handler adds 4 to mepc

  la      t0, handler
  csrw    mtvec, t0
  li      s3, 0                    # traps taken
  li      s5, 0

  # Case 2: WFI executes and falls through, with no trap and no register effect
  li      TESTNUM, 2
  li      a0, 0x1234
  li      t0, 0x80                 # MTIE set, mstatus.MIE clear: Spike's WFI waits for mip & mie != 0 and
  csrw    mie, t0                  # then resumes with no trap; here no interrupt is pending or taken
  wfi
  wfi
  csrw    mie, zero
  bne     s3, zero, fail
  li      t1, 0x1234
  bne     a0, t1, fail
  csrr    t2, mstatus              # still working after WFI
  li      t1, 0x1800
  bne     t2, t1, fail

  # Case 3: a read of an unimplemented CSR traps; rd is not written
  li      TESTNUM, 3
  li      a0, 0x5555
  csrr    a0, 0x7C1                # custom, unallocated
  li      t1, 1
  bne     s3, t1, fail
  csrr    a0, 0x100                # sstatus: no S-mode
  csrrs   a0, 0x800, zero
  csrrc   a0, 0x5A0, zero
  csrrsi  a0, 0x123, 0
  csrr    a0, 0xFFF
  li      t1, 6
  bne     s3, t1, fail
  li      t1, 0x5555
  bne     a0, t1, fail             # rd unchanged by every one of them
  bne     s5, zero, fail           # mcause was 2 each time

  # Case 4: a write of an unimplemented CSR traps and writes nothing
  li      TESTNUM, 4
  li      t0, 7
  csrw    0x7C1, t0
  csrrw   a1, 0x800, t0
  csrs    0x5A0, t0
  csrrwi  a1, 0x123, 5
  csrrci  zero, 0x100, 1
  li      t1, 11
  bne     s3, t1, fail
  bne     s5, zero, fail

  # Case 5: a write to a read-only CSR traps
  li      TESTNUM, 5
  li      t0, 1
  csrw    mhartid, t0              # 0xF14
  csrrw   a1, cycle, zero          # 0xC00: CSRRW always writes, even with rs1 = x0
  csrrs   a1, instret, t0          # 0xC02
  csrrc   a1, cycleh, t0           # 0xC80
  csrrwi  zero, instreth, 0        # 0xC82
  csrrsi  zero, hpmcounter3, 1     # 0xC03
  li      t1, 17
  bne     s3, t1, fail
  bne     s5, zero, fail

  # Case 6: reads (no write) of read-only CSRs do not trap
  li      TESTNUM, 6
  csrr    a0, mhartid
  bne     a0, zero, fail
  csrr    a0, cycle
  csrrs   a0, instret, zero
  csrrc   a0, cycleh, zero
  csrrsi  a0, instreth, 0
  csrr    a0, 0xF11                # mvendorid, marchid, mimpid: readable; the value is not compared (the core reads 0,
  csrr    a0, 0xF12                # Spike reports its own marchid)
  csrr    a0, 0xF13
  csrr    a0, 0xF15                # mconfigptr: read-only zero
  bne     a0, zero, fail
  li      t1, 17
  bne     s3, t1, fail

  # Case 7: implemented CSRs work as before
  li      TESTNUM, 7
  li      t0, 0xA5A5A5A5
  csrw    mscratch, t0
  csrr    a0, mscratch
  bne     a0, t0, fail
  csrrci  a0, mscratch, 5
  li      t1, 0xA5A5A5A0
  csrr    a0, mscratch
  bne     a0, t1, fail
  csrr    a0, misa
  li      t1, 0x40001107
  bne     a0, t1, fail
  csrr    a0, mstatush             # 0x310
  bne     a0, zero, fail
  csrw    mstatush, t0             # ignored
  csrr    a0, mstatush
  bne     a0, zero, fail
  li      t0, 0x8
  csrw    mie, t0
  csrr    a0, mie
  bne     a0, t0, fail
  csrw    mie, zero
  csrw    mcycle, zero             # the machine counters are writable
  csrr    a0, mcycle
  li      t1, 100
  bgeu    a0, t1, fail
  csrw    minstret, zero
  csrr    a0, minstret
  bgeu    a0, t1, fail
  csrr    a0, mhpmcounter4         # reading a performance counter and its event select
  csrr    a0, mhpmcounter16h       # 0xB90
  csrr    a0, 0x330                # mhpmevent16 (its reset value differs from Spike's, so it is not compared)
  csrw    0x323, zero              # mhpmevent3
  csrr    a0, 0x323
  bne     a0, zero, fail
  csrwi   mcountinhibit, 0
  csrr    a0, mcountinhibit
  bne     a0, zero, fail
  li      t1, 17
  bne     s3, t1, fail

  # Case 8: a trapped access does not change the state behind a nearby implemented CSR
  li      TESTNUM, 8
  li      t0, 0x1111
  csrw    mscratch, t0
  li      t2, 0x2222
  csrrw   a0, 0x7C1, t2
  csrr    a0, mscratch
  bne     a0, t0, fail
  li      t2, 0x3333
  csrw    0xF14, t2                # trap: mhartid is read-only
  csrr    a0, mhartid
  bne     a0, zero, fail
  li      t1, 19
  bne     s3, t1, fail
  bne     s5, zero, fail
  j       pass

  .align 2
handler:
  csrr    s6, mcause
  addi    s6, s6, -2
  or      s5, s5, s6               # nonzero if any trap was not an illegal instruction
  addi    s3, s3, 1
  csrr    s6, mepc
  addi    s6, s6, 4
  csrw    mepc, s6
  mret

pass:
  RVTEST_PASS
fail:
  RVTEST_FAIL

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
RVTEST_DATA_END
