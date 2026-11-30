# On-die supply sensor and load-step bench (brief D9-pre, phase 1: built and simulated, nothing measured on the board)

The Artix-7 has no VCCINT sense pins, so an on-die sensor is the only cycle-resolution view of the core rail on the
Nexys A7-100T. Before any power analysis relies on it, the sensor's sensitivity, noise, bandwidth, linearity and
usefulness are to be measured (REQ-VS-1 to REQ-VS-6 in `doc/specification.md`). This page is the design and the
phase-1 results: the hardware is built, its logic is simulated against a **behavioural** delay model, and the tools'
placement, timing, DRC and power reports are recorded. **No number on this page is a measurement of the sensor.** The
board phases (static calibration, dynamic, core activity) have not been run; the requirement rows say "Pending (board)".

Everything is under `fpga/vsensor/`: a self-contained top (`vsensor_board.v`), not the BRV32P core. The blocks are
written to be reused beside the core in phase 4.

## How a delay-line sensor works

A flip-flop toggles every clock. Its output enters a chain of CARRY4 primitives (each CO output equals its carry input
when the select inputs are 1 and the data inputs 0), so a transition ripples along the chain at the carry delay per tap.
One flip-flop per tap samples the chain a fixed time after the launching edge. Taps behind the transition hold the new
level, taps ahead of it the old one; the number of taps at the new level is how far the transition travelled in the
sampling time. Gate delay rises as VCCINT falls (and as the die warms), so the count falls with the supply: the count
is a voltage and temperature reading with a resolution of one tap. The sensor sees the rail through the chip's own
logic, so it responds to what the logic feels, not to a probe on the board.

## Design

| Block | File | What it does |
|---|---|---|
| Clocks | `vs_clk.v` | One MMCM (VCO 1000 MHz): `clk0` 100 MHz launches and runs all control; `clk_cap` 100 MHz at +90 degrees (2.5 ns) samples the taps, with dynamic fine phase shift (one step = VCO/56 = 17.86 ps). The shift calibrates the tap position without changing the supply. |
| Delay line | `vs_delay_line.v` | CARRY4 chain, 128 taps (32 CARRY4), launch flip-flop at CYINIT, one flip-flop per tap, all DONT_TOUCH. |
| Sensor | `vs_sensor.v` | Three-stage popcount; `launch_q` (the new level) turns the popcount into "taps at the new level" p; flags p = 0 and p = 128 (out of range). Count range 0..128. |
| Three copies | `vsensor_top.v` | `u_s0` near the load, `u_s1` in the next clock region, `u_s2` two regions away (placement below), to separate the global rail from local IR drop. |
| Ring oscillator | `vs_ro.v` | Five-LUT ring, divided by 32, edges counted over a window (default 2^16 cycles = 655 us): a slow, robust cross-check. |
| XADC | `vs_xadc.v` | Die temperature and VCCINT, 256-sample average, read over DRP about every 0.65 ms, logged with every window and available as a register. |
| Capture buffer | `vs_capture.v` | 4096 x 32-bit block RAM, circular; arm, then trigger by software or by a STEP edge; pre-trigger window of PRE samples, POST after. Capture word: three counts, STEP level, trigger flag, out-of-range flag, 4-bit sample index. |
| Window statistics | `vs_stream.v` | Free-running, over 2^W samples (default 2^17, 1.3 ms) per sensor: sum, sum of squares, minimum, maximum; with XADC codes and the ring count. The host derives mean and variance (the noise floor). |
| UART | `vs_uart.v`, `vs_ctrl.v` | Frames `0xC3 | type | len | payload | CRC-16/CCITT-FALSE` (as `doc/kem_demo.md`); register read/write, buffer read, stream frames. 921.6 kbaud default (109 clocks per bit, 0.45 % off 921600); 115200 with `CLKS_PER_BIT = 868`. |
| Load sequencer | `vs_loadseq.v` | Square wave with period, duty, groups high and groups low, bursts of N periods, and sweeps of level, period or duty from one burst to the next. |
| Load generator | `vs_load.v` | 16 groups of 625 toggling flip-flops (100 % activity while enabled) with a tree of 156 five-input XOR LUTs that toggle with them. DONT_TOUCH throughout. |
| Leakage amplifier | `vs_leak_amp.v` | Build option `AMP_K` = 1, 2, 4, 8: K synchronous copies of a 32-bit bus with dummy loads, DONT_TOUCH. |
| Host | `host/vsensor_host.py` | `hello`, `status`, `capture`, `stream`, `phase` (tap position against fine phase), `ramp` (raise the load one group at a time). |

