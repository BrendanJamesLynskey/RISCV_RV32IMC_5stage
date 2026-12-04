/*
 * csr_counters_exact.S — what a read of a counter returns, cycle by cycle, around events, writes, the 32-bit
 * boundary and mcountinhibit, and what the read-only forms of a CSR instruction do (nothing: csrr is CSRRS with rs1 = x0,
 * and a CSR instruction that does not write must not write: privileged spec, CSR instructions). The counters count
 * one cycle late in hardware (registered events, 32 + 32 bits with a pending carry, rtl/core/csr.v;
 * doc/performance_counters.md) and a read adds the pending event, so none of this may differ from a counter that counts
 * at once. Each result below is a difference of two reads, or a value read back from a counter just written, so it
 * does not depend on what ran before. A read takes nothing away from the counter: back-to-back reads of minstret
 * differ by 1, 2, ... (before the read-only forms stopped writing back they differed by 0, 0, ...).
 *
 * Core only (no lockstep): Spike counts one cycle per instruction, and a read of minstret in the core does not see the
 * instruction retiring from WB in that cycle (0 or 1 behind Spike, depending on a bubble), so only differences of
 * reads with no bubble between are exact. Case 15 and 16 are the read-only forms on writable CSRs.
 */

#include "riscv_test.h"
#include "test_macros.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  .option push
  .option norvc                   # keep each sequence's timing as written

  .macro OUT r
  sw      \r, 0(s0)
  addi    s0, s0, 4
  .endm

  # Each pass runs the whole sequence; the second one, with the instruction cache and the branch predictor warm,
  # is the one checked (the first only fills the cache and trains the predictor)
  li      s11, 2
10:
  la      s0, out
  # --- case 2: back-to-back reads of minstret, and spaced by five nops
  li      TESTNUM, 2
  csrr    a0, minstret
  csrr    a1, minstret
  csrr    a2, minstret
  nop
  nop
  nop
  nop
  nop
  csrr    a3, minstret
  sub     a1, a1, a0
  sub     a2, a2, a0
  sub     a3, a3, a0
  OUT     a1                        # first read to second
  OUT     a2                        # first read to third
  OUT     a3                        # first read to the one after five nops
  # --- case 3: cycle and its user alias, back to back, and mcycle with the same spacing
  li      TESTNUM, 3
  csrr    a0, mcycle
  csrr    a1, cycle
  csrr    a2, mcycle
  csrr    a3, instret
  csrr    a4, minstret
  sub     a1, a1, a0
  sub     a2, a2, a0
  sub     a4, a4, a3
  sltiu   a1, a1, 16                # cycle counts as mcycle does: a few cycles apart, whatever the cache did
  sltiu   a2, a2, 32
  OUT     a1
  OUT     a2
  OUT     a4                        # instret and minstret read in turn: the same counter
  # --- case 4: a write, then reads straight behind it
  li      TESTNUM, 4
  li      t0, 1000
  csrw    minstret, t0
  csrr    a0, minstret
  csrr    a1, minstret
  OUT     a0
  OUT     a1
  li      t0, 5000
  csrw    mcycle, t0
  csrr    a0, mcycle
  csrr    a1, mcycle
  csrr    a2, cycle
  sub     a1, a1, a0
  sub     a2, a2, a0
  li      t0, 5000
  sub     a0, a0, t0
  sltiu   a0, a0, 32                # read a few cycles after the write, not before
  sltiu   a1, a1, 16
  sltiu   a2, a2, 32
  OUT     a0
  OUT     a1
  OUT     a2
  # --- case 5: minstret across the 32-bit boundary, read straight on (low half, high half, low half ...)
  li      TESTNUM, 5
  csrw    minstreth, zero
  li      t0, -3
  csrw    minstret, t0
  csrr    s1, minstret
  csrr    s2, minstreth
  csrr    s3, minstret
  csrr    s4, minstreth
  csrr    s5, minstret
  csrr    s6, minstreth
  csrr    s7, minstret
  csrr    s8, minstreth
  csrr    s9, minstret
  csrr    s10, minstreth
  OUT     s1
  OUT     s2
  OUT     s3
  OUT     s4
  OUT     s5
  OUT     s6
  OUT     s7
  OUT     s8
  OUT     s9
  OUT     s10
  # --- case 6: mcycle across the boundary, the high half set first (the carry must reach it, once)
  li      TESTNUM, 6
  li      t0, 5
  csrw    mcycleh, t0
  li      t0, -20
  csrw    mcycle, t0
  .rept 12
  nop
  .endr
  csrr    a0, mcycleh               # 20 cycles after the write: not yet wrapped
  csrr    a1, mcycle
  .rept 16
  nop
  .endr
  csrr    a2, mcycleh               # wrapped
  csrr    a3, mcycle
  csrr    a4, mcycleh
  sub     a1, a1, a0
  OUT     a0
  OUT     a2
  OUT     a4
  sltiu   a3, a3, 64                # the low half restarted from zero
  OUT     a3
  # --- case 7: hpm counter 4 counts event 11 (retired conditional branches): the loop's three, read at once
  li      TESTNUM, 7
  li      t0, 11
  csrw    0x324, t0
  csrw    0xB04, zero
  csrw    0xB84, zero
  li      t0, 3
