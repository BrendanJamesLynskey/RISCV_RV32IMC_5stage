/*
 * ras_calls.S — calls and returns that the return-address stack (RAS) and the BTB predict, checked in
 * lockstep with Spike: whatever the predictor guesses, every call and return must land where the ISA says.
 *
 * The RAS is speculative: a call fetched on a wrong path pushes, a return pops, and a redirect (mispredict,
 * trap, MRET, FENCE.I) must put back the committed stack (rtl/core/branch_predictor.v). Cases:
 *   2  a chain of ten distinct functions, deeper than the stack (4 entries by default), four times
 *   3  recursion twenty deep
 *   4  an ECALL and an EBREAK inside a call chain; the handler makes calls of its own, and MRET lands on a
 *      return (a return right after MRET)
 *   5  a full stack and then mispredicts at the deepest level: a branch whose wrong path holds a call and a
 *      return the BTB knows, and an indirect jump whose target changes each time
 *   6  compressed jumps: c.jal, c.jr, c.jalr, c.j, some of them straddling a word boundary
 *   7  the hint table's other rows: x5 as the link register, a coroutine swap (jalr ra, 0(t0): pop then
 *      push), jalr ra, 0(ra) (push only) and jalr x0 through a non-link register (no stack action)
 * The ISA result is the same with any predictor; the cycle counts are not checked here (ras_events.S does).
 */

#include "riscv_test.h"
#include "test_macros.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  la      sp, stack_top

  # Case 2: f1 calls f2 ... calls f10; each adds its number times the depth weight; four times round
  li      TESTNUM, 2
  li      s1, 0
  li      s2, 4
1:
  call    f1
  addi    s2, s2, -1
  bnez    s2, 1b
  li      t1, 4 * (1 + 2 + 3 + 4 + 5 + 6 + 7 + 8 + 9 + 10) * 2
  bne     s1, t1, fail

  # Case 3: sum(20) by recursion, twice (the second time the BTB knows every jump)
  li      TESTNUM, 3
  li      a0, 20
  call    rsum
  li      t1, 210
  bne     a0, t1, fail
  li      a0, 20
  call    rsum
  bne     a0, t1, fail

  # Case 4: exceptions inside calls; the handler counts them in s3 and calls h_helper (s4)
  li      TESTNUM, 4
  la      t0, handler
  csrw    mtvec, t0
  li      s1, 0
  li      s3, 0
  li      s4, 0
  li      s2, 3
2:
  call    e1
  addi    s2, s2, -1
  bnez    s2, 2b
  li      t1, 6                   # one ECALL and one EBREAK per pass
  bne     s3, t1, fail
  bne     s4, t1, fail
  li      t1, 3 * (100 + 200 + 400 + 7)
  bne     s1, t1, fail
  la      t0, trap_vector
  csrw    mtvec, t0

  # Case 5: fill the stack (d1 .. d6), then mispredict at the deepest level
  li      TESTNUM, 5
  li      s1, 0
  li      s2, 6
3:
  andi    a2, s2, 1               # alternates: the branch in d6 mispredicts every time
  call    d1
  addi    s2, s2, -1
  bnez    s2, 3b
  li      t1, 6 * (1 + 2 + 3 + 4 + 5) + 3 * 40 + 3 * 50 + (60 + 61 + 62 + 60 + 61 + 62)
  bne     s1, t1, fail

  # Case 6: compressed jumps
  li      TESTNUM, 6
  li      s1, 0
  li      s2, 5
4:
  call    cmain
  addi    s2, s2, -1
  bnez    s2, 4b
  li      t1, 5 * (1 + 2 + 4 + 8 + 16)
  bne     s1, t1, fail

  # Case 7: the hint table's other rows
  li      TESTNUM, 7
  li      s1, 0
  li      s2, 4
5:
  call    hints
  addi    s2, s2, -1
  bnez    s2, 5b
  li      t1, 4 * (1 + 2 + 4 + 8 + 16 + 32 + 64)
  bne     s1, t1, fail

  TEST_PASSFAIL

# ---- case 2: ten functions, each saves ra, adds 2n, calls the next ----------------------------------------
#define LINK(cur, n, next)            \
cur:                                  \
  addi    sp, sp, -16;                \
  sw      ra, 12(sp);                 \
  addi    s1, s1, 2 * n;              \
  call    next;                       \
  lw      ra, 12(sp);                 \
  addi    sp, sp, 16;                 \
  ret
  LINK(f1, 1, f2)
  LINK(f2, 2, f3)
  LINK(f3, 3, f4)
  LINK(f4, 4, f5)
  LINK(f5, 5, f6)
  LINK(f6, 6, f7)
  LINK(f7, 7, f8)
  LINK(f8, 8, f9)
  LINK(f9, 9, f10)
f10:
  addi    s1, s1, 20
  ret

# ---- case 3: a0 = a0 + rsum(a0 - 1), rsum(0) = 0 ----------------------------------------------------------
rsum:
  beqz    a0, 1f
  addi    sp, sp, -16
  sw      ra, 12(sp)
  sw      a0, 8(sp)
  addi    a0, a0, -1
  call    rsum
  lw      t0, 8(sp)
  add     a0, a0, t0
  lw      ra, 12(sp)
  addi    sp, sp, 16
1:
  ret