Pins: `STEP` = Pmod JD3 (G1) and `TRIG` = JD1 (H4), from output flip-flops in the I/O block, LVCMOS33, slow slew, 4 mA
(`rp_instrument_interface_target_side.md`). `STEP` is the load wave (an edge on every step); `TRIG` is 32 clocks high at the capture
trigger. SW0 is the load interlock (the load runs only while it is up), BTNC a soft trigger, LED[0..6] status.

### The load-step bench, and brief 60

The three sweeps of FPGA Force brief 60 (on-chip load stepper) are all in the sequencer, each with `STEP` on every edge:
**current level** (`LOAD_HI` / `LOAD_LO` group counts, swept by `SWEEP_MODE` 1), **pulse frequency** (`LOAD_PERIOD`,
`SWEEP_MODE` 2), **duty cycle** (`LOAD_DUTY`, `SWEEP_MODE` 3). Edge timing, measured in the bench: the group enables
change on the same clock edge as the wave register, `STEP` one clock (10 ns) after. The bench checks the edge counts, a 200-clock
period with 80 clocks high, and the three sweeps.

### Safety

The load starts at zero groups. Hardware clamps the group count to `SAFE_GROUPS` (a build parameter set from the power
table below), runs only while SW0 is up, and stops on reset or loss of the MMCM lock. The host raises the load one group at
a time, reads the status and stops on any loss of lock. Reset, brown-out or a USB drop ends the load (the design returns to
zero groups on reset). Nothing has been run on the board.

## Placement and timing exceptions

Hard placement is `fpga/vsensor/constraints/vsensor_place.tcl` (a Tcl file because it defines a procedure; `vsensor_timing.xdc` is a plain XDC). Each delay line is one column of 32 slices (32 CARRY4 and the 128 tap flip-flops in the same slices) in one clock region; the launch flip-flop is fixed in the neighbouring slice of the first CARRY4. Checked in the routed design (`doc/data/vsensor/impl/placement.txt`):

| Copy | Column and rows | Clock region | Role |
|---|---|---|---|
| `u_s0` | SLICE_X47, Y54 to Y85 (launch at X46Y54) | X0Y1 | near: the load's own region, one column beside it |
| `u_s1` | SLICE_X60, Y54 to Y85 (launch at X59Y54) | X1Y1 | the next region, same row |
| `u_s2` | SLICE_X60, Y154 to Y185 (launch at X59Y154) | X1Y3 | far: two regions up |
| load | SLICE_X0..15 and X28..45, Y50 to Y99 | X0Y1 | 6,800 LUTs of room for 4,999 |

**Timing exceptions** (`constraints/vsensor_timing.xdc`; `exceptions.rpt` lists them as the tool saw them). Nothing else is excepted: the `clk_cap` to `clk0` crossings of the read-out logic are timed as ordinary related-clock paths (a 3.125 ns launch offset leaves 6.875 ns), and the dynamic fine phase shift (limited by the host to +-56 steps, one VCO period, +-1 ns) eats into that margin only.

| # | Exception | Why |
|---|---|---|
| E1 | `set_max_delay -datapath_only 8.0` from each `launch_reg` to the `tap_q_reg` and `lq_reg` flip-flops of the lines; `set_false_path -hold` on the same pair | The line is the measurement: the transition is meant to be somewhere inside the chain when `clk_cap` samples, so the 3.125 ns clock relation must not apply. The 8 ns cap still catches a routing blow-up. Worst slack against it: +2.615 ns (`u_s0`, tap 127: 5.187 ns of path) |
| E2 | `set_false_path -to u_ro/s1_reg`; `ALLOW_COMBINATORIAL_LOOPS` on the ring's nets; DRC `LUTLP-1` downgraded to a warning | The ring oscillator is a combinational loop on purpose; its divider runs on the ring's own net (5 register pins with no clock in `check_timing`, one loop), and the divided bit is synchronised into `clk0` by two `ASYNC_REG` flip-flops |
| E3 | `set_false_path` from the switches, button, reset and UART receive pin, and to the LEDs, UART transmit pin and the STEP/TRIG pins | Slow and asynchronous board I/O; STEP and TRIG come from output flip-flops in the I/O block (constant output delay), their phase to the core clock is for the instrument to measure |

