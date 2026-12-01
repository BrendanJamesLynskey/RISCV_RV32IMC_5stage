/*
 * crt_zero.S (copy of tests/bench/crt.S with every register cleared first, so that a callee-saved register that the
 * compiler saves before it has ever been written holds zero in the RTL as it does in Spike: lockstep needs it) — start-up for the benchmarks: set the stack, call main, and report
 * through tohost as the ISA tests do (main returns 0: pass, n: fail case n).
 * Any trap reports case 1337.
 *
 * .bss is cleared before main (the SRAM image holds only text and data, so RAM is not zero-filled
 * as it is under Spike) between __bss_start and __bss_end from the linker script. The clearing code
 * sits in its own section .crt_bss, linked after .rodata, so every address of the program (main,
 * its loops, its data) is the same as without it and the cycles measured between marks do not move;
 * only the start-up before main takes longer. _start calls it exactly where it called main: it
 * clears, then tail-calls main, which returns to the code after the call.
 */
  .section .text.init
  .globl _start
_start:
  .irp r, 1,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
  mv      x\r, zero
  .endr
  la      sp, _stack_top
  la      t0, trap
  csrw    mtvec, t0
  call    crt_bss_main
  beqz    a0, 1f
  slli    a0, a0, 1
  ori     a0, a0, 1
  j       2f
1:
  li      a0, 1
2:
  la      t0, tohost
  sw      a0, 0(t0)
3:
  j       3b

  .section .crt_bss, "ax", @progbits
  .align  2
crt_bss_main:
  la      t0, __bss_start
  la      t1, __bss_end
0:
  bgeu    t0, t1, 5f
  sw      zero, 0(t0)
  addi    t0, t0, 4
  j       0b
5:
  tail    main

  .section .text.init
  .align  2
trap:
  li      a0, (1337 << 1) | 1
  la      t0, tohost
  sw      a0, 0(t0)
4:
  j       4b

  .section .tohost, "aw", @progbits
  .align  6
  .globl  tohost
tohost:   .dword 0
  .align  6
  .globl  fromhost
fromhost: .dword 0
