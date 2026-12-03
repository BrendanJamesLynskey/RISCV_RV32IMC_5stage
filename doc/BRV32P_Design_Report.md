# BRV32P Design Report

**5-Stage Pipelined RV32IMC RISC-V SoC**

> **Note.** This is the original design report, kept for history. The current description of the design is the Design Specification, [doc/formal/BRV32P-DS.md](formal/BRV32P-DS.md). The core has since gained the A extension, the Zk scalar-crypto and Xbrvdsp extensions, a two-stage fetch and more. Where this report gave facts that the RTL does not bear out (cache geometry, predictor sizes, the mispredict penalty, an I-cache flush CSR, the peripheral registers, where RVC is expanded), they have been corrected in place; the RTL is authoritative.

---

## 1. Overview

BRV32P is a synthesisable, in-order, 5-stage pipelined RISC-V microcontroller targeting FPGA and ASIC flows. It implements the RV32IMC ISA (Base Integer + Multiply/Divide + Compressed) and is written in Verilog-2001 for broad toolchain compatibility, including Icarus Verilog and Verilator.

The SoC integrates the processor core with 2-way set-associative instruction and data caches, an AXI4-Lite bus fabric, 32 KB SRAM, and a small peripheral set (GPIO, UART, Timer).

---

## 2. Instruction Set

| Extension | Instructions |
|---|---|
| RV32I | Integer ALU, loads/stores, branches, jumps, `FENCE`, `ECALL`, `EBREAK` |
| RV32M | `MUL`, `MULH`, `MULHU`, `MULHSU`, `DIV`, `DIVU`, `REM`, `REMU` |
| RV32C | All standard 16-bit compressed encodings, expanded to 32-bit in the second fetch stage (IF2) |

Machine-mode CSRs implemented: `mstatus`, `misa`, `mie`, `mip`, `mtvec`, `mscratch`, `mepc`, `mcause`, `mtval`, `mhartid`, `mcycle`, `minstret` (with their high halves and user aliases), `mcountinhibit`, the `mhpmcounter`/`mhpmevent` registers and the Zkr `seed`. `mvendorid`, `marchid`, `mimpid` and `mconfigptr` read 0 and `mstatush` reads 0 with writes ignored. An access to any other CSR address raises illegal instruction (mcause 2), and so does a write to a read-only CSR (address bits [11:10] = `0b11`); the decoder makes both decisions, from the address in the instruction. `WFI` retires as a no-op.

---

## 3. Pipeline Micro-architecture

### 3.1 Stage Overview

```
 ┌──────────────────────────────────────────────────────────────┐
 │  IF        ID        EX        MEM       WB                  │
 │                                                              │
 │  PC+4     Decode    ALU       Cache     Regfile write        │
 │  BTB hit  RegRead   Mul/Div   SRAM      CSR update           │
 │  I-cache  CSR dec   Branch    Periph                         │
 │           Haz det   Fwd mux                                  │
 └──────────────────────────────────────────────────────────────┘
```

### 3.2 Instruction Fetch (IF)

- The PC register is updated each cycle. Normal flow: PC ← PC + 4 (or PC + 2 for a compressed instruction).
- The BTB is checked in parallel with the I-cache lookup. On a BTB hit and a predicted-taken condition, the next PC is taken from the BTB target field.
- I-cache miss: pipeline stalls for the AXI4-Lite fetch latency; the IF/ID register is held.

### 3.3 Instruction Decode (ID)

- 16-bit compressed instructions are detected by checking bits [1:0]. The `compressed_decoder` module expands them to their 32-bit equivalents in the fetch stage (IF2), so the main `decoder` in ID only sees 32-bit instructions.
- The main decoder produces a full set of control signals: ALU operation, source operand selects, memory width, write-back enable, and CSR operation.
- The hazard unit checks for RAW hazards against in-flight instructions and generates stall and flush signals.
- The register file is read at the end of ID (write-then-read in the same cycle via internal bypassing).

### 3.4 Execute (EX)

- Two forwarding muxes sit at the ALU inputs. They select between the register file output, the EX/MEM pipeline register (forward from immediately preceding instruction), and the MEM/WB pipeline register (forward from two instructions back).
- For load-use hazards, a one-cycle bubble is inserted by the hazard unit; the forwarding mux then selects the loaded value from MEM/WB.
- Divides run in the iterative `muldiv` unit (a 32-step restoring divider); the pipeline stalls (holding the EX/MEM register) until the result is valid. Multiplies are computed in MEM by one 33x33 signed multiplier.
- Branch conditions are evaluated in EX. Mispredictions cost 3 bubbles: the younger instructions in the front end are flushed.

