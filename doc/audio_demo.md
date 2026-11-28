# DSP audio on BRV32P: the microphone path, with and without the extensions

The audio stage of the interview demo: the on-board PDM microphone, a CIC decimator in hardware, a sample FIFO the
core reads, a FIR filter in software, and a capped PWM out to the audio jack. A switch will pick plain RV32 code or
the DSP extension (`dmac.lp`, the address generators), and the 7-segment display will show cycles per sample.

**What is done:** the hardware blocks and the firmware, in simulation (the cocotb bench, the end-to-end run, the
cycle counts). **What is not done:** the board. Nothing here is on the Nexys A7 yet, no audio was heard, and the
hook into the SoC is not written (the board build, D0, owns the top level). The numbers below are simulation.

| Where | What |
|---|---|
| `fpga/audio/rtl/pdm_mic.v` | the mic clock (2.5 MHz) and the sampler |
| `fpga/audio/rtl/cic_decim.v` | 4th-order CIC, decimate by 64 |
| `fpga/audio/rtl/audio_regs.v` | FIFO, status, gain (capped), control |
| `fpga/audio/rtl/audio_pwm.v` | the open-drain PWM |
| `fpga/audio/rtl/audio_subsystem.v` | the four wired together, with the pins |
| `fpga/audio/model/cic_model.py` | the bit-exact Python model; a sigma-delta encoder for test tones |
| `fpga/audio/test/` | the cocotb bench (`make -C fpga/audio/test`) |
| `fpga/audio/fw/` | `audio_fir.c` (the sample loop and two kernels), `gen_audio_data.py`, `run_fir.sh` |

## The blocks, and why

**Mic clock.** `M_CLK` is 100 MHz ÷ 40 = 2.5 MHz at exactly 50 % duty (the part wants 1.0 – 3.25 MHz, 40 – 60 %).
`M_LRSEL` is tied low, so the mic puts its data out on the clock's high phase and the FPGA samples on the rising
edge. With the enable low the clock stops and the mic sleeps. After the enable rises the mic takes 20 ms to wake, so
the sampler discards everything for that long (a parameter, `WAKE`; the bench shortens it).

