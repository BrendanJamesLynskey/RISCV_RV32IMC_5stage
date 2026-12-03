# FreeRTOS on BRV32P

An RTOS on the core: FreeRTOS-Kernel V11.3.3 (the RISC-V port, machine mode), a demo with real work in it, and the
same ELF run on the RTL in simulation and on the QEMU model of the SoC
([QEMU_BRV32P](https://github.com/BrendanJamesLynskey/QEMU_BRV32P), `-M brv32p`). This is the middle tier of the
software on this core: bare metal (`tests/bench`, `firmware/`), this RTOS, and Linux (planned, in stages, the first
on the QEMU model). The board (Nexys A7) is not covered here: the build that would load it does not exist yet, so the
board run is **not done**.

| Where | What |
|---|---|
| `third_party/FreeRTOS-Kernel/` | the kernel, a verbatim copy of tag `V11.3.3` (commit `89592801`), MIT licence; nothing edited (`third_party/FREERTOS_VERSION`) |
| `rtos/FreeRTOSConfig.h` | the configuration |
| `rtos/port/` | `freertos_risc_v_chip_specific_extensions.h` (DSP state in the context), `port_brv32p.c` (tick, interrupt handler) |
| `rtos/demo/` | `main.c` (the demo), `start.S`, `link.ld` |
| `rtos/build.sh`, `run_rtl.sh`, `run_qemu.py`, `compare_uart.py`, `run_all.sh` | build; run on each platform; compare; all of it (CI job `rtos`) |
| `rtos/tb/` | UART monitor and RX feeder for `tests/isa/tb_isa.v` (which now has `uart_rx` as a reg, idle high) |

## The port

The upstream RISC-V port is `portable/GCC/RISC-V` (`port.c`, `portASM.S`, `portContext.h`); BRV32P needs two things
it leaves to the chip: the tick, and the extra registers.

**The tick (the timer hook).** The BRV32P timer (`rtl/periph/timer.v`, `0x2000_0200`) is not a CLINT: there is no
64-bit `mtime`/`mtimecmp`. So `configMTIME_BASE_ADDRESS` and `configMTIMECMP_BASE_ADDRESS` are 0 and
`portasmHAS_MTIME` is 0. The port then does two things: it calls `vPortSetupTimerInterrupt()` (the hook the port
documents for another timer, and which we define in `rtos/port/port_brv32p.c`) before the first task starts, and it
sends every interrupt to `freertos_risc_v_application_interrupt_handler()`, which we also define. The timer is set to
prescaler 0, compare = `configCPU_CLOCK_HZ / configTICK_RATE_HZ - 1`, auto-reload: the match flag is set every
compare + 1 cycles and stays set until a 1 is written to `STATUS`. That flag is `mip.MTIP`. The handler (mcause
`0x8000_0007`) clears it, reads `STATUS` back so the write has reached the timer before `MRET`, and runs
`xTaskIncrementTick()`, then `vTaskSwitchContext()` if it asks for a switch. With the port's `portasmHAS_MTIME = 0`,
`mie` is not set by the port; `vPortSetupTimerInterrupt` sets `MTIE` and `MEIE`.
The tick is 10 kHz (a 10,000-cycle tick at 100 MHz) so that a simulation of tens of ticks is under a million cycles.
Nothing in the port depends on the rate.

**External interrupt.** The same handler takes mcause `0x8000_000B` (the OR of the GPIO and UART lines): it reads
the UART `STATUS`, and if `rx_valid` is set reads `RXDATA` (which clears the interrupt), and sends the byte, with the
`mcycle` at the interrupt's entry, to a queue with `xQueueSendFromISR`. A woken task makes it call
`vTaskSwitchContext()`. The GPIO's interrupt is not used. The UART has no interrupt enable bit, so `mie.MEIE` is the
only mask.

**Interrupts do not nest.** The trap clears `mstatus.MIE`, the port's ISR runs to the `MRET` on the one ISR stack
(`configISR_STACK_SIZE_WORDS`, 128 words) and never sets `MIE`, and BRV32P has one level of interrupt priority
(external before timer, from `csr.v`). So the port does not rely on nesting and no nested-interrupt test is added;
the README lists nested interrupts as not covered. A port that wants a short UART ISR to preempt a long tick would
need `mepc`/`mstatus` saved on the ISR stack and `MIE` set inside it: not done.

**What the core does not have, and what that meant.**
- `WFI` retires as a no-op (`rtl/core/decoder.v`; it trapped as an illegal instruction before 3 Dec 2026), which the privileged specification allows. It does not stall the core, so the idle task still spins and there is no idle hook.
- `mstatus` has only `MIE` and `MPIE` (no `MPP`): the port's initial `mstatus` (`0x1880`) is masked to `0x88` by the
  CSR write, which is harmless.
- `mtvec` is direct mode only; the port's `freertos_risc_v_trap_handler` is the one vector (set in `start.S`).
- `mcycle` is 32 bits readable (no `mcycleh`): all cycle counts here are modulo 2^32, differences taken in 32 bits.
- `ECALL` is the yield (`portYIELD`): the port's handler treats an environment call from M mode as a request to switch.

## The DSP extension's state

The port saves the general registers only. Xbrvdsp adds state a task can be using when it is switched out, and a
context switch that loses it corrupts the task silently:

| State | Read with | Written with | Words |
|---|---|---|---|
| accumulator, 40 bits | `acc.rdl`, `acc.rdx` | `acc.set`, `acc.seth` | 2 |
| `ar0`..`ar3` address | `ar.rd` | `ar.set` | 4 |
| `ar0`..`ar3` stride | `ar.rds` | `ar.cfg` | 4 |
| `ar0`..`ar3` bit-reversed mode | `ar.rdm` (packed into one word) | `ar.mode` | 1 |
| `lc`, `lp_start` (hardware loop) | `lp.rd`, `lp.rds` | `lp.set`, `lp.sets` | 2 |

That is 13 words, padded to 14 (the port wants an even count). They are saved and restored by the port's
chip-specific `portasmSAVE_ADDITIONAL_REGISTERS` / `portasmRESTORE_ADDITIONAL_REGISTERS` macros, so a new task's
frame has the 14 words too (zero: an accumulator of 0, address registers 0, no loop). The macros run in the trap,
with interrupts off, so nothing can change the state between the read and the write; a trap taken at an instruction
that updates the state leaves it unchanged (`doc/dsp_extension.md`), so the state read is the state at the
interrupted instruction.

`configBRV32P_SAVE_DSP` (default 1, set with `SAVE_DSP=0 rtos/build.sh`) leaves all of it out: no extra words, no
extra instructions. That is correct only if at most one task uses Xbrvdsp (and no interrupt handler does).

**It is needed, and the demo shows it.** The FIR task (`fir`, priority 3) wakes the `dsp` task (priority 4) in the
middle of an output, with the accumulator and both address registers live; `dsp` runs its own `dmac.lp` loop over
the same registers, then blocks. With the DSP state saved, the FIR's checksum is the same in every run on every
platform. Built with `SAVE_DSP=0`, run on QEMU: **every one of the 48 FIR outputs is wrong in both runs** ("48
mismatches", exit status 2).

## The demo

`rtos/demo/main.c`. One task per row; the priorities are FreeRTOS's (higher number runs first).

| Priority | Task | What it does |
|---|---|---|
| 6 | Tmr Svc | the kernel's timer task: runs the software timer's callback (a 5-tick auto-reload timer) |
| 5 | `rx` | blocks on the queue the UART-RX interrupt fills; prints each byte and the cycles from the interrupt to this task |
| 4 | `ctl` | the sequence: context-switch measurement, then the demo, the checks, the end |
| 4 | `dsp` | woken by the FIR mid-output, or every 2 ticks: a 2-pass `dmac.lp` loop with its own data |
| 3 | `fir` | every 22 ticks: a 64-tap, 48-output Q15 FIR on `dmac.lp` (the kernel of `tests/bench/dsp.c`), checked against a plain-C reference |
| 1 | `cons` | the only task that writes the UART: prints the queued log lines |

The sequence: banner (polled, before the scheduler); the context-switch measurement (two tasks of equal priority
yield to each other 32 times); the timer starts, which fixes tick 0 of the log; the FIR (runs at ticks 21 and 43, the
first alone, the second preempted by `dsp` six times); at tick 50 `ctl` prints the timer count and waits for four
characters on the UART (the harness types `RTOS`); then the numbers and `[ctl] PASS`. PASS needs: no mismatch in either
FIR run or in `dsp`, at least 9 timer expiries by tick 50, the four bytes `RTOS` in order and none dropped, and a
measured context switch. It then writes `tohost = 1` (in simulation, and on QEMU, that ends the run; on a board it
is a store to a word of RAM). Any other end writes `(n << 1) | 1` for failure `n`, as the ISA tests do: 2 a failed
check, 3 the scheduler returned, 1337 an unexpected exception, 1338 an unexpected interrupt, 1339 a failed
`configASSERT`.

Every log line is tagged `[ctl] [tmr] [fir] [dsp] [rx]` in the text; a line starting with `~` has cycle counts.

## Footprint

32 KB SRAM, `-Os`, `riscv64-unknown-elf-gcc` 13.2 (`rtos/build.sh`; map in `rtos/build/rtos.map`). The image is
22,432 bytes; the SRAM is 32,768; main-stack headroom at the top is 1 KB (reserved by the linker script).

| Section | Bytes | Of which |
|---|---|---|
| `.text` (with `.text.init`) | 11,256 | kernel `tasks.c` 6,117, `queue.c` 3,170, `timers.c` 1,690, `list.c` 124, `heap_4.c` 1,114, `portASM.S` 2,738 (with the DSP save), port 62 + 390, demo (`main.c`) 4,254 |
| `.rodata` | 1,048 | log format strings, tables |
| `.data` + `.tohost` | 8 + 72 | |
| `.bss` | 10,048 | the heap 8,192 (`heap_4`), the ISR stack 512, the FIR's arrays ~700, kernel state |

(The per-file figures are `.o` sizes at the same flags; text includes that file's read-only data.) The DSP save is
946 bytes of `portASM.S` (2,738 against 1,792 with `SAVE_DSP=0`), and 56 bytes of stack per task. In the linked ELF
the difference is only 8 bytes of `.text`, because the trap handler is aligned to 256 bytes (`.align 8`, as `mtvec`
wants) and the padding takes it up. The heap's minimum free during the run is 2,464 bytes, so about 5.7 KB of the
8 KB heap is in use, in stacks and kernel objects:

| Task | Stack (words / bytes) |
|---|---|
| `cons` | 128 / 512 |
| `ctl` | 160 / 640 (43 words never used) |
| `fir` | 128 / 512 |
| `rx`, `dsp` | 96 / 384 each |
| Tmr Svc | 96 / 384 |
| Idle | 64 / 256 |
| ping, pong (the measurement; freed) | 96 / 384 each |
| ISR (static) | 128 / 512 |

Each task's stack also holds a saved context of 31 words (124 bytes) plus 14 words (56 bytes) of DSP state, so 180
bytes of every stack is the frame. It fits, with the demo; nothing had to go. The demo's heap and stack sizes were
set once and left generous, not minimised.

## Measurements

All cycle counts are from `csrr mcycle` (32 bits), on the RTL (Icarus, 100 MHz clock, the SoC with 2 KB I- and D-caches,
caches cold at the start), as printed by the demo; `rtos/build/rtl/rtl.uart` has the whole log. Each line says which
two events its numbers lie between.

| What | Cycles | From, to |
|---|---|---|
| Tick period | 9,994 mean over 60 ticks (set: 10,000) | the C handler's first line in the first tick interrupt, to the same in the last, divided by the intervals; the 6 cycles are the first and last interrupts being taken at different instructions |
| Tick handler, C part, no task switch | 219 (25 ticks) | first line of `freertos_risc_v_application_interrupt_handler` to its last: clears the timer flag, reads it back, `xTaskIncrementTick()` |
| Tick handler, C part, with a switch | 592 (35 ticks) | the same, plus `vTaskSwitchContext()` |
| Context switch, DSP state saved | **368** (min = median of 32) | the `csrr mcycle` in the yielding task to the first `csrr mcycle` in the task that runs next: `ECALL`, trap entry, save the 31 registers and the 14 DSP words, `vTaskSwitchContext()`, restore, `MRET`, return from `taskYIELD()` |
| Context switch, `SAVE_DSP=0` | **268** (min = median of 32) | the same, without the DSP words |
| **Cost of the DSP save** | **+100 cycles per context switch (+37%)** | 26 extra loads and stores and 32 custom instructions, in the trap; every interrupt pays it, as the port saves the whole context before it knows whether a switch follows: 1% of the CPU at a 10 kHz tick, 0.1% at 1 kHz |
| FIR, 48 outputs x 64 taps, alone | 10,959 (3.57 cycles per tap) | run 1: the call to `fir_lp()` to its return; includes copying the 64 coefficients, per-output set-up, cold caches, and any tick that lands in it |
| The same, preempted by `dsp` 6 times | 31,710 | run 2; not broken down further (two switches are 0.74k each time; the rest is `dsp`'s loop, the notify and take calls, interrupts, and refilling the caches) |
| UART RX byte to the `rx` task | 1,731 to 1,831 for three bytes, 6,184 for one | the first line of the external-interrupt handler to the first `mcycle` read in `rx` after `xQueueReceive` returns: the rest of the ISR, the queue send, the switch, the restore. The 6,184 is a byte whose interrupt arrived in the middle of a tick interrupt |

The tick-handler lines are the C part only: the trap's save and restore around it are the ones in the
context-switch figure. No separate number for "a tick with no switch, entry to `MRET`" was taken.

## The run on each platform

One ELF (`rtos/build/rtos.elf`, built by `rtos/build.sh`; `CLKDIV` 8 for the simulations, 867 for 115,200 baud on
a board, the one constant that differs) on:

- **RTL, Icarus** (`rtos/run_rtl.sh`, `tests/isa/tb_isa.v` with `rtos/tb/uart_mon.v` decoding the TX pin and
  `rtos/tb/uart_feed.v` driving the RX pin): `RESULT PASS 800648 cycles 348621 retired`. It takes about 12 minutes
  (Icarus at about 1,100 cycles/s on a loaded machine). Verilator is about 100 times faster (`SIM=verilator` in
  `tests/bench/sim.sh`) but the script does not use it: CI uses Icarus. The characters are typed at fixed cycles
  (250,000, then every 60,000).
- **QEMU** (`rtos/run_qemu.py`: `-M brv32p -cpu brv32p -icount shift=3`): exit status 0 from `tohost`, in a few
  seconds. The harness types `R`, then each next character when the demo has printed the `[rx]` line of the one
  before (QEMU's virtual time runs ahead of the host's, so typing on a host timer would not be in step with the guest).
  `-cpu brv32p` is explicit: the model's machine default has changed on a branch of that repo, and Xbrvdsp is
  needed.
- **Spike: not run.** Spike has no timer and no UART, so the RTOS cannot run in lockstep with it. The kernel is not
  verified instruction by instruction against Spike; the DSP instructions it uses are, in `tests/directed/dsp_*.S`.
- **The board: not run.** The showcase's board build does not exist yet. When it does the same ELF (with
  `CLKDIV=867`) is loaded the same way as the other firmware, and the characters typed on the serial terminal
  exercise the UART-RX path; the UART log is the thing to capture.

**The UART output matches.** `rtos/compare_uart.py` compares the two logs: a `~` line (cycle counts) must be
present on both with the same text apart from its numbers; every other line must be identical; the order is compared
inside each tag (`[tmr]`, `[fir]`, `[rx]`, `[ctl]`, `[dsp]`), not across tags, because which of two tasks prints first
depends on timing. 32 lines on each side, `MATCH`. Excerpt of the RTL log (from `rtos/build/rtl/rtl.uart`):

```
BRV32P FreeRTOS V11.3.3 demo
[ctl] start: 7 tasks, tick 10000 Hz, DSP state in the context: 1
~[ctx] yield to an equal-priority task: min 368 median 368 cycles (n=32)
[tmr] expiry 1 at tick 5
[rx] byte 1 = 0x52 'R'
~[rx] byte 1: 1822 cycles from the interrupt to this task
[fir] run 1 at tick 21: 0 mismatches
~[fir] run 1: 10959 cycles for 48 outputs
[fir] checksum run 1: 0xc1e14683
[fir] run 2 at tick 43: 0 mismatches
~[fir] run 2: 31710 cycles for 48 outputs
[ctl] tick 50: 10 timer expiries
[ctl] received 4 bytes: 'RTOS'
~[tick] period 9994 cycles (mean over 60 ticks, first interrupt to last)
[dsp] noise task: 0 bad results; fir: 0 mismatches
[ctl] PASS
```

and the same run on QEMU, where the `~` numbers differ (the `[fir]` checksum and every other line are the same):

```
~[ctx] yield to an equal-priority task: min 1704 median 1704 cycles (n=32)
[fir] run 1 at tick 21: 0 mismatches
~[fir] run 1: 51992 cycles for 48 outputs
[fir] checksum run 1: 0xc1e14683
[ctl] PASS
```

**What the platforms did differently.**
- QEMU's `mcycle` counts virtual nanoseconds, 8 per instruction under `-icount shift=3` (and its timer counts
  100 MHz): its "cycles" are 8 x the instruction count, and its tick period reads 99,975, not 10,000. So a yield
  that is 1,704 there is 213 instructions; on the RTL the same path is 368 cycles (IPC about 0.58).
- QEMU delivers the typed characters as the harness sends them; the RTL's feeder uses fixed cycles. Both UARTs have
  the one-byte receive buffer, so a character typed before the interrupt handler has read the last one sets
  `rx_overrun` and replaces it: the demo reports a dropped byte as a failure and neither platform saw one.
- A lost accumulator shows on QEMU too (`SAVE_DSP=0`: 48 mismatches per run), where the timing of the preemption is
  the demo's own (a task notification mid-output), not a tick.
- The shared QEMU build's default CPU had no Xbrvdsp (see above).
- Nothing differed in the architectural behaviour the demo relies on: the timer's flag and auto-reload, the
  `mcause` values, `MRET`, the UART status bits, the DSP state.

## Zephyr: an assessment (not built)

What a Zephyr SoC and board definition for BRV32P would need, from Zephyr's RISC-V architecture port, which handles
the privileged architecture and the generic CSRs. Effort in working days for one engineer who knows Zephyr, to
the point of `hello_world`, `philosophers` and `synchronization` passing on QEMU and the RTL:

| Piece | What it is | Days |
|---|---|---|
| SoC and board definition | `soc/`, `boards/` with Kconfig (`RISCV`, `RISCV_ISA_RV32I`, `_EXT_M`, `_EXT_C`, `_EXT_ZICSR`), `CONFIG_SRAM_SIZE=32`, the linker region at `0x8000_0000`, no PMP, no user mode (`CONFIG_USERSPACE=n`), device tree (`cpus` with `riscv,isa`, `sram@80000000`, the three peripherals) | 1 |
| Timer driver | Zephyr's `riscv_machine_timer` needs `mtime`/`mtimecmp`; BRV32P has neither, so a `sys_clock` driver for `timer.v`: `sys_clock_set_timeout`, `sys_clock_elapsed`, `sys_clock_announce`. Tickful (auto-reload, as here) is simple; tickless needs one-shot mode (compare and count written each time) and care with the flag-clear race. `k_cycle_get_32` from `mcycle`; no `mcycleh`, so no 64-bit cycle counter | 1 to 2 |
| Interrupt controller | There is no PLIC. The core has two lines (cause 7 and 11) and the external one is GPIO or UART. Zephyr needs an interrupt-controller node: a small driver that, on cause 11, reads the UART and GPIO status registers to find the source and dispatches (the multi-level interrupt support), plus the SoC's `soc_interrupt_init` and the dispatch table | 1 to 2 |
| UART driver | `uart_poll_in/out`; the interrupt API (`irq_rx_enable`, callbacks) over a receiver that has no enable bit (so `irq_rx_enable` is `mie.MEIE`, shared with the GPIO), no TX interrupt (TX-ready is a poll of `STATUS`), one byte of receive buffer and an overrun that only a reset clears. The baud divider is a runtime register here (the README says elaboration time; the RTL has `CLKDIV`) | 1 to 2 |
| Idle | `WFI` retires as a no-op in this core (since 3 Dec 2026), so Zephyr's `arch_cpu_idle`, which executes it, works unchanged; it spins rather than sleeping, which a custom idle (`CONFIG_ARCH_HAS_CUSTOM_CPU_IDLE`) would not improve without a stalling `WFI` | 0.25 |
| Context and `mstatus` | The architecture port saves `mstatus` and expects `MPP`; here it has none, and the writes are masked (harmless, to be checked in the exception return). The DSP state is the same problem as above: Zephyr's `CONFIG_RISCV_SOC_CONTEXT_SAVE` (`__soc_save_context`/`__soc_restore_context`, with the SoC's extra words in the stack frame) is the hook, and the macros of this port are the content | 1 |
| Bring-up and tests | QEMU first (`-kernel zephyr.elf`, which needs only the ELF), then the RTL under the same harness; fix whatever the ISA subset breaks (the toolchain flag `rv32imc_zicsr_zifencei`; `fence.i` is implemented) | 1 to 2 |
| Board (Nexys A7) | the same ELF over JTAG, a board file, a UART rate | 1 to 2 |
| Upstreaming (SoC, board, drivers, CI) | optional | 3 to 5 |

So about **8 to 12 working days** for a private port that runs the standard samples on QEMU, the RTL and the board, and
another week to have it in a state to upstream. Compared with FreeRTOS (this branch: the port is a timer hook and a
register macro, a day or two) it is a larger job because Zephyr expects an interrupt controller and a standard timer
device, and BRV32P has a combined interrupt line and a bespoke timer; neither is a problem, and both are drivers.
Soft-core vendors' Zephyr support for their own cores is the fair comparison: a SoC definition, a board, a timer, an
interrupt controller and a UART. Risks: the 32 KB SRAM is tight for Zephyr's smallest samples with a console (about
10 to 20 KB of `.text` and 2 to 4 KB of RAM for `hello_world` on a small RISC-V target; not measured here), and the two
irregularity worth fixing in the RTL first is a UART receive-enable bit (`WFI` was the other and is now a no-op).

## For the showcase site: "Software on this core"

> **Software on this core.** One ELF, three tiers. *Bare metal*: the benchmarks and the firmware in `tests/`,
> checked against Spike instruction by instruction. *An RTOS*: FreeRTOS-Kernel V11.3.3 with a port that takes its
> tick from the SoC's own timer and saves the DSP extension's accumulator, address registers and hardware-loop state
> in every task's context (+100 cycles per switch, 368 against 268; without it a preempted FIR is wrong in every
> output). The demo has a UART-receive interrupt feeding a queue, a software timer and a `dmac.lp` FIR task, and it
> runs unchanged on the RTL in simulation and on the QEMU model, with the same UART output ([`doc/rtos.md`](rtos.md)).
> *Linux*: planned, in stages, the first on the QEMU model ([QEMU_BRV32P](https://github.com/BrendanJamesLynskey/QEMU_BRV32P)).
> The board run is waiting for the board build.
