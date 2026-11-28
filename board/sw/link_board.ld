/* Link script for the board programs: code from 0x8000_0000 (the SRAM aliases every non-peripheral
   address), 128 KB SRAM as the board build, and the stack at the top. */
OUTPUT_ARCH("riscv")
ENTRY(_start)

SECTIONS
{
  . = 0x80000000;
  .text.init : { *(.text.init) }
  .text      : { *(.text .text.*) }
  .rodata    : { *(.rodata .rodata.* .srodata .srodata.*) }
  . = ALIGN(0x1000);
  .tohost    : { *(.tohost) }
  .data      : { *(.data .data.* .sdata .sdata.*) }
  .bss       : { *(.bss .bss.* .sbss .sbss.* COMMON) }
  _end = .;
  _stack_top = 0x80020000;
  ASSERT(_end <= 0x8001C000, "benchmark leaves under 16 KB of stack")
}