Remaining DRC warnings (`drc.rpt`, no errors, no critical warnings): LUTLP-2 and PDRC-153 and PLHOLDVIO-2 (all the ring oscillator, intended), REQP-1839/1840 (four block-RAM enable pins fed from the synchronised reset flip-flop, harmless: the reset only stops the buffer).

## Results of the Vivado 2025.2 build

Vivado 2025.2, one thread, `xc7a100tcsg324-1`, 100 MHz clock, 32 groups of 125 flip-flops, `SAFE_GROUPS` 16, no amplifier, no bitstream written (`fpga/vsensor/vivado_vsensor.tcl`; the reports are in `doc/data/vsensor/impl/`). Final run of four (each run is one build; the earlier ones are in the git history of this branch):

| Measure | Value |
|---|---|
| Setup timing, all user constraints | met, WNS +0.724 ns, 0 failing endpoints of 11,583 |
| Hold timing | met, WHS +0.024 ns (the tool's slow and fast corners; the lines' hold is excepted, E1) |
| Delay-line paths against E1 (8 ns) | worst slack +2.615 ns; path 5.187 ns: clock-to-output 0.478, launch route 0.415, first CARRY4 0.580, then 31 CARRY4 at 0.114 ns each |
| Implied tap spacing | 0.114 ns per CARRY4 = **28.5 ps per tap** at the tool's slow-process timing model; not measured on silicon |
| `clk_cap` to `clk0` read-out crossing | worst slack +4.238 ns |
| Area | 7,475 LUTs (11.8 %), 7,251 flip-flops (5.7 %), 3.5 block-RAM tiles, 0 DSP |
| DRC | 0 errors, 0 critical warnings, 5 warnings (listed above) |
| Tool power estimate, vectorless defaults | 0.382 W, junction 45.0 C (40 C ambient, still air, no heat sink) |

What the build showed and changed (each was a run of this branch): the first placement left the launch flip-flop 24 rows from the chain (1.3 ns of routing before the first tap), so it is now fixed beside the chain; the capture phase moved from 90 to 112.5 degrees so that, at the tool's slow-corner numbers, the transition lands about 50 to 60 taps into the line (a guess to be replaced by the board's `phase` sweep); the first load had 625 flip-flops and a LUT each per group and did not fit the pblock (12,499 LUTs for 6,800), so it is 32 groups of 125; the sequencer's 32-bit compare chain failed timing (WNS -0.404 ns) and is now pipelined, which sets a minimum period of 8 clocks and high time of 5 clocks.

### Load bench power: `report_power` at each group level

40 C ambient, still air, no heat sink, as the board's 2.0 W / Tj 85 C limit is computed for (`vivado_vsensor_power.tcl` on the routed design; every flip-flop and LUT of the enabled groups at 100 % activity, one transition per 100 MHz clock, as `activity_check_L1.rpt` confirms; the disabled groups static; everything else at the tool's default activity, so the 0-group row includes the three sensors, the ring and the UART at defaults). The wave's HIGH state is the level shown; the LOW state is 0 groups.

| Groups enabled | Total (W) | Dynamic (W) | Junction (C) |
|---|---|---|---|
| 0 | 0.330 | 0.213 | 44.3 |
| 1 | 0.334 | 0.217 | 44.4 |
| 2 | 0.338 | 0.221 | 44.4 |
| 4 | 0.345 | 0.229 | 44.5 |
| 8 | 0.361 | 0.244 | 44.7 |
| 12 | 0.377 | 0.259 | 44.9 |
| 16 | 0.392 | 0.274 | 45.2 |
| 20 | 0.408 | 0.290 | 45.4 |
| 24 | 0.424 | 0.305 | 45.6 |
| 28 | 0.439 | 0.320 | 45.8 |
| 32 | 0.455 | 0.335 | 46.0 |

