/* The KEM soak program: 0x8000_4000 up, signature in its own section at the front of .data, stack at the top of the SRAM. */
OUTPUT_ARCH("riscv")
ENTRY(_start)
SECTIONS
{
  . = 0x80004000;
  .text.init : { *(.text.init) }
  .text      : { *(.text .text.*) }
  .rodata    : { *(.rodata .rodata.* .srodata .srodata.*) }
  . = ALIGN(16);
  .sig       : { *(.sig) }
  .data      : { *(.data .data.* .sdata .sdata.*) }
  . = ALIGN(4);
  __bss_start = .;
  .bss       : { *(.bss .bss.* .sbss .sbss.* COMMON) }
  . = ALIGN(4);
  __bss_end = .;
  _end = .;
  _stack_top = 0x80020000;
  ASSERT(_end <= 0x8001C000, "the KEM program leaves under 16 KB of stack")
}
