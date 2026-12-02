/* Link script for CoreMark on BRV32P: the benchmarks' layout (code from
   0x8000_0000, tests/bench/link.ld) in the SoC's default 32 KB SRAM, with
   the stack at the top. CoreMark's 2 KB data block is on the stack
   (MEM_METHOD MEM_STACK). tohost is 64-byte aligned, not page-aligned as in
   the kernel benchmarks, so that the -O3 -funroll-loops build (24 KB of
   code) still leaves over 4 KB of stack. */
OUTPUT_ARCH("riscv")
ENTRY(_start)

SECTIONS
{
  . = 0x80000000;
  .text.init : { *(.text.init) }
  .text      : { *(.text .text.*) }
  .rodata    : { *(.rodata .rodata.* .srodata .srodata.*) }
  .crt_bss   : { *(.crt_bss) }
  . = ALIGN(64);
  .tohost    : { *(.tohost) }
  .data      : { *(.data .data.* .sdata .sdata.*) }
  . = ALIGN(4);
  __bss_start = .;
  .bss       : { *(.bss .bss.* .sbss .sbss.* COMMON) }
  . = ALIGN(4);
  __bss_end = .;
  _end = .;
  _stack_top = 0x80008000;
  ASSERT(_end <= 0x80007000, "CoreMark leaves under 4 KB of stack in 32 KB")
}
