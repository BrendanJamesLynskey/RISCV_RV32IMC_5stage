/* secboot_app_board.S — the application of the board demo (fpga/secboot/build_board.sh): proves it ran by lighting
   LEDs 0..7 (0x00FF), showing 600d on the display (GPIO bits 31:16) and printing a line on the UART. It then pads
   to APP_LEN bytes with a fixed pattern, so the image the ROM measures has a realistic size. Built without C. */
  .section .text.init
  .globl _start
_start:
  li      t0, 0x20000000          /* GPIO: out at +0, direction at +8 */
  li      t1, -1
  sw      t1, 8(t0)               /* all pins are outputs */
  li      t1, 0x600d00ff
  sw      t1, 0(t0)               /* LEDs 0x00FF, display 600d */
  li      t0, 0x20000410          /* running-demo code on the 7-segment display: "d6" (doc/board_bringup.md) */
  li      t1, 0x6436
  sw      t1, 0(t0)
  li      t0, 0x20000100          /* UART: tx at +0, status at +8 (bit 0 = busy) */
  la      t2, msg
1:
  lbu     t3, 0(t2)
  beqz    t3, 3f
2:
  lw      t4, 8(t0)
  andi    t4, t4, 1
  bnez    t4, 2b
  sw      t3, 0(t0)
  addi    t2, t2, 1
  j       1b
3:
  j       3b
msg:
  .asciz  "secboot app: running\r\nDONE\r\n"
  .balign 4
app_code_end:
  .fill   (APP_LEN - (app_code_end - _start)) / 4, 4, 0x9e3779b9     /* filler, never executed */
