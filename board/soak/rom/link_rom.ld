/* Link script of the soak ROM (board/soak/rom): the first 16 KB of the SRAM image, 0x8000_0000 to 0x8000_3FFF.
   0x000-0x3FF  the jump table (reset, ROM_DONE) and the trap dispatch
   0x400-0x7FF  the interrupt handler's scratch, reached ONLY through the low alias 0x400.. (x0-relative, no register
                needed); never touched through 0x8000_04xx, so the write-through D-cache sees one name for each word
   0x800-       code and data; the stack grows down from 0x8000_4000 */
OUTPUT_ARCH("riscv")
ENTRY(reset)
SECTIONS
{
  . = 0x80000000;
  .vec       : { *(.vec) }
  . = 0x80000100;
  .dispatch  : { *(.dispatch) }
  . = 0x80000800;
  __rom_text_start = .;
  .text      : { *(.text .text.*) }
  .rodata    : { *(.rodata .rodata.* .srodata .srodata.*) }
  . = ALIGN(4);
  __rom_text_end = .;
  .data      : { *(.data .data.* .sdata .sdata.*) }
  . = ALIGN(4);
  __bss_start = .;
  .bss       : { *(.bss .bss.* .sbss .sbss.* COMMON) }
  . = ALIGN(4);
  __bss_end = .;
  _rom_end = .;
  ASSERT(_rom_end <= 0x80003000, "the soak ROM must leave 4 KB of stack below 0x8000_4000")
}
