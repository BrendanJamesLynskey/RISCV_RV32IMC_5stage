/* Link script for the RTOS demo: 32 KB SRAM (the SoC's), code from 0x8000_0000 (the alias the tests use),
   the main stack in the top 1 KB (used only until the scheduler starts; the ISR has its own stack). */
OUTPUT_ARCH("riscv")
ENTRY(_start)

SECTIONS
{
  . = 0x80000000;
  .text.init : { *(.text.init) }
  .text      : { *(.text .text.*) }
  .rodata    : { *(.rodata .rodata.* .srodata .srodata.*) }
  . = ALIGN(64);
  .tohost    : { *(.tohost) }
  .data      : { *(.data .data.* .sdata .sdata.*) }
  . = ALIGN(16);
  _bss_start = .;
  .bss       : { *(.bss .bss.* .sbss .sbss.* COMMON) }
  . = ALIGN(16);
  _bss_end = .;
  _end = .;
  _stack_top = 0x80008000;
  ASSERT(_end <= 0x80007C00, "image + heap + stacks do not fit the 32 KB SRAM with a 1 KB main stack")
}
