/* secboot_app.S — the application the ROM measures: reports success to the simulation, then pads to APP_LEN bytes
   with a fixed pattern so the image has a realistic size. APP_TOHOST is the ROM's tohost address. */
  .section .text.init
  .globl _start
_start:
  li      t0, APP_TOHOST
  li      a0, 1
  sw      a0, 0(t0)
1:
  j       1b
  .balign 4
  .fill   (APP_LEN - 20) / 4, 4, 0x9e3779b9     /* filler, never executed (built without C: the code is 20 bytes) */