1: addi    t0, t0, -1
  bnez    t0, 1b
  csrr    t1, 0xB04
  csrr    t2, 0xB04
  nop
  csrr    t3, 0xC04                 # the user alias
  OUT     t1
  OUT     t2
  OUT     t3
  # --- case 8: an hpm counter across the boundary, four events carrying the low half over
  li      TESTNUM, 8
  csrw    0xB04, zero
  li      t0, 7
  csrw    0xB84, t0
  li      t0, -2
  csrw    0xB04, t0
  li      t0, 4
2: addi    t0, t0, -1
  bnez    t0, 2b
  nop
  nop
  csrr    a0, 0xB84
  csrr    a1, 0xB04
  csrr    a2, 0xB84
  OUT     a0
  OUT     a1
  OUT     a2
  # --- case 9: mcountinhibit: bit 4 stops counter 4 straight away and lets it count again straight away
  li      TESTNUM, 9
  csrw    0xB04, zero
  csrw    0xB84, zero
  li      t0, 2
3: addi    t0, t0, -1
  bnez    t0, 3b                    # two branches
  li      t1, 0x10
  csrw    0x320, t1                 # inhibit: the loop's last branch is the cycle before, and has counted
  li      t0, 5
4: addi    t0, t0, -1
  bnez    t0, 4b                    # five branches that must not count
  csrr    a0, 0xB04
  csrw    0x320, zero               # counting again
  li      t0, 3
5: addi    t0, t0, -1
  bnez    t0, 5b                    # three that must
  csrr    a1, 0xB04
  csrr    a2, 0xB04
  OUT     a0
  OUT     a1
  OUT     a2
  # --- case 10: minstret inhibited (bit 2): reads straight behind the write, then released
  li      TESTNUM, 10
  li      t0, 4
  csrw    0x320, t0
  csrr    a0, minstret
  nop
  nop
  csrr    a1, minstret
  csrw    0x320, zero
  csrr    a2, minstret
  csrr    a3, minstret
  sub     a1, a1, a0
  sub     a2, a2, a0
  sub     a3, a3, a0
  OUT     a1
  OUT     a2
  OUT     a3
  # --- case 11: mcycle inhibited (bit 0)
  li      TESTNUM, 11
  li      t0, 1
  csrw    0x320, t0
  csrr    a0, mcycle
  nop
  csrr    a1, mcycle
  csrw    0x320, zero
  csrr    a2, mcycle
  csrr    a3, mcycle
  sub     a1, a1, a0
  sub     a2, a2, a0
  sub     a3, a3, a0
  OUT     a1
  OUT     a2
  OUT     a3
  # --- case 12: reads of mcycle, back to back: a read takes no cycle away (it writes nothing back)
  li      TESTNUM, 12
  csrr    a0, mcycle
  csrr    a1, mcycle
  csrr    a2, mcycle
  csrr    a3, cycle
  csrr    a4, mcycle
  sub     a1, a1, a0
  sub     a2, a2, a0
  sub     a3, a3, a0
  sub     a4, a4, a0
  OUT     a1                        # one cycle per read, so the counter has moved by exactly the reads between
  OUT     a2
  OUT     a3
  OUT     a4
  # --- case 13: minstret, instret and an hpm counter (event 11, retired conditional branches), each read three times
  li      TESTNUM, 13
  csrw    0xB04, zero
  csrr    a0, instret
  csrr    a1, instret
  csrr    a2, instret
  csrr    a3, minstret
  sub     a1, a1, a0
  sub     a2, a2, a0
  sub     a3, a3, a0
  OUT     a1
  OUT     a2
  OUT     a3
  li      t0, 2
