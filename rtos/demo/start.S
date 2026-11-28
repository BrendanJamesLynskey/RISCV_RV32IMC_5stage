/*
 * start.S — reset: stack, FreeRTOS trap vector, clear .bss, main. The image is loaded with its .data in
 * place, so only .bss needs clearing (the SRAM starts as NOPs in the RTL).
 */
  .section .text.init
  .globl _start
_start:
  la      sp, _stack_top
  la      t0, freertos_risc_v_trap_handler
  csrw    mtvec, t0
  la      t0, _bss_start
  la      t1, _bss_end
1:
  bgeu    t0, t1, 2f
  sw      zero, 0(t0)
  addi    t0, t0, 4
  j       1b
2:
  call    main
3:
  j       3b

  .section .tohost, "aw", @progbits
  .align  6
  .globl  tohost
tohost:   .dword 0
  .align  6
  .globl  fromhost
fromhost: .dword 0
