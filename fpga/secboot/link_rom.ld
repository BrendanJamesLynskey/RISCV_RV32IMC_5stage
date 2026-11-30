/* ROM at the base of the SRAM (the board build maps it as boot RAM or ROM); the stack at the top of 64 KB. */
OUTPUT_ARCH("riscv")
ENTRY(_start)
SECTIONS
{
  . = 0x80000000;
  .text.init : { *(.text.init) }
  .text      : { *(.text .text.*) }
  .rodata    : { *(.rodata .rodata.* .srodata .srodata.*) }
  .crt_bss   : { *(.crt_bss) }
  . = ALIGN(0x40);
  .tohost    : { *(.tohost) }
  .data      : { *(.data .data.* .sdata .sdata.*) }
  . = ALIGN(4);
  __bss_start = .;
  .bss       : { *(.bss .bss.* .sbss .sbss.* COMMON) }
  . = ALIGN(4);
  __bss_end = .;
  _rom_end = .;
  _stack_top = 0x80010000;
  ASSERT(_rom_end <= 0x80004000, "the boot ROM must fit below the application at 0x80004000")
}
