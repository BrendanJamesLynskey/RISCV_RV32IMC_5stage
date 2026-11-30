/* secboot_crt.S — ROM start-up: stack, mtvec to the halt loop, clear .bss (__bss_start..__bss_end), then boot_main (never returns). */
  .section .text.init
  .globl _start
_start:
  la      sp, _stack_top
  la      t0, halt
  csrw    mtvec, t0
  la      t0, __bss_start
  la      t1, __bss_end
0:
  bgeu    t0, t1, 1f
  sw      zero, 0(t0)
  addi    t0, t0, 4
  j       0b
1:
  call    boot_main
halt:
  j       halt

  .section .tohost, "aw", @progbits
  .align  6
  .globl  tohost
tohost:   .dword 0
  .align  6
  .globl  fromhost
fromhost: .dword 0
