# Bringing the core up on the Nexys A7-100T

This walks through what the board build is made of, why each part is there, and the order in which it is
checked. **On the board (30 Nov 2026):** once the board was powered, the FPGA appeared on the JTAG chain
(xc7a100t), the bring-up bitstream loaded into SRAM over JTAG (no flash), and the UART printed `BRV32P up`
and `crc32 cycles=32902 instret=31245`, `fir cycles=17169 instret=14860`, `div cycles=4838 instret=587`:
exactly the simulation's counts (rung 7). Rungs 3 to 5 (reset button, LEDs, display) were left to the owner's
eye. The UART output is committed: [board_evidence/2026-11-30/d0_board_uart_2026-11-30.log](board_evidence/2026-11-30/d0_board_uart_2026-11-30.log).

## The pieces (`rtl/board/`, `board/`)

| Piece | What it does | Why it is built that way |
|---|---|---|
| `board_clk.v` | MMCM: 100 MHz in, 50 MHz out (VCO 1000 MHz, divide 20). Reset released on a clock edge, and only after `LOCKED`. | An MMCM output is clean and has a known phase; the oscillator divided by a counter would not be a clock the tools can time. 50 MHz because the core's Fmax (58.7 MHz out of context on 2 Dec 2026) leaves margin for the larger SRAM and the I/O. Gating the reset on `LOCKED` keeps the core out of reset-release while the clock is still settling. |
| `nexys_a7_top.v` | The SoC, the 128 KB SRAM (`MEM_DEPTH` = 32768 on the board; the 32 KB default stays for CI), GPIO to LEDs, switches, buttons (debounced) and four hex digits of the 7-segment display; UART at 115200 baud. | Everything the software needs is the existing GPIO and UART, so the board adds no new bus peripheral. |
| `board/nexys_a7/nexys_a7.xdc` | Pins, from Digilent's master XDC (licence file kept alongside). | `CONFIG_VOLTAGE 3.3`, `CFGBVS VCCO`, quad-SPI at 33 MHz are set for the later flash image. |
| `scripts/vivado_board.tcl` | Synthesis, implementation, reports, bitstream. Power is reported at 40 C ambient, still air, no heat sink. | Those are the settings the board's power limit (2.0 W, Tj 85 C) is computed for. |
| `board/program_sram.tcl` | Loads a bitstream into the FPGA's SRAM over JTAG, on the owner's cable only (serial 210292AE3B73A); it stops if that cable is absent. Writes no flash. | Another board is on a second cable. |
| `board/sw/` | `build.sh`, `link_board.ld`, `bringup.c`: the first program. | One ELF for the board and the simulation. |
| `board/sim.sh`, `tb/tb_nexys_a7_top.v` | The top level in simulation, UART decoded as the host would. | The reference the board's cycle counts must equal. |

## How a program gets into the SRAM: in the bitstream, not a bootloader

