# Real-time STFT and CQT on BRV32P: microphone, Xbrvdsp FFT, VGA waterfall and USB viewer (D2b)

A live spectrogram of the Nexys A7-100T's PDM microphone, computed by the BRV32P core itself. The hardware turns the
microphone into samples; the core runs a windowed FFT every 3.3 ms, in plain RV32IMC or with the Xbrvdsp extension
(switch-selectable while it runs), and a small display engine draws a scrolling waterfall at 1280x720 and streams the
same frames to a laptop over the USB serial port. A constant-Q view (musical, 12 bins per octave) shares everything.

**Status labels used below.** *Specified* = written before any of it was simulated or measured (section 1, 30 Nov
2026). *Simulated* = checked in Icarus on the board's top level with the real firmware. *Not on the board* = nothing in
this document has been run on the Nexys A7 yet; the main session loads it.

## 1. Requirements (specified before it was built)

Fixed by the existing hardware: the core clock is 50 MHz; the microphone clock is 2.5 MHz; the CIC decimates by 64.

| ID | Requirement | How it is checked |
|---|---|---|
| R1 | Sample rate 50 MHz / 20 / 64 = **39,062.5 Hz**, exactly (the mic clock is 2.5 MHz) | `tone_src`/CIC models match the RTL bit for bit; `cic_decim` unchanged from D2 |
| R2 | STFT: **N = 512**, **hop = 128**, periodic Hann window, complex radix-2 FFT in Q15, 9 stages each halving. Bin spacing **76.294 Hz**; 128 bins shown, 0 to 9.766 kHz; window 13.1 ms; frame period 3.277 ms = **305.2 frames/s** | model and firmware constants; the stream's frame count per simulated second |
| R3 | **Latency, newest sample to a committed column: <= 5 ms with Xbrvdsp** (the frame's work plus the wait for the next sample pair). Add the display scan (<= one picture, 16.7 ms) and the sound-to-screen total is **<= 25 ms**. The window is centred 6.5 ms before its newest sample (this is the analysis delay, not latency) | the firmware's own readout (cycles from the newest sample's arrival to the commit); the board loopback in `doc` section 8 |
| R4 | **No dropped frames** at 305 frames/s in the Xbrvdsp build, indefinitely (the ring holds 1024 samples = 26 ms; a frame must be started within that) | the DROPPED counter stays 0 in the long simulation; on the board by reading it |
| R5 | **Cycle budget** per frame = 128 x 1280 = **163,840 cycles**. Xbrvdsp: **<= 60 %** of it (<= 98,304 cycles). Plain: *no target*; the plain figure is reported as measured, and if it is above 100 % the display shows dropped frames, which is the point of the extension | `mcycle` around the frame in the firmware and the marks in `run_stft.sh` |
| R6 | **Display (1280x720 at 60 Hz):** a scrolling spectrogram (waterfall), frequency vertical (bin 0 at the bottom, 4 px per bin), 512 columns of 2 px, newest at the right, oldest at the left; **inferno colour map** (perceptual, dark floor, no neon); axis labels in kHz (0 to 8) with tick marks every kHz; a time axis; a colour bar; a marker at the peak bin; text readouts: **peak frequency (Hz) and bin, level, build (PLAIN or XBRVDSP), cycles per frame, CPU load %, frames per second, latency, dropped frames, clip count, source (MIC, TONE, CHIRP)** | the picture dumped from the simulation and checked by `board/stft_frame_check.py` (axes, text, ticks, colour bar, peak line); on the board by the same script on a capture-card frame |
| R7 | **Accuracy against numpy** (float FFT of the same windowed frame, same 1/N scale): on tones, two tones and a chirp, every bin whose reference magnitude is >= 16 counts (>= 54 dB below a full-scale tone's bin) has its level within **1.0 dB**; the peak frequency of a tone within **5 Hz** (parabolic interpolation on the levels; 1 bin = 76.3 Hz). The firmware (both builds) equals an integer Python model **bit for bit**; the two builds equal each other | `fpga/audio/model/stft_model.py`, `fpga/audio/fw/run_stft.sh` (core, Icarus, Spike lockstep when available) |
| R8 | **Quantisation and gain:** the level byte is 16 log2(m) in 1/16-octave steps (0.376 dB), scaled to 0..255 over ~72 dB; an input gain of x1..x128 by switch, saturating; a **clip counter** counts samples within 0.2 dB of full scale | model; `test_stft_audio.py` (clip counter) |
| R9 | **USB stream** over the board's UART at **1 Mbaud**, 8N1, one frame per column: 143 bytes (sync, 12-byte header, 128 levels, checksum); the line is busy <= 45 % at 305 frames/s; frames are produced by a hardware serialiser (the core does no per-byte work) | `test_stft_wf.py` (decoded frame equals the column); the end-to-end simulation decodes the frames |
| R10 | **Test sources without a speaker:** an on-chip NCO + sigma-delta modulator in place of the mic at the CIC input: 8 fixed frequencies, a repeating chirp 200 Hz to 8 kHz, amplitude -6 dBFS; the live microphone is the default | `test_tone_src.py` bit-exact against `tone_model.py`; end-to-end simulation |
| R11 | **Block RAM:** the whole design <= **70 of the 135 RAMB36** (SRAM 32, waterfall 16, caches, text, ring); the 128 KB SRAM stays | Vivado utilisation report |
| R12 | **Timing:** the 50 MHz core clock and the 74.25 MHz pixel clock meet their constraints (WNS >= 0) in one bitstream | Vivado timing report |
| R13 | **CQT view** (SW9): **12 bins per octave, 5 octaves, A2 (110 Hz) to G#7 (3322 Hz), 60 bins**, Q = 16.8, **update every 512 samples = 76.3 per second**; a Brown-Puckette sparse kernel (kernel entries below 0.54 % of the peak dropped) applied to one 512-point FFT per octave, the lower octaves decimated by 2 from the one above (an 11-tap Q15 FIR) so that one kernel serves all; the kernel products by `dmac`; note names on the axis; the same cycle-and-load readout. Budget per frame 512 x 1280 = **655,360 cycles**; Xbrvdsp **<= 80 %**; plain as measured | `fpga/audio/model/cqt_model.py` |
| R14 | **CQT accuracy** against an independent float reference (the same kernels summed directly in the time domain on float, decimated signals, no FFT, no sparsity, no fixed point): on tones and a chord, every bin within **40 dB** of the frame's peak within **1.5 dB**; the peak bin is the right one and its frequency within **1.5 %**; the firmware equals the integer model bit for bit | `cqt_model.reference`, `run_stft.sh` |
| R15 | **Viewer:** `board/stft_viewer.py` shows both views live from the USB port with the same readouts, no monitor needed | simulation stream replayed through it |
| R16 | **Mutants that must fail:** bit-reversal off; window missing; Q15 overflow (no halving; and the saturating gain without its saturation) | `MUT=... run_stft.sh` exits non-zero |

**Not claimed.** The microphone's own accuracy (an ADMP421 has its own response and noise); the speaker-to-mic acoustic
path; any number measured on the board (none yet); that the plain build is "too slow" (it is only so if the measured
load says so); a real-input FFT optimisation (the imaginary part is zero, so a 256-point complex FFT could do the work:
both builds forgo this, and the ratio between them does not depend on it); sub-1 dB accuracy on bins within 54 dB of the
floor, where the quantisation of a Q15 FFT dominates; CQT bins below 110 Hz; HDMI (the Nexys A7 has no HDMI output: see
section 6).

