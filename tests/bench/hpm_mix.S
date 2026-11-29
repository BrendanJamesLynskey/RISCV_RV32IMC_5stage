/*
 * hpm_mix.S — a program that meets every cause of a lost cycle, for hpm_check.py.
 *
 * Built with compressed instructions (32-bit ones straddle fetch words), it runs, with a marker after each
 * step: divides and remainders (mul/div busy), multiplies used at once, loads used at once, a CSR read used
 * at once, a loop of data-dependent branches (mispredicts), a sweep through memory larger than the D-cache
 * (D-cache misses, write waits), a call to cold code (I-cache misses), FENCE.I, and ECALL into a handler
 * that returns with MRET (trap and mret flushes). hpm_check.py then compares the core's own counters with
 * cpi_breakdown.py at every marker.
 */
  .section .text
  .globl main

  .macro MARK n
  slti    zero, zero, \n
  .endm

main:
  addi    sp, sp, -16
  sw      ra, 0(sp)
  la      t0, handler
  csrw    mtvec, t0
  MARK 0
  li      a0, 1000003
  li      a1, 7
  li      t2, 24
1: div     a2, a0, a1
  rem     a3, a0, a1
  add     a0, a0, a2
  addi    t2, t2, -1
  bnez    t2, 1b
  MARK 1
  li      t2, 24
2: mul     a2, a0, a1
  add     a3, a2, a0
  mulh    a4, a0, a1
  add     a3, a3, a4
  addi    t2, t2, -1
  bnez    t2, 2b
  MARK 2
  la      t0, buf
  li      t2, 24
3: lw      a2, 0(t0)
  add     a3, a2, a3
  csrr    a4, mscratch
  add     a3, a3, a4
  addi    t2, t2, -1
  bnez    t2, 3b
  MARK 3
  li      t2, 64
  li      a2, 0x5bd1
4: slli    a3, a2, 3
  xor     a2, a2, a3
  srli    a3, a2, 5
  xor     a2, a2, a3
  andi    a3, a2, 1
  beqz    a3, 5f
  addi    a4, a4, 1
5: addi    t2, t2, -1
  bnez    t2, 4b
  MARK 4
  la      t0, big
  li      t2, 600
6: lw      a2, 0(t0)
  sw      a2, 4(t0)
  addi    t0, t0, 32
  addi    t2, t2, -1
  bnez    t2, 6b
  MARK 5
  call    cold
  MARK 6
  fence.i
  nop
  nop
  MARK 7
  ecall
  nop
  ecall
  MARK 8
  lw      ra, 0(sp)
  addi    sp, sp, 16
  li      a0, 0
  ret

  .align 2
handler:
  csrr    t5, mepc
  addi    t5, t5, 4
  csrw    mepc, t5
  mret

  .align 8
cold:
  .rept 80
  addi    a5, a5, 1
  .endr
  ret

  .data
  .align 4
buf: .word 5, 6, 7, 8
  .bss
  .align 5
big: .space 20000
