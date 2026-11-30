/* The same program at the same addresses, plus a stub in the ROM's place for Spike and the bare-core lockstep. */
OUTPUT_ARCH("riscv")
ENTRY(stub_reset)
SECTIONS
{
  . = 0x80000000;
  .stub      : { *(.stub) }
  . = ALIGN(0x1000);
  .tohost    : { *(.tohost) }
  . = 0x80004000;
  .text.init : { *(.text.init) }
  .text      : { *(.text .text.*) }
  . = ALIGN(16);
  .data      : { *(.data .data.*) }
  . = ALIGN(16);
  _end = .;
  ASSERT(_end <= 0x80020000, "soak program does not fit in the SRAM")
  ASSERT(SIZEOF(.stub) + SIZEOF(.tohost) < 0x3000, "stub too large")
}