Against the 2.0 W limit: **0.455 W at all 32 groups (23 % of the limit), junction 46.0 C against 85 C.** Each group adds about 3.9 mW (0.33 W to 0.455 W over 32 groups), so by the tool's estimate **every group count of this build is under the limit; the largest safe count by power is 32 (all of them)**, and the limit would not be reached at any size the pblock holds. The build still caps itself at `SAFE_GROUPS` = 16 for the first board visit (the FPGA Force rules: raise the load step by step on the board, stop on any reset, brown-out or USB drop); a higher cap is a rebuild argument. These are tool estimates at assumed activity, not a measurement: the measured current is for the board phases. A 32-group step is about 0.12 W, about 0.12 A of core current; whether that is enough to see above the sensor's noise is one of the things phase 2 and 3 measure, and a larger bench needs a larger pblock.

### Leakage amplifier (build option `AMP_K`)

Synthesis only (`vivado_vsensor_amp.tcl`, `doc/data/vsensor/impl/amp_survival.csv`, 32-bit bus, 4 load groups): every copy survives, because every copy and its dummy load is DONT_TOUCH.

| K | Data flip-flops in the copies (expected 32 K) | Sink flip-flops (expected K) | Design flip-flops | Design LUTs |
|---|---|---|---|---|
| 1 | 32 | 1 | 3,728 | 3,685 |
| 2 | 64 | 2 | 3,761 | 3,725 |
| 4 | 128 | 4 | 3,827 | 3,803 |
| 8 | 256 | 8 | 3,959 | 3,960 |

Not done: placement, timing and `report_power` of the amplified builds, and the use of the option with the core's write-back bus (the build's bus is a 32-bit LFSR that advances while the load runs). Every k > 1 result is an "amplified build"; headline results are at k = 1.

## Simulation (behavioural delay model: not a measurement)

`fpga/vsensor/sim.sh` runs `tb/tb_vsensor.v` against the whole top level with the delay line, ring, MMCM and XADC replaced
by models. The model says the transition travels `64 + 0.06 x (mV - 1000)` taps (centred line, 60 and 70 for the others) and
puts one tap of noise on it; **the 0.06 taps per mV is an illustrative number chosen here, not a property of the chip**, so
nothing in the bench says what the real sensitivity is. What the bench checks is the logic above the line:

`doc/data/vsensor/sim_tb_vsensor.log`: 137 checks, 0 failures. Covered: HELLO and register read-back; bad CRC, unknown type and bad length give NAK 1, 2 and 3; a soft-triggered capture of 65 words (16 before, 48 after) returns the model positions exactly, with a continuous sample index; a one-tap bubble moves the count by at most one; a +30 mV change after the trigger shows in the capture (64 before, 65 after); a load burst gives the right number of STEP edges, a 200-clock period, an 80-clock high time and a 32-clock `TRIG` pulse; a capture triggered on the STEP rising edge has the STEP level changing exactly at logical word PRE and the trigger flag there; the group clamp holds (10 requested, 4 allowed); the interlock stops the load; period, level and duty sweeps give 200/250/300 clocks, groups 1/2/3 and duty 30/40; the fine phase shift counter; the XADC and ring-oscillator registers follow their models; window statistics over 256 samples give the mean (and a +50 mV change moves it by 3 counts, as the model says it must).

What the bench cannot show: that the CARRY4 line behaves like its model, that the phase shift moves the transition by a tap per 28 ps, that the XADC read-out agrees with the real chip, or that the UART runs at 921.6 kbaud through the board's USB bridge.

## Not yet measured, and not yet built

- Sensitivity, noise floor, bandwidth, linearity, temperature dependence, agreement with an external instrument and
  usefulness against a leaky kernel (REQ-VS-1 to REQ-VS-6): all need the board.
- The tap spacing in picoseconds and the sampling instant that centres the transition: found on the board with
  `vsensor_host.py phase`. The static 90-degree phase is a starting point; the chain length (128 taps) is a guess to be
  checked against the measured tap spacing (about 25 ps per tap is typical for CARRY4 in this speed grade; not measured here).
- A sample rate above 100 MS/s (a second sampling clock and interleaving) is not implemented.
- The sensor beside the BRV32P core (phase 4); the leakage amplifier's own placement, timing and power; the BRV32P site section (`site/`) for this stage.
- The host script was exercised in simulation only through its frame functions and decoder (`vsensor_host.py` has no board run).
- UART at 921.6 kbaud through the board's USB bridge has not been tried; `CLKS_PER_BIT = 868` gives 115200.