A UART bootloader needs the application to be sent after every power-up, so the board could not start
alone from flash (the owner's standing wish for the demo). Instead each program is part of its own complete
bitstream, which can be loaded over JTAG now and written to flash later. `scripts/vivado_board.tcl` builds one
with the program inside it (11 to 17 minutes). To put another program into a build that already exists,
`board/swap_program.tcl` sets the SRAM's block-RAM initial contents on the routed checkpoint and writes a new
bitstream in about a minute, with the placement and routing unchanged:

```
vivado -mode batch -source board/swap_program.tcl -tclargs build/board/routed.dcp <program.hex> <out.bit>
```

The SRAM is 32 block RAMs, each 32K x 1, one per bit of the word: `u_soc/u_sram/mem_reg_<a>_0_<b>` holds bit
8a+b (read from the routed design: each cell's write-data pin is that bit). `board/sram_init.py` turns a program
into the 4,096 INIT strings (128 per block RAM; in 1-bit mode address 256k is the least significant bit of
`INIT_<k>`), with the SRAM's NOP fill in the unused words. Checked two ways (5 Dec 2026): for the bring-up
program the 4,096 strings equal the ones synthesis wrote, and CoreMark swapped into the bring-up build ran on the
board with the same 733,268,848 ticks as CoreMark's own full build.

**Fixed gap.** The first route was `updatemem` with a memory map file written by a script (Vivado's
`write_mem_info` refuses a design with no processor). It never worked: re-writing the same program changed about
25 thousand bytes of the bitstream whichever lane assignment or byte order was tried, and the bitstreams
it wrote printed nothing on the board (30 Nov and 4 Dec 2026). The bit assignment it assumed was right (confirmed
above), so the fault was in how `updatemem` read the map for 1-bit block RAMs; setting the INIT strings in Vivado
avoids the map altogether. `board/make_bit.sh` and `board/make_mmi.py` were removed.

**The loader (30 Nov 2026).** A UART loader in the boot ROM now takes programs without a new bitstream: the soak
build (`board/soak/vivado_soak.sh`, SW14 up) runs thousands of random programs against Spike. See `doc/board_soak.md`.
It does not replace the route above for a standalone demo (a program in the bitstream starts by itself).

## Start-up code: `.bss` is cleared

The SRAM image (`updatemem`, the simulation's `+hex`) holds only text and data, so RAM that a program does
not write starts as whatever the block RAMs power up with, not as zero. Spike zero-fills memory, which hid
this: the audio firmware and the KEM firmware each read a static before writing it and still agreed with
Spike. `tests/bench/crt.S` (the start-up of every board program, bench and the audio/KEM firmware) and
`fpga/secboot/secboot_crt.S` now clear `.bss` before `main`, between the linker-script symbols `__bss_start`
and `__bss_end` (`link.ld`, `link_kem.ld`, `link_board.ld`, `link_rom.ld`; the RTOS demo's own `start.S` already
did). The explicit initialisations in `fpga/kem/kem_board.c` and `fpga/audio/fw/audio_fir.c` may stay; they are
no longer needed (checked: the audio firmware with its `hs[0]` and pad initialisations removed passes in
lockstep with Spike).

Cycle counts: the clearing code is in its own section (`.crt_bss`, linked after `.rodata`) and `_start` calls
it where it called `main`, so every program address is the same as before and the cycles measured **between
marks** do not change. Only the start-up before the first mark grows, by one store and three instructions per
word of `.bss` (4 cycles a word: about 1,000 cycles for the audio firmware), so a total cycle count (the
`RESULT PASS n cycles` line, the board's end-of-run total) is larger by that much. The secure-boot ROM's
numbers (`doc/secure_boot.md`: 49,981 cycles for the 1 KB image, between marks) were re-measured and are identical.
`tohost`/trap behaviour is unchanged.

## The bring-up ladder

Stop at the first rung that fails.

1. **Bitstream loads** (`DONE` = 1 after `program_sram.tcl`).
2. **Clock**: the display and the UART baud are only right if the MMCM runs at 50 MHz; measure the UART bit
   time (host) and the loop time of a known program against the 100 MHz oscillator.
3. **Reset**: LEDs stay dark while the button is held; the program starts on release.
4. **First fetch / 5. first retirement**: LEDs 0xFF and the display show `b001` (the first instructions the
   program runs are the stores that write them).
5. **UART text**: `BRV32P up`.
6. **Benchmarks**: `crc32`, `fir`, `div`: cycles and instructions retired, read from `mcycle`/`minstret`.
7. **Cycles equal simulation**: they must be exactly equal. Both run the same ELF with the UART idle during
   the measured window, so the baud rate cannot enter.

## Measured in the tools (not on the board)

| | |
|---|---|
| Timing at 50 MHz (Vivado 2025.2, one thread) | all constraints met, WNS +1.685 ns (so the worst path is 18.3 ns: about 54.6 MHz) |
| Utilisation | 10,580 LUTs (16.7%), 34 block RAM tiles (25%), 16 DSP48 |
| `report_power` (40 C, still air, no heat sink) | 0.287 W total (0.169 W dynamic, 0.118 W static), Tj 43.8 C: far under the 2.0 W limit |
| Simulation of `bringup.hex` on the board top level | `crc32 cycles=32902 instret=31245`, `fir cycles=17169 instret=14860`, `div cycles=4838 instret=587`; the display ends on 0x12e6 (= 4838) |

The worst path is the core's, not the board's: the 128 KB SRAM and the cache fill path got longer than in the
32 KB out-of-context run. 50 MHz is a clean frequency with margin; the dashboard's 74.25 MHz pixel clock
(stage D1) lives in a second MMCM and does not touch this one.

## Where it stopped (before 30 Nov; resolved by powering the board)

`vivado` found the cable `210292AE3B73A` but reported "No devices detected on target": the FPGA is not on the
JTAG chain, while the USB-UART still enumerates (the USB chip is powered from the host). The usual cause is
that the board's power switch is off or the supply (J13, JP3 = WALL) is not feeding it. Nothing was changed
on the board; this needs the owner to power it.

## The live dashboard (stage D1)

`rtl/board/dash_core.v` and `vga_dash.v` draw the core's own counters on a monitor with no software in the loop:
the picture keeps updating whatever the program does.

- **Numbers (core clock).** Every 2^22 cycles (84 ms) the counters are read and differenced. The interval is a
  power of two, so cycles to pixels is a shift: 1024 pixels is every cycle of the interval, and the bar is
  split into retired cycles and the ten causes (the site's colours). IPC, the mispredicted share of branches,
  and I-cache and D-cache stalls per 1000 instructions come from one serial divider.
- **Crossing clocks.** The numbers are held still for 2^22 core cycles and copied by the pixel clock after a
  2-flip-flop synchroniser on a toggle, so there is no handshake and no multi-bit race (the toggle is raised last, after
  every value has settled, and the next change is 2^22 cycles away).
- **Picture (74.25 MHz from a second MMCM).** 1280x720 at 60 Hz, 1650 x 750 total, positive syncs, a 4-bit-per-
  colour ladder. Text is an 8x16 font (generated from DejaVu Sans Mono by `board/gen_font.py`) at 2x; which
  character goes in which cell is generated by `board/gen_dash_text.py`.
- **Program name.** The software writes 16 characters to `0x2000_0400` (a fourth peripheral window on the bus
  bridge, write only).
- **Menu program.** `board/sw/menu.c` runs FIR, FFT, AES and polynomial multiplication in turn, 2.4 s each (button C
  holds one), so the stack visibly changes shape.

**On the board (30 Nov 2026):** a frame grab of the board's VGA output through the capture chain shows the dashboard drawing
the counters (the cycle-cause bar, IPC 0.868, mispredict rate 3.1 %, I- and D-cache stalls 000 per 1000 instructions, the IPC history):
[board_evidence/2026-11-30/d1_dashboard_capture_2026-11-30.png](board_evidence/2026-11-30/d1_dashboard_capture_2026-11-30.png).
The PROGRAM line is blank in that frame, and it was not recorded which menu program was running; the numbers in the frame
were not compared with a model (the simulation below is that comparison). In the 1 Dec grab of the build from main 3fb66db the PROGRAM line shows `FIR 32 TAP` (IPC 0.868, mispredict rate 3.1 % again): [board_evidence/2026-12-01/d1_dashboard_capture_2026-12-01.png](board_evidence/2026-12-01/d1_dashboard_capture_2026-12-01.png). The cause of the earlier blank was not established.

**Simulated.** `board/sim_dash_unit.sh` runs the dashboard on its own, fed counters that
behave like four benchmarks, and saves a frame as PNG; it checks the sync timing (40-pixel hsync, 1650-pixel
line, 5-line vsync). The whole system with the menu program is too slow in Icarus to reach a frame (about 1,000
core cycles a second with the dashboard in the design), so the frame comes from the standalone bench; the
numbers it draws are checked against the counters in `doc/performance_counters.md`. A frame that is updated
while it is being drawn is torn in this bench, because the bench updates every 20 microseconds; on the board the
numbers change every 84 ms, once every five frames.

**Timing of the dashboard build: met.** The first full implementation with the dashboard (menu.hex, 50 MHz core,
74.25 MHz pixel clock) did not close: the router's intermediate summary was WNS -8.15 ns. `report_timing` on
`synth.dcp` showed the cause was a constraint, not the picture logic: the worst paths were the dashboard's numbers
crossing from the core clock to the pixel clock, timed against a 0.067 ns window because `set_clock_groups` named
the clocks by nets that did not resolve, so the two MMCM outputs were treated as related. With the generated clocks
named (`g_mmcm.clk0` core, `g_mmcm.c0` pixel), the full build (29 Nov 2026, Vivado 2025.2, one thread) gives:

| Measure | Value |
|---|---|
| Timing, core clock 50 MHz | met, WNS +0.572 ns (the counters cost about 1.1 ns of the +1.685 ns before them) |
| Timing, pixel clock 74.25 MHz | met, WNS +1.332 ns |
| Hold | met, WHS +0.014 ns |
| `report_power` (40 C, still air, no heat sink) | 0.411 W total (0.291 W dynamic, 0.121 W static), Tj 45.4 C, against the 2.0 W limit |
| Area | 15,140 LUTs (23.9 %), 34 block-RAM tiles |

To tighten before the demo bitstream: the asynchronous clock groups also cut the 100 MHz input clock from the MMCM
outputs; a `set_max_delay -datapath_only` on the synchronised crossing would be the stricter constraint. Not yet run
on the board.

## Secure boot on the board (stage D6)

`nexys_a7_top` has parameters `SECBOOT_GATE`, `FUSE_HASH`, `ROM_BASE`, `ROM_LIMIT`, `RESET_PC` (all default off or
as before) and six new outputs, `LED16_R/G/B` and `LED17_R/G/B` (pins in `nexys_a7.xdc`), driven from the SoC's
`boot_status`: red = refused, green = booted. `scripts/vivado_board.tcl` takes extra `GENERIC=value` arguments after
the output directory and passes each to `synth_design -generic`; without them the build is unchanged.
`fpga/secboot/vivado_secboot.sh good|tampered` builds the two bitstreams (`build/secboot_good/nexys_a7.bit`,
`build/secboot_tampered/nexys_a7.bit`). Each needs a full Vivado run, not a program swap (`board/swap_program.tcl`): the fuse digest is a generic, so a
new application changes the netlist. What was simulated, what the LEDs, display and UART should show, and what is protected are
in `doc/secure_boot.md` ("On the Nexys A7 board"). Load with `vivado -mode batch -source board/program_sram.tcl
-tclargs build/secboot_good/nexys_a7.bit` (no flash writes), press CPU_RESET to run the ROM again. Board result (30 Nov 2026): good image `... BOOT`, `secboot app: running`, `DONE`; tampered image `... REFUSED`; both equal to the simulation.

Vivado 2025.2 (30 Nov 2026, one thread, about 15 minutes each, same RTL and the same `FUSE_HASH`; only the SRAM image differs):
timing met in both (WNS +0.349 ns, WHS +0.049 ns, no failing endpoints), 14,895 LUTs (23.5 %), 34 block-RAM tiles (25.2 %).
Bitstreams: `build/secboot_good/nexys_a7.bit`, `build/secboot_tampered/nexys_a7.bit` (3.8 MB each; `build/` is not committed).

### Running-demo code on the display

The dashboard menu, soak loader and STFT firmware write a two-character code once at start, before any loop, and the 7-segment display
shows it beside the banner (SW15 up) or beside the hex digits (SW15 down). The write goes over the existing dashboard
channel to the top level: **`0x2000_0410`** (dash address 0x10; bits [15:8] the left character, [7:0] the right; reset
value 0 = no code; the program name uses dash addresses 0x00 to 0x0C). The C macro is `DEMO_CODE('d', '1')`.

| Code | Firmware | Source |
|---|---|---|
| `d1` | dashboard menu | `board/sw/menu.c` |
| `So` | soak loader ROM | `board/soak/rom/soak_rom.c` |
| `St` | STFT | `board/sw/stft.c` |

Layouts. SW15 up, no code: ` 8AU32P ` exactly as below. SW15 up with a code: `8AU32P` on digits 7..2 and the code on
digits 1..0 (for example `8AU32PSt`). SW15 down with a code: the program's four hex digits stay on digits 3..0, the
code is on digits 7..6 and digits 5..4 are blank (all eight digits are then scanned at 190 Hz each; with no code the
four-digit scan is unchanged). Glyphs: 0 to 9, `d`, `S` (as 5), `o`, `t`, `b`, `u`, blank (space or 0x00) and `-` for
any other character. The bring-up (d0), ML-KEM (d3) and secure-boot (d6) builds deliberately write no code: their cycle counts and image hash are quoted, so their firmware is not touched, and they show the centred banner. The soak itself is not firmware and has no code. Simulated by the directed test `board/sim_code.sh` (`tb/tb_nexys_a7_code.v`: every glyph class, both modes, clearing).

### Banner mode (for the photo)

SW15 up: all eight 7-segment digits show the static banner ` 8AU32P ` (BRV32P in capitals as far as seven segments allow: B as 8, R as A, V as U), each digit refreshed at
190 Hz (50 MHz / 2^18 for the eight-digit scan; the hex display keeps its four-digit scan). SW15 down: the display
is as before (four hex digits from GPIO bits [31:16], AN[7:4] off unless a demo code is shown, see above). SW15 passes through its own two-flop
synchroniser; the GPIO input path (SW15 is still GPIO bit 15) and every cycle count are untouched; the change is
in `nexys_a7_top.v` only. For the photo: load `build/secboot_good/nexys_a7.bit` with SW15 up before or after
loading; the green LD16/LD17 and the banner show together. Simulated (`SW15=1 board/sim_secboot.sh good`): the
segment pattern seen on digits 7 to 0 is blank, b, r, U, 3, 2, P, blank, as expected ("MATCH"); with SW15 down the
simulation shows `600d` (good) and `dead` (tampered), and the default `bringup` simulation still ends on 0x12e6.