6: addi    t0, t0, -1
  bnez    t0, 6b                    # two branches
  csrr    a0, 0xB04
  csrr    a1, 0xB04                 # a read of the counter changes nothing: still two
  csrr    a2, 0xC04
  OUT     a0
  OUT     a1
  OUT     a2
  # --- case 14: the low half of minstret wraps on a read: the read does not stop the wrap, the high half is exact
  li      TESTNUM, 14
  csrw    minstreth, zero
  li      t0, -1
  csrw    minstret, t0
  csrr    a0, minstret              # reads all ones; it retires and the low half wraps in this cycle
  csrr    a1, minstret
  csrr    a2, minstreth
  csrr    a3, minstret
  OUT     a0
  OUT     a1
  OUT     a2
  OUT     a3
  # --- case 15: the read-only forms leave writable CSRs as they are, and the read value is the CSR's
  li      TESTNUM, 15
  li      t0, 0x1234
  csrw    mscratch, t0
  csrrs   a0, mscratch, x0
  csrrc   a1, mscratch, x0
  csrrsi  a2, mscratch, 0
  csrrci  a3, mscratch, 0
  csrr    a4, mscratch
  OUT     a0
  OUT     a1
  OUT     a2
  OUT     a3
  OUT     a4
  li      t0, 0x80
  csrw    mstatus, t0               # MPIE only: no interrupt can be taken
  csrrs   a0, mstatus, x0
  csrrc   a1, mstatus, x0
  csrrsi  a2, mstatus, 0
  csrrci  a3, mstatus, 0
  csrr    a4, mstatus
  OUT     a0
  OUT     a1
  OUT     a2
  OUT     a3
  OUT     a4
  csrw    mstatus, zero
  li      t0, 0x80
  csrw    mie, t0
  csrrs   a0, mie, x0
  csrrc   a1, mie, x0
  csrrsi  a2, mie, 0
  csrrci  a3, mie, 0
  csrr    a4, mie
  OUT     a0
  OUT     a1
  OUT     a2
  OUT     a3
  OUT     a4
  csrw    mie, zero
  li      t0, 0x2000
  csrw    mepc, t0
  csrrs   a0, mepc, x0
  csrrci  a1, mepc, 0
  csrr    a2, mepc
  OUT     a0
  OUT     a1
  OUT     a2
  # --- the read-only forms of read-only CSRs (and of the user aliases) are legal: no trap
  csrr    a0, mhartid
  csrr    a1, misa
  csrrsi  a2, cycle, 0
  csrrci  a3, instret, 0
  csrrs   a4, cycleh, x0
  OUT     a0
  OUT     a1
  sltiu   a2, a2, -1                # a value: not all ones
  sltiu   a4, a4, 100               # mcycleh: small
  OUT     a2
  OUT     a4
  # --- case 16: mcountinhibit: the read-only forms neither clear nor set a bit, and minstret stays stopped
  li      TESTNUM, 16
  li      t0, 4
  csrw    0x320, t0
  csrr    t1, 0x320
  csrrsi  t2, 0x320, 0
  csrrci  t3, 0x320, 0
  csrrs   t4, 0x320, x0
  csrr    a0, minstret
  csrrc   t5, 0x320, x0
  csrr    a1, minstret
  csrr    t6, 0x320
  csrw    0x320, zero
  sub     a1, a1, a0
  OUT     t1
  OUT     t2
  OUT     t3
  OUT     t4
  OUT     t5
  OUT     a1
  OUT     t6
  # mhpmevent 4 (event 11): a read of it leaves it, and the counter keeps counting the branches
  li      t0, 11
  csrw    0x324, t0
  csrw    0xB04, zero
  csrrs   a0, 0x324, x0
  csrrsi  a1, 0x324, 0
  li      t0, 3