**Branch predictor detail:** The BHT holds 256 entries indexed by the halfword address (PC[8:1]). Each entry is a 2-bit saturating counter (00=strongly not-taken … 11=strongly taken). The BTB holds 64 entries holding {valid, tag, target}. Both structures are updated at the end of the EX stage.

### 3.5 Memory (MEM)

- D-cache access (load or store) happens in this stage.
- **Policy:** write-through, write-allocate. Stores write to both the cache and the backing SRAM via AXI; a store miss first fills the line.
- Peripheral accesses are routed through the AXI peripheral bridge; they stall the pipeline until the AXI handshake completes.

### 3.6 Write-Back (WB)

- The selected result (ALU, load data, or CSR read) is written to the register file.
- `mcycle` and `minstret` are incremented here, conditioned on `minstret` not being the target of a CSR write in the same cycle.

---

## 4. Hazard Unit

```
Signal          Source          Action
─────────────   ─────────────   ─────────────────────────────────────
fwd_a_sel       EX/MEM, MEM/WB  Mux select for ALU operand A
fwd_b_sel       EX/MEM, MEM/WB  Mux select for ALU operand B
stall_if        Load-use        Hold PC and IF/ID for 1 cycle
stall_id        Load-use        Hold ID/EX for 1 cycle; insert bubble
flush_if        Branch mispr.   Invalidate IF/ID register
flush_id        Branch mispr.   Invalidate ID/EX register
```

Forwarding priority: EX/MEM result takes priority over MEM/WB result (covers back-to-back ALU chains with no stall).

---

## 5. Cache Organisation

Both caches share the same organisation apart from their size (`rtl/pkg/brv32p_cache.vh`; the I-cache default
became 8 KB on 2 Dec 2026, chosen from Embench IoT and CoreMark in `doc/cache_sweeps.md`):

| Parameter | Value |
|---|---|
| Capacity | I-cache 8 KB, D-cache 2 KB |
| Associativity | 2-way set-associative |
| Line size | 16 bytes (4 words) |
| Sets | I-cache 256, D-cache 64 |
| Replacement | LRU (1-bit pseudo-LRU per set) |
| Write policy (D-cache) | Write-through, write-allocate |

Cache tags include a valid bit. There is no dirty bit in the I-cache. The D-cache does not implement a dirty bit because it is write-through; every store updates SRAM. Addresses in the peripheral window (bits [31:28] = `0x2`) bypass the D-cache: each load is one bus read and each store goes straight to the write buffer, so register reads are never stale and a line fill never reads a register with side effects.

**Coherence note:** There is no hardware coherence between I-cache and D-cache. Self-modifying code must execute `FENCE.I`, which invalidates the I-cache and refetches the next instruction. There is no I-cache flush CSR.

---

## 6. AXI4-Lite Interconnect

The bus fabric is a single arbiter that serves one master at a time, with two masters and two slaves.

```
            Master 0       Master 1
            (I-cache)      (D-cache / Periph)
                │               │
         ┌──────▼───────────────▼──────┐
         │     AXI4-Lite Interconnect  │
         │     (arbiter)      │
         └──────────────┬──────────────┘
                        │
              ┌─────────┴──────────┐
          Slave 0              Slave 1
          (SRAM)               (Periph bridge)
```

- Address decoding is combinatorial; slaves are selected based on the upper address bits (see memory map).
- The arbiter uses fixed priority: Master 1 (D-cache) has priority over Master 0 (I-cache) to avoid store-to-load forwarding stalls through the cache.
- Transactions are single-beat (no burst support). The `AWVALID`/`WVALID` handshakes are asserted together; `ARVALID` is asserted for a single cycle.

---

## 7. Peripheral Register Map

### GPIO (`0x2000_0000`)

| Offset | Register | Description |
|---|---|---|
| `0x00` | `GPIO_OUT` | Output values (read back as written) |
| `0x04` | `GPIO_IN` | Pin values, synchronised (read-only) |
| `0x08` | `GPIO_DIR` | Direction: 1 = output, 0 = input (per bit) |
| `0x0C` | `GPIO_IE` | Rising-edge interrupt enable (per bit) |
| `0x10` | `GPIO_STAT` | Interrupt status (write 1 to clear) |

