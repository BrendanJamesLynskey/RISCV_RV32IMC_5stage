/* Link script for Embench on BRV32P: the benchmarks' layout (tests/bench/link.ld,
   code from 0x8000_0000) in 64 KB, the SRAM depth the benchmark testbench is
   built with; run_embench.sh reports which programs would also fit the SoC's
   default 32 KB. The stack is at the top, with at least 8 KB. */
OUTPUT_ARCH("riscv")
ENTRY(_start)

SECTIONS
{
  . = 0x80000000;
  .text.init : { *crt0.o(.text.init) }   /* only the start-up: statemate has a function init(), whose
                                          -ffunction-sections section is also called .text.init */
  .text      : { *(.text .text.*) }
  .rodata    : { *(.rodata .rodata.* .srodata .srodata.*) }
  .crt_bss   : { *(.crt_bss) }
  . = ALIGN(0x1000);
  .tohost    : { *(.tohost) }
  .data      : { *(.data .data.* .sdata .sdata.*) }
  . = ALIGN(4);
  __bss_start = .;
  .bss       : { *(.bss .bss.* .sbss .sbss.* COMMON) }
  . = ALIGN(4);
  __bss_end = .;
  _end = .;
  _stack_top = 0x80010000;
  ASSERT(DEFINED(tohost) ? _start == 0x80000000 : 1, "_start must be at the reset address")   /* not in the size build (dummy crt0, never run) */
  ASSERT(_end <= 0x8000E000, "benchmark leaves under 8 KB of stack in 64 KB")
}