# ---- case 4: e1 -> e2 (ECALL) -> e3 (EBREAK, then MRET lands on its ret) -------------------------------------
e1:
  addi    sp, sp, -16
  sw      ra, 12(sp)
  addi    s1, s1, 100
  call    e2
  addi    s1, s1, 7
  lw      ra, 12(sp)
  addi    sp, sp, 16
  ret
e2:
  addi    sp, sp, -16
  sw      ra, 12(sp)
  ecall
  addi    s1, s1, 200
  call    e3
  lw      ra, 12(sp)
  addi    sp, sp, 16
  ret
  .option push
  .option norvc
e3:
  addi    s1, s1, 400
  ebreak                          # 32-bit: the handler steps mepc by 4
  ret                             # MRET returns here
  .option pop

  .align  2
handler:
  csrr    t5, mcause
  li      t6, 11                  # ECALL from M-mode
  beq     t5, t6, 1f
  li      t6, 3                   # EBREAK
  bne     t5, t6, fail
1:
  addi    s3, s3, 1
  mv      s5, ra                  # the handler makes a call of its own
  call    h_helper
  mv      ra, s5
  csrr    t5, mepc
  addi    t5, t5, 4
  csrw    mepc, t5
  mret
h_helper:
  addi    s4, s4, 1
  ret

# ---- case 5: d1 .. d5 nest (ten-deep would also do); d6 mispredicts -------------------------------------------
#define DLINK(cur, n, next)           \
cur:                                  \
  addi    sp, sp, -16;                \
  sw      ra, 12(sp);                 \
  addi    s1, s1, n;                  \
  call    next;                       \
  lw      ra, 12(sp);                 \
  addi    sp, sp, 16;                 \
  ret
  DLINK(d1, 1, d2)
  DLINK(d2, 2, d3)
  DLINK(d3, 3, d4)
  DLINK(d4, 4, d5)
  DLINK(d5, 5, d6)
d6:
  addi    sp, sp, -16
  sw      ra, 12(sp)
  bnez    a2, 1f                  # taken on alternate passes: the 2-bit counter is wrong on most of them
  call    wp_call                 # the not-taken path: a call ...
  j       2f
1:
  call    wp_ret                  # ... and the taken one: a call to a function that is just a return
2:
  # an indirect jump through a table of three targets, chosen by the pass number mod 3
  li      t0, 3
  remu    t1, s2, t0
  slli    t1, t1, 2
  la      t0, jtab
  add     t0, t0, t1
  lw      t0, 0(t0)
  jr      t0                      # jalr x0, 0(t0): no stack action; the BTB's last target is often wrong
jt0:
  addi    s1, s1, 60
  j       3f
jt1:
  addi    s1, s1, 61
  j       3f
jt2:
  addi    s1, s1, 62
3:
  lw      ra, 12(sp)
  addi    sp, sp, 16
  ret
wp_call:
  addi    s1, s1, 40
  ret
wp_ret:
  addi    s1, s1, 50
  ret

# ---- case 6: compressed jumps ---------------------------------------------------------------------------------
  .option push
  .option rvc
cmain:
  addi    sp, sp, -16
  sw      ra, 12(sp)
  c.jal   c1                      # c.jal: jal ra (push)
  c.nop
  la      t0, c2
  c.jalr  t0                      # jalr ra, 0(t0): push
  c.j     1f                      # c.j: jal x0, no stack action
  c.nop
1:
  .balign 4
  c.nop
  jal     ra, c3                  # 32-bit jal at pc[1] = 1: straddles a word boundary
  c.nop
  la      t0, c4
  c.jalr  t0
  c.jal   c5
  lw      ra, 12(sp)
  addi    sp, sp, 16
  c.jr    ra                      # jalr x0, 0(ra): pop
c1:
  addi    s1, s1, 1
  c.jr    ra
c2:
  addi    s1, s1, 2
  c.jr    ra
  c.nop
c3:
  addi    s1, s1, 4
  ret
c4:
  c.addi  s1, 8
  c.jr    ra
c5:
  addi    s1, s1, 16
  c.jr    ra
  .option pop

# ---- case 7: x5 as link; a coroutine swap; jalr ra, 0(ra) ----------------------------------------------------------
hints:
  addi    sp, sp, -16
  sw      ra, 12(sp)
  jal     t0, x5f                 # rd = x5: push
  addi    s1, s1, 2               # x5f returns here with jr t0 (rs1 = x5, rd = x0: pop)
  jal     t0, co                  # push; co swaps back here with jalr ra, 0(t0)
  addi    s1, s1, 8               # ... arrives here (pop, then push of co's continuation into ra)
  jalr    t0, 0(ra)               # rd = x5, rs1 = x1: pop, then push; back into co
  addi    s1, s1, 32              # co ends with jr t0 (pop) and lands here
  la      ra, self
  jalr    ra, 0(ra)               # rd = rs1 = x1: push only
  addi    s1, s1, 64
  lw      ra, 12(sp)
  addi    sp, sp, 16
  ret
x5f:
  addi    s1, s1, 1
  jr      t0
co:
  addi    s1, s1, 4
  jalr    ra, 0(t0)               # rd = x1, rs1 = x5: pop then push
  addi    s1, s1, 16
  jr      t0
self:
  jr      ra                      # rd = x0, rs1 = x1: pop; back after the jalr ra, 0(ra)

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA
  .align  2
jtab:
  .word   jt0, jt1, jt2
  .align  4
stack:
  .skip   1024
stack_top:
RVTEST_DATA_END