### UART (`0x2000_0100`)

| Offset | Register | Description |
|---|---|---|
| `0x00` | `UART_TX` | Write: transmit a byte (reads as 0) |
| `0x04` | `UART_RX` | Read: the received byte |
| `0x08` | `UART_STATUS` | Bit 0: TX busy. Bit 1: RX valid. Bit 2: RX overrun |
| `0x0C` | `UART_CLK_DIV` | Bit period minus 1, in clock cycles (resets to the `CLK_DIV_RESET` parameter, 867 for 115200 baud at 100 MHz); writable |

### Timer (`0x2000_0200`)

| Offset | Register | Description |
|---|---|---|
| `0x00` | `TIMER_CTRL` | Bit 0: enable. Bit 1: auto-reload |
| `0x04` | `TIMER_PRESCALE` | Prescaler |
| `0x08` | `TIMER_CMP` | Compare value (resets to `0xFFFF_FFFF`) |
| `0x0C` | `TIMER_CNT` | Counter value (writable) |
| `0x10` | `TIMER_STAT` | Match flag, bit 0; it is the interrupt line (write 1 to clear) |

---

## 8. CSR Reference

| Address | Name | Description |
|---|---|---|
| `0x300` | `mstatus` | Machine status (MIE, MPIE, MPP) |
| `0x301` | `misa` | ISA description |
| `0x304` | `mie` | Machine interrupt enable |
| `0x305` | `mtvec` | Trap vector base address |
| `0x340` | `mscratch` | Scratch |
| `0x341` | `mepc` | Exception program counter |
| `0x342` | `mcause` | Trap cause |
| `0x343` | `mtval` | Trap value |
| `0x344` | `mip` | Machine interrupt pending (read-only) |
| `0xB00` | `mcycle` | Cycle counter (lower 32 bits) |
| `0xB02` | `minstret` | Retired instruction counter (lower 32 bits) |
| `0xB80`, `0xB82` | `mcycleh`, `minstreth` | High halves of the counters |
| `0xC00` to `0xC82` | `cycle`, `instret`, `cycleh`, `instreth` | User aliases of the counters |
| `0x320` | `mcountinhibit` | Counter inhibit |
| `0xF14` | `mhartid` | Hart ID (0) |
| `0x015` | `seed` | Zkr entropy source |

---

## 9. Verification

### Testbench (`tb/tb_brv32p_soc.v`)

The Verilog testbench loads `firmware.hex` (a directed program generated by `firmware/gen_firmware.py`) into the
SRAM at time zero. It then waits for architectural results in the register file, CSRs, GPIO pins and the UART
line, which an 8N1 monitor decodes. Every check counts, and a timeout is a failure.

### CocoTB (`cocotb/test_brv32p_soc.py`)

The cocotb suite drives the same SoC top level with the same program. The two suites cover the same ground; the
exact coverage, including what is **not** yet tested (notably the M and C extensions, interrupts and MRET), is
listed under "Verification status" in the README.

### Known gaps

- No formal verification (property checking or bounded model checking)
- No RISC-V compliance or ISA test integration yet (planned)
- Coverage model not implemented

---

## 10. Synthesis Notes

The design targets Verilog-2001 (`-g2005` in Icarus; `default_nettype none` recommended for synthesis). All `always` blocks use blocking assignments only in combinatorial logic and non-blocking assignments only in clocked logic. No latches are inferred.

The M-extension multiply/divide unit (`muldiv.v`) uses a shift-and-add/subtract algorithm and will not infer DSP blocks; replace with a vendor multiply primitive if targeting an FPGA for performance.

Estimated resource utilisation (rough, unmapped):

| Resource | Estimate |
|---|---|
| LUTs (FPGA) | ~8,000 – 12,000 |
| FFs | ~2,500 – 3,500 |
| BRAM | 1× 32 KB (SRAM), the 8 KB I-cache (the 2 KB D-cache is LUT RAM) |

---

## 11. Revision History

| Version | Date | Notes |
|---|---|---|
| 0.1 | Initial | Core pipeline, no caches |
| 0.2 | | I-cache and D-cache added |
| 0.3 | | AXI interconnect, peripherals |
| 0.4 | | M-extension, BTB, CocoTB suite |
| 0.5 | Current | Full RV32IMC; 2-bit BHT; write-through D-cache |
