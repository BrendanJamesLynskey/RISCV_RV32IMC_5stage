/* secboot_crt.S — ROM start-up: stack, mtvec to the halt loop, then boot_main (never returns). */
  .section .text.init
  .globl _start
_start:
  la      sp, _stack_top
  la      t0, halt
  csrw    mtvec, t0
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
