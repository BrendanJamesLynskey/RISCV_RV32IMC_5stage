/* Link script of a soak program: the SRAM past the ROM, 0x8000_4000 up. The signature region is rnd_buf (64 words)
   followed by the register save area (32 words), contiguous in .data. ROM_DONE (0x8000_0004) comes from --defsym. */
OUTPUT_ARCH("riscv")
ENTRY(_start)
SECTIONS
{
  . = 0x80004000;
  .text.init : { *(.text.init) }
  .text      : { *(.text .text.*) }
  . = ALIGN(16);
  .data      : { *(.data .data.*) }
  . = ALIGN(16);
  _end = .;
  ASSERT(_end <= 0x80020000, "soak program does not fit in the SRAM")
}