7: addi    t0, t0, -1
  bnez    t0, 7b
  csrr    a2, 0xB04
  csrr    a3, 0x324
  OUT     a0
  OUT     a1
  OUT     a2
  OUT     a3
  addi    s11, s11, -1
  bnez    s11, 10b

  # --- the results, as stored above
  la      s0, out
  li      TESTNUM, 2
  lw      t0, 0(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  lw      t0, 4(s0)
  li      t1, 0x2
  bne     t0, t1, fail
  lw      t0, 8(s0)
  li      t1, 0x8
  bne     t0, t1, fail
  li      TESTNUM, 3
  lw      t0, 12(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  lw      t0, 16(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  lw      t0, 20(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  li      TESTNUM, 4
  lw      t0, 24(s0)
  li      t1, 0x3e8
  bne     t0, t1, fail
  lw      t0, 28(s0)
  li      t1, 0x3e9
  bne     t0, t1, fail
  lw      t0, 32(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  lw      t0, 36(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  lw      t0, 40(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  li      TESTNUM, 5
  lw      t0, 44(s0)
  li      t1, 0xfffffffd
  bne     t0, t1, fail
  lw      t0, 48(s0)
  li      t1, 0x0
  bne     t0, t1, fail
  lw      t0, 52(s0)
  li      t1, 0xffffffff
  bne     t0, t1, fail
  lw      t0, 56(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  lw      t0, 60(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  lw      t0, 64(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  lw      t0, 68(s0)
  li      t1, 0x3
  bne     t0, t1, fail
  lw      t0, 72(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  lw      t0, 76(s0)
  li      t1, 0x5
  bne     t0, t1, fail
  lw      t0, 80(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  li      TESTNUM, 6
  lw      t0, 84(s0)
  li      t1, 0x5
  bne     t0, t1, fail
  lw      t0, 88(s0)
  li      t1, 0x6
  bne     t0, t1, fail
  lw      t0, 92(s0)
  li      t1, 0x6
  bne     t0, t1, fail
  lw      t0, 96(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  li      TESTNUM, 7
  lw      t0, 100(s0)
  li      t1, 0x3
  bne     t0, t1, fail
  lw      t0, 104(s0)
  li      t1, 0x3
  bne     t0, t1, fail
  lw      t0, 108(s0)
  li      t1, 0x3
  bne     t0, t1, fail
  li      TESTNUM, 8
  lw      t0, 112(s0)
  li      t1, 0x8
  bne     t0, t1, fail
  lw      t0, 116(s0)
  li      t1, 0x2
  bne     t0, t1, fail
  lw      t0, 120(s0)
  li      t1, 0x8
  bne     t0, t1, fail
  li      TESTNUM, 9
  lw      t0, 124(s0)
  li      t1, 0x2
  bne     t0, t1, fail
  lw      t0, 128(s0)
  li      t1, 0x5
  bne     t0, t1, fail
  lw      t0, 132(s0)
  li      t1, 0x5
  bne     t0, t1, fail
  li      TESTNUM, 10
  lw      t0, 136(s0)
  li      t1, 0x0
  bne     t0, t1, fail
  lw      t0, 140(s0)
  li      t1, 0x0
  bne     t0, t1, fail
  lw      t0, 144(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  li      TESTNUM, 11
  lw      t0, 148(s0)
  li      t1, 0x0
  bne     t0, t1, fail
  lw      t0, 152(s0)
  li      t1, 0x0
  bne     t0, t1, fail
  lw      t0, 156(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  li      TESTNUM, 12
  lw      t0, 160(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  lw      t0, 164(s0)
  li      t1, 0x2
  bne     t0, t1, fail
  lw      t0, 168(s0)
  li      t1, 0x3
  bne     t0, t1, fail
  lw      t0, 172(s0)
  li      t1, 0x4
  bne     t0, t1, fail
  li      TESTNUM, 13
  lw      t0, 176(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  lw      t0, 180(s0)
  li      t1, 0x2
  bne     t0, t1, fail
  lw      t0, 184(s0)
  li      t1, 0x3
  bne     t0, t1, fail
  lw      t0, 188(s0)
  li      t1, 0x2
  bne     t0, t1, fail
  lw      t0, 192(s0)
  li      t1, 0x2
  bne     t0, t1, fail
  lw      t0, 196(s0)
  li      t1, 0x2
  bne     t0, t1, fail
  li      TESTNUM, 14
  lw      t0, 200(s0)
  li      t1, 0xffffffff
  bne     t0, t1, fail
  lw      t0, 204(s0)
  li      t1, 0x0
  bne     t0, t1, fail
  lw      t0, 208(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  lw      t0, 212(s0)
  li      t1, 0x2
  bne     t0, t1, fail
  li      TESTNUM, 15
  lw      t0, 216(s0)
  li      t1, 0x1234
  bne     t0, t1, fail
  lw      t0, 220(s0)
  li      t1, 0x1234
  bne     t0, t1, fail
  lw      t0, 224(s0)
  li      t1, 0x1234
  bne     t0, t1, fail
  lw      t0, 228(s0)
  li      t1, 0x1234
  bne     t0, t1, fail
  lw      t0, 232(s0)
  li      t1, 0x1234
  bne     t0, t1, fail
  lw      t0, 236(s0)
  li      t1, 0x1880
  bne     t0, t1, fail
  lw      t0, 240(s0)
  li      t1, 0x1880
  bne     t0, t1, fail
  lw      t0, 244(s0)
  li      t1, 0x1880
  bne     t0, t1, fail
  lw      t0, 248(s0)
  li      t1, 0x1880
  bne     t0, t1, fail
  lw      t0, 252(s0)
  li      t1, 0x1880
  bne     t0, t1, fail
  lw      t0, 256(s0)
  li      t1, 0x80
  bne     t0, t1, fail
  lw      t0, 260(s0)
  li      t1, 0x80
  bne     t0, t1, fail
  lw      t0, 264(s0)
  li      t1, 0x80
  bne     t0, t1, fail
  lw      t0, 268(s0)
  li      t1, 0x80
  bne     t0, t1, fail
  lw      t0, 272(s0)
  li      t1, 0x80
  bne     t0, t1, fail
  lw      t0, 276(s0)
  li      t1, 0x2000
  bne     t0, t1, fail
  lw      t0, 280(s0)
  li      t1, 0x2000
  bne     t0, t1, fail
  lw      t0, 284(s0)
  li      t1, 0x2000
  bne     t0, t1, fail
  lw      t0, 288(s0)
  li      t1, 0x0
  bne     t0, t1, fail
  lw      t0, 292(s0)
  li      t1, 0x40001107
  bne     t0, t1, fail
  lw      t0, 296(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  lw      t0, 300(s0)
  li      t1, 0x1
  bne     t0, t1, fail
  li      TESTNUM, 16
  lw      t0, 304(s0)
  li      t1, 0x4
  bne     t0, t1, fail
  lw      t0, 308(s0)
  li      t1, 0x4
  bne     t0, t1, fail
  lw      t0, 312(s0)
  li      t1, 0x4
  bne     t0, t1, fail
  lw      t0, 316(s0)
  li      t1, 0x4
  bne     t0, t1, fail
  lw      t0, 320(s0)
  li      t1, 0x4
  bne     t0, t1, fail
  lw      t0, 324(s0)
  li      t1, 0x0
  bne     t0, t1, fail
  lw      t0, 328(s0)
  li      t1, 0x4
  bne     t0, t1, fail
  lw      t0, 332(s0)
  li      t1, 0xb
  bne     t0, t1, fail
  lw      t0, 336(s0)
  li      t1, 0xb
  bne     t0, t1, fail
  lw      t0, 340(s0)
  li      t1, 0x3
  bne     t0, t1, fail
  lw      t0, 344(s0)
  li      t1, 0xb
  bne     t0, t1, fail

  .option pop

  TEST_PASSFAIL

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA
out: .space 512
RVTEST_DATA_END
