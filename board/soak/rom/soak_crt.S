/* soak_crt.S — start-up, trap dispatch, interrupt entry and the program's way back for the soak ROM.

   ROM_DONE is 0x8000_0004. A soak program ends with `j ROM_DONE` once its signature is in memory.

   Traps (mtvec = trap_dispatch). An exception belongs to the program: the dispatcher restores the one register it
   used and jumps to the program's own handler through exc_jump, a `j` that the loader patches at RUN (a jump needs
   no register, so the program sees its registers exactly as the trapping instruction left them). An interrupt (the
   timer) is the ROM's: every register is saved in the low-alias scratch (0x40C + 4*i), the C handler soak_irq
   runs on its own stack (top 0x7F0), and the registers, mepc, mcause and mtval are restored: the program cannot
   tell. mscratch and mstatus are never touched (mret restores MIE from MPIE). */
  .equ SAVE,   0x40C          /* register i is at SAVE + 4*i; x5 is at 0x400 */
  .equ CTX,    0x500
  .equ IRQ_SP, 0x7F0
  .equ ROM_SP, 0x80004000

  .option norvc                    /* ROM_DONE is exactly 0x8000_0004 and exc_jump is one 4-byte instruction (the loader patches it) */
  .section .vec, "ax", @progbits
  .globl reset
  .globl ROM_DONE
reset:       j reset_main          /* 0x8000_0000 */
ROM_DONE:    j done_entry          /* 0x8000_0004 */

  .section .dispatch, "ax", @progbits
  .align 2
  .globl trap_dispatch
trap_dispatch:
  sw   x5, 0x400(x0)
  csrr x5, mcause
  bltz x5, irq_entry
  lw   x5, 0x400(x0)
  .globl exc_jump
exc_jump:
  j    rom_fatal                    /* patched to `j <program handler>` while a program runs */
irq_entry:
  sw x1,  SAVE+4*1(x0)
  sw x2,  SAVE+4*2(x0)
  sw x3,  SAVE+4*3(x0)
  sw x4,  SAVE+4*4(x0)
  sw x6,  SAVE+4*6(x0)
  sw x7,  SAVE+4*7(x0)
  sw x8,  SAVE+4*8(x0)
  sw x9,  SAVE+4*9(x0)
  sw x10, SAVE+4*10(x0)
  sw x11, SAVE+4*11(x0)
  sw x12, SAVE+4*12(x0)
  sw x13, SAVE+4*13(x0)
  sw x14, SAVE+4*14(x0)
  sw x15, SAVE+4*15(x0)
  sw x16, SAVE+4*16(x0)
  sw x17, SAVE+4*17(x0)
  sw x18, SAVE+4*18(x0)
  sw x19, SAVE+4*19(x0)
  sw x20, SAVE+4*20(x0)
  sw x21, SAVE+4*21(x0)
  sw x22, SAVE+4*22(x0)
  sw x23, SAVE+4*23(x0)
  sw x24, SAVE+4*24(x0)
  sw x25, SAVE+4*25(x0)
  sw x26, SAVE+4*26(x0)
  sw x27, SAVE+4*27(x0)
  sw x28, SAVE+4*28(x0)
  sw x29, SAVE+4*29(x0)
  sw x30, SAVE+4*30(x0)
  sw x31, SAVE+4*31(x0)
  sw x5,  CTX+0x20(x0)              /* mcause (x5 still holds it) */
  csrr x6, mepc
  sw x6,  CTX+0x1C(x0)
  csrr x6, mtval
  sw x6,  CTX+0x24(x0)
  li sp, IRQ_SP
  call soak_irq
  bnez a0, hang_entry
  lw x6,  CTX+0x1C(x0)
  csrw mepc, x6
  lw x6,  CTX+0x20(x0)
  csrw mcause, x6
  lw x6,  CTX+0x24(x0)
  csrw mtval, x6
  lw x1,  SAVE+4*1(x0)
  lw x2,  SAVE+4*2(x0)
  lw x3,  SAVE+4*3(x0)
  lw x4,  SAVE+4*4(x0)
  lw x6,  SAVE+4*6(x0)
  lw x7,  SAVE+4*7(x0)
  lw x8,  SAVE+4*8(x0)
  lw x9,  SAVE+4*9(x0)
  lw x10, SAVE+4*10(x0)
  lw x11, SAVE+4*11(x0)
  lw x12, SAVE+4*12(x0)
  lw x13, SAVE+4*13(x0)
  lw x14, SAVE+4*14(x0)
  lw x15, SAVE+4*15(x0)
  lw x16, SAVE+4*16(x0)
  lw x17, SAVE+4*17(x0)
  lw x18, SAVE+4*18(x0)
  lw x19, SAVE+4*19(x0)
  lw x20, SAVE+4*20(x0)
  lw x21, SAVE+4*21(x0)
  lw x22, SAVE+4*22(x0)
  lw x23, SAVE+4*23(x0)
  lw x24, SAVE+4*24(x0)
  lw x25, SAVE+4*25(x0)
  lw x26, SAVE+4*26(x0)
  lw x27, SAVE+4*27(x0)
  lw x28, SAVE+4*28(x0)
  lw x29, SAVE+4*29(x0)
  lw x30, SAVE+4*30(x0)
  lw x31, SAVE+4*31(x0)
  lw x5,  0x400(x0)
  mret

  .option rvc
  .text
  .align 2
reset_main:
  li   sp, ROM_SP
  la   t0, trap_dispatch
  csrw mtvec, t0
  la   t0, __bss_start
  la   t1, __bss_end
1: bgeu t0, t1, 2f
  sw   zero, 0(t0)
  addi t0, t0, 4
  j    1b
2: call rom_main
3: j 3b

hang_entry:                          /* the watchdog fired: report, do not return to the program */
  li   sp, ROM_SP
  call soak_hang
4: j 4b

done_entry:                          /* the program's `j ROM_DONE` */
  li   sp, ROM_SP
  call soak_done
5: j 5b

rom_fatal:                           /* a trap in the ROM itself, or an exception with no program running */
  li   sp, ROM_SP
  call soak_fatal
6: j 6b

  .globl launch
launch:                              /* launch(entry): interrupts on, jump into the program */
  fence.i
  li   t0, 0x80
  csrw mie, t0                       /* MTIE only */
  csrsi mstatus, 8
  jr   a0

  .globl patch_exc
patch_exc:                           /* patch_exc(insn): write the `j` at exc_jump, then FENCE.I */
  la   t0, exc_jump
  sw   a0, 0(t0)
  fence.i
  ret

  .section .tohost, "aw", @progbits
  .align 6
  .globl tohost
tohost:   .dword 0
  .align 6
  .globl fromhost
fromhost: .dword 0
