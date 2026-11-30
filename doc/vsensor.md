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

@@PLACEMENT@@

## Results of the Vivado 2025.2 build

@@VIVADO@@

## Simulation (behavioural delay model: not a measurement)

`fpga/vsensor/sim.sh` runs `tb/tb_vsensor.v` against the whole top level with the delay line, ring, MMCM and XADC replaced
by models. The model says the transition travels `64 + 0.06 x (mV - 1000)` taps (centred line, 60 and 70 for the others) and
puts one tap of noise on it; **the 0.06 taps per mV is an illustrative number chosen here, not a property of the chip**, so
nothing in the bench says what the real sensitivity is. What the bench checks is the logic above the line:

@@SIMRESULT@@

## Not yet measured, and not yet built

- Sensitivity, noise floor, bandwidth, linearity, temperature dependence, agreement with an external instrument and
  usefulness against a leaky kernel (REQ-VS-1 to REQ-VS-6): all need the board.
- The tap spacing in picoseconds and the sampling instant that centres the transition: found on the board with
  `vsensor_host.py phase`. The static 90-degree phase is a starting point; the chain length (128 taps) is a guess to be
  checked against the measured tap spacing (about 25 ps per tap is typical for CARRY4 in this speed grade; not measured here).
- A sample rate above 100 MS/s (a second sampling clock and interleaving) is not implemented.
- The sensor beside the BRV32P core (phase 4) and the use of the leakage amplifier with the core's write-back bus.
- The host script was exercised in simulation only through its frame functions and decoder (`vsensor_host.py` has no board run).
- UART at 921.6 kbaud through the board's USB bridge has not been tried; `CLKS_PER_BIT = 868` gives 115200.
