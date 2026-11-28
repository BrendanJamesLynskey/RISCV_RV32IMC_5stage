/*
 * freertos_risc_v_chip_specific_extensions.h — BRV32P: the chip-specific part of the FreeRTOS RISC-V port.
 *
 * - portasmHAS_MTIME is 0: the BRV32P timer is not a CLINT. The port then sends every interrupt to
 *   freertos_risc_v_application_interrupt_handler (rtos/port/port_brv32p.c), which services the tick
 *   (timer, cause 7) and the UART receive interrupt (external, cause 11).
 * - The Xbrvdsp state is part of a task's context (configBRV32P_SAVE_DSP, default 1):
 *     acc (40 bits)         acc.rdl, acc.rdx         restored by acc.set, acc.seth
 *     ar0..ar3 address      ar.rd                    ar.set
 *     ar0..ar3 stride       ar.rds                   ar.cfg
 *     ar0..ar3 bit-rev mode ar.rdm (packed, 1 word)  ar.mode
 *     lc, lp_start          lp.rd, lp.rds            lp.set, lp.sets
 *   13 words, padded to 14 (the port wants an even number). The layout is the port's: word 0 is the
 *   return address (mepc), words 1..14 the extra registers, then mstatus. Encodings: doc/dsp_extension.md.
 *   The save and the restore run with interrupts off (inside the trap), so no instruction of another
 *   context can change the state between the read and the write.
 */
#ifndef __FREERTOS_RISC_V_EXTENSIONS_H__
#define __FREERTOS_RISC_V_EXTENSIONS_H__

#ifndef configBRV32P_SAVE_DSP
  #define configBRV32P_SAVE_DSP            1
#endif

#define portasmHAS_SIFIVE_CLINT           0
#define portasmHAS_MTIME                  0

#if configBRV32P_SAVE_DSP

#define portasmADDITIONAL_CONTEXT_SIZE    14

.macro portasmSAVE_ADDITIONAL_REGISTERS
    addi sp, sp, -( portasmADDITIONAL_CONTEXT_SIZE * portWORD_SIZE )
    .insn r CUSTOM_0, 3, 0, t0, x0, x0          /* acc.rdl t0 */
    .insn r CUSTOM_0, 3, 1, t1, x0, x0          /* acc.rdx t1 */
    sw t0, 1 * portWORD_SIZE( sp )
    sw t1, 2 * portWORD_SIZE( sp )
    .insn i CUSTOM_1, 3, t0, x0, 0              /* ar.rd t0, ar0 */
    .insn i CUSTOM_1, 3, t1, x0, 1
    .insn i CUSTOM_1, 3, t2, x0, 2
    .insn i CUSTOM_1, 3, t3, x0, 3
    sw t0, 3 * portWORD_SIZE( sp )
    sw t1, 4 * portWORD_SIZE( sp )
    sw t2, 5 * portWORD_SIZE( sp )
    sw t3, 6 * portWORD_SIZE( sp )
    .insn i CUSTOM_1, 3, t0, x0, 4              /* ar.rds t0, ar0 (stride) */
    .insn i CUSTOM_1, 3, t1, x0, 5
    .insn i CUSTOM_1, 3, t2, x0, 6
    .insn i CUSTOM_1, 3, t3, x0, 7
    sw t0, 7 * portWORD_SIZE( sp )
    sw t1, 8 * portWORD_SIZE( sp )
    sw t2, 9 * portWORD_SIZE( sp )
    sw t3, 10 * portWORD_SIZE( sp )
    .insn i CUSTOM_1, 3, t0, x0, 12             /* ar.rdm t0, ar0 (bit-reversed mode) */
    .insn i CUSTOM_1, 3, t1, x0, 13
    .insn i CUSTOM_1, 3, t2, x0, 14
    .insn i CUSTOM_1, 3, t3, x0, 15
    slli t1, t1, 1
    slli t2, t2, 2
    slli t3, t3, 3
    or t0, t0, t1
    or t2, t2, t3
    or t0, t0, t2
    sw t0, 11 * portWORD_SIZE( sp )
    .insn i CUSTOM_1, 3, t0, x0, 8             /* lp.rd t0 (lc) */
    .insn i CUSTOM_1, 3, t1, x0, 9             /* lp.rds t1 (lp_start) */
    sw t0, 12 * portWORD_SIZE( sp )
    sw t1, 13 * portWORD_SIZE( sp )
.endm

.macro portasmRESTORE_ADDITIONAL_REGISTERS
    lw t0, 1 * portWORD_SIZE( sp )
    lw t1, 2 * portWORD_SIZE( sp )
    .insn r CUSTOM_0, 0, 4, x0, t0, x0          /* acc.set t0 */
    .insn r CUSTOM_0, 0, 5, x0, t1, x0          /* acc.seth t1 */
    lw t0, 3 * portWORD_SIZE( sp )
    lw t1, 4 * portWORD_SIZE( sp )
    lw t2, 5 * portWORD_SIZE( sp )
    lw t3, 6 * portWORD_SIZE( sp )
    .insn r CUSTOM_1, 0, 0, x0, t0, x0          /* ar.set ar0, t0 */
    .insn r CUSTOM_1, 0, 0, x1, t1, x0
    .insn r CUSTOM_1, 0, 0, x2, t2, x0
    .insn r CUSTOM_1, 0, 0, x3, t3, x0
    lw t0, 7 * portWORD_SIZE( sp )
    lw t1, 8 * portWORD_SIZE( sp )
    lw t2, 9 * portWORD_SIZE( sp )
    lw t3, 10 * portWORD_SIZE( sp )
    .insn r CUSTOM_1, 0, 1, x0, t0, x0          /* ar.cfg ar0, t0 */
    .insn r CUSTOM_1, 0, 1, x1, t1, x0
    .insn r CUSTOM_1, 0, 1, x2, t2, x0
    .insn r CUSTOM_1, 0, 1, x3, t3, x0
    lw t0, 11 * portWORD_SIZE( sp )
    andi t1, t0, 1
    srli t0, t0, 1
    andi t2, t0, 1
    srli t0, t0, 1
    andi t3, t0, 1
    srli t0, t0, 1
    andi t4, t0, 1
    .insn r CUSTOM_1, 0, 3, x0, t1, x0          /* ar.mode ar0, t1 */
    .insn r CUSTOM_1, 0, 3, x1, t2, x0
    .insn r CUSTOM_1, 0, 3, x2, t3, x0
    .insn r CUSTOM_1, 0, 3, x3, t4, x0
    lw t0, 12 * portWORD_SIZE( sp )
    lw t1, 13 * portWORD_SIZE( sp )
    .insn r CUSTOM_1, 0, 2, x1, t1, x0          /* lp.sets t1 (lp_start) */
    .insn r CUSTOM_1, 0, 2, x0, t0, x0          /* lp.set t0 (lc) */
    addi sp, sp, ( portasmADDITIONAL_CONTEXT_SIZE * portWORD_SIZE )
.endm

#else /* no DSP state in the context */

#define portasmADDITIONAL_CONTEXT_SIZE    0
.macro portasmSAVE_ADDITIONAL_REGISTERS
.endm
.macro portasmRESTORE_ADDITIONAL_REGISTERS
.endm

#endif

#endif /* __FREERTOS_RISC_V_EXTENSIONS_H__ */
