/* secboot_crt.S — ROM start-up: stack, mtvec to the halt loop, clear .bss (__bss_start..__bss_end), then boot_main
   (never returns). The clearing code is in its own section .crt_bss, linked after .rodata, so the ROM's other addresses
   (and the cycles between the marks) are those of the ROM without it. */
  .section .text.init
  .globl _start
_start:
  la      sp, _stack_top
  la      t0, halt
  csrw    mtvec, t0
  call    crt_bss_main
halt:
  j       halt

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
  tail    boot_main

  .section .tohost, "aw", @progbits
  .align  6
  .globl  tohost
tohost:   .dword 0
  .align  6
  .globl  fromhost
fromhost: .dword 0
