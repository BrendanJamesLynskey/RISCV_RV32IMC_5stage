OUTPUT_ARCH("riscv")
ENTRY(_start)
SECTIONS { . = 0x80004000; .text.init : { *(.text.init) } }