**CIC decimator.** The mic's output is a 1-bit stream at 2.5 Msample/s whose density of ones is the signal
(a sigma-delta modulator's output). Averaging and decimating it is what turns it into audio. A CIC does it with no
multipliers: N integrators at the high rate, a decimation by R, N combs at the low rate. N = 4, R = 64 gives
2.5 MHz ÷ 64 = **39.0625 kHz** samples. The gain is R^N = 2^24, so the registers are 1 + 4 × 6 = 25 bits wide; they
are allowed to wrap, because the combs undo the wrapping (Hogenauer): the answer is exact as long as the final width
holds the true range. The output is the top 16 bits (`>> 9`, saturated). Four stages, not three: a 2nd-order
modulator's shaped noise needs a filter of order at least 3, and the 4th adds margin for little cost.

**FIFO and registers.** 16 samples deep, so the core has 16 × 25.6 µs = 410 µs of slack before it drops a sample (the
overflow flag is sticky and cleared by a write). One register file, memory-mapped (eight words reserved, four used:
DATA pops, STATUS, GAIN, CTRL). It has no bus of its own: the board top level will put it behind the SoC's peripheral
bridge, like the GPIO and UART.

**PWM, and the output rules.** `AUD_PWM` is open drain with a 1.3 kΩ pull-up on the board, so the FPGA may drive 0
or release the pin and never drive 1; the module has no "output value" at all, only `aud_pwm_low` (the top level
does `assign AUD_PWM = aud_pwm_low ? 1'b0 : 1'bz`). `AUD_SD` (amplifier on, active high) resets low and follows the
CTRL bit, and with it off the pin is released. A 10-bit PWM at 100 MHz is a 97.7 kHz carrier, well above the board's
low-pass filter; the duty is held within 1 – 1022 of 1024 so the pin is never stuck.

**Hearing safety.** The gain is an amplitude `g / 256`. It resets to 16 (−24 dBFS) and a write above 64
(−12 dBFS) stores 64: no software can raise it past the cap. The bench writes values up to `0xFFFFFFFF` and checks.

## What was verified

`make -C fpga/audio/test` (Icarus, cocotb 2.0.1), six tests, all passing:

| Test | What it checks |
|---|---|
| `reset_state` | mic off, amp off, pin released, gain 16, `M_LRSEL` low |
| `gain_cap` | writes of 10, 64, 65, 255, 0x100, 0xFFFFFFFF, 0, 16 read back as 10, 64, 64, 64, 64, 64, 0, 16 |
| `pwm_open_drain` | the pin's released fraction of a period matches the duty for four sample values (within 2 counts); amp off means released |
| `fifo_overflow_order` | 16 kept in order, overflow set and cleared, an empty read returns 0 |
| `wake_and_clock` | no sample before the wake time; then one every 40 clocks (2.5 MHz) |
| `tone_end_to_end` | a 1 kHz tone, sigma-delta encoded in Python, through the RTL: the sampled bits are exactly the stream the source drove, the decimator output equals `cic_model.py` **bit for bit**, the FIFO returns the same samples, the spectrum peaks at 1 kHz with SNR 33 dB, the amplitude is right |

The 33 dB is what the test's own 2nd-order encoder and 256-point window give; it is not a measure of the board's
microphone. The model is what the bench trusts; the model itself was checked only by this agreement and the spectrum.

## The firmware: one sample loop, two kernels

`audio_fir.c` has one `sample_loop` (the one the demo runs per sample): put the new sample in a ring written twice
(TAPS apart, so the last TAPS samples are always contiguous), filter, store. The kernel is a compile-time constant in
each of the two copies, so the loop is the same code and only the filter differs.

- **Plain:** a C loop over 32 taps, Q15, rounded and saturated.
- **Xbrvdsp:** the window starts at the ring's oldest sample. `lw.a` loads two Q15 samples as one aligned word, so for
  an odd start the code begins one sample early against a copy of the taps shifted by one (the extra products are
  with zeros), exactly the trick of `fir_q15_dmac` in `doc/dsp_extension.md` step 3. Then `dmac` does two taps per
  instruction and `dmac.lp` closes the loop in hardware; the result is rounded and saturated by one instruction
  (`acc_rdh15`).

The input is a synthetic PDM tone (1 kHz plus 9 kHz) decimated by the model, and the expected output is computed in
Python with the same rounding. Both kernels reproduce it exactly (`run_fir.sh`, Icarus, 160 samples, 32 taps):

| Kernel | Cycles per sample (warm caches) | Cold |
|---|---|---|
| Plain RV32IMC | **287.2** | 290.7 |
| Xbrvdsp (`lw.a`, `dmac.lp`) | **89.7** | 90.7 |
| Speed-up | **3.20×** | |

That is 9.0 cycles per tap for plain, 2.8 for Xbrvdsp; the ring bookkeeping and the call are included, which is why
the Xbrvdsp figure is above the 3.19 per tap of `doc/dsp_extension.md` (that one has no sample loop).

**Real time.** At 39.0625 kHz a sample has 2560 clocks at 100 MHz, or about 1600 at the core's 62 MHz. Both kernels
fit with room to spare for a 32-tap filter, so the demo's difference is the cycles on the 7-segment display and the
free time left over, not whether it works: with Xbrvdsp the core is busy about 6 % of the time, plain about 18 %
at 62 MHz. The extension would show in the audio only with a much longer filter (at the per-tap figures above and ignoring the fixed
overhead, about 180 taps plain and 570 with Xbrvdsp before the core is 100 % busy at 62 MHz). Say that plainly at an interview rather than claim the audio sounds better.

Both kernels are also checked against Spike, instruction by instruction: `run_fir.sh` runs the lockstep when
`SPIKE` (and `XBRVDSP_LIB`, the extension's Spike model) are set, and the run above matched all 111,962 retired
instructions. The first lockstep run found a firmware bug the output check had missed: only part of the ring was
zeroed, and the odd-start Xbrvdsp window reads the 4-entry pad past the two copies. The extra products are with zero
taps, so the output was right, but the register values came from uninitialised memory (Spike starts with zeros, the
RTL's memory does not). The whole ring is now zeroed, which costs about one cycle per sample in this table.

## How it hooks into the board build (D0 / D5)

1. Instantiate `audio_subsystem` in the board top level with the 100 MHz clock (or the core's clock, with `HALF`
   changed to keep 2.5 MHz) and the SoC's reset.
2. Map `addr`, `wr`, `wdata`, `rd`, `rdata` behind a peripheral-bridge slot (one cycle read latency; `rdata` is valid
   the cycle after `rd`).
3. Pins from `Nexys-A7-100T-Master.xdc`: `M_CLK` J5, `M_DATA` H5, `M_LRSEL` F5, `AUD_PWM` A11, `AUD_SD` D12, all
   LVCMOS33. `AUD_PWM` is `assign AUD_PWM = aud_pwm_low ? 1'b0 : 1'bz;`.
4. Firmware: poll STATUS, pop DATA (a read of word 0), filter, and write the result to word 0 (a write sets the PWM
   level: the two directions of the word do different things). One switch picks the kernel, one picks filter or
   bypass; cycles per sample come from `mcycle` around the filter.
5. Start with the lowest volume and the amp off; enable the amp (CTRL bit 1) only after the mic is running.

## Say it at an interview

- A PDM mic is a 1-bit sigma-delta converter; the decimator is a filter that trades the sample rate for bits.
- A CIC needs no multipliers, and wraps on purpose.
- The two kernels read the same ring and give the same bits; the extension changes the time, not the answer.
- What was measured: 287 → 90 cycles per sample in simulation; what was not: anything on the board.
