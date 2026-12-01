# Board evidence: logs and captures from the Nexys A7-100T

Every file here is a record of a run on the real board (Nexys A7-100T, 50 MHz core clock, bitstream loaded into the
FPGA's SRAM over JTAG, nothing written to flash), copied unchanged except where a row says it is an extract. The
documents that quote the numbers cite these files. A bitstream is not committed (3.8 MB each, rebuilt by the scripts
named below), so each row says which build produced the run, as far as it was recorded when the run was made.

The logs hold no personal data: the host paths and the serial device name of the cable were not in them.

## 30 Nov 2026 (`2026-11-30/`)

| File | What it shows | Build that produced it |
|---|---|---|
| `d0_board_uart_2026-11-30.log` | The bring-up program's UART output: `BRV32P up`, then crc32 32,902 cycles / 31,245 instructions, fir 17,169 / 14,860, div 4,838 / 587, all equal to the simulation's counts (REQ-FPGA-4). Read from the UART at 115200 baud. | Bring-up bitstream of `scripts/vivado_board.tcl` (`board/sw/bringup.c` inside it). The commit is not in the log. |
| `d3_board_kem_seed1_cold_2026-11-30.json` | ML-KEM-512 on the board, `host.py --seed 1` from a fresh load: KeyGen 1,289,817, Encaps 1,311,253, Decaps 1,397,493 core cycles (`mcycle`), equal to an Icarus run of the same RTL and firmware (REQ-EXT-5). | `kem_ext` (Xbrvdsp) build at main d9138f3. |
| `d3_board_kem_seed1_2026-11-30.json` | The same exchange run again without a fresh load: Decaps 1,397,462 (predictor and caches start warm, so the counts move by up to a few hundred cycles). | The same image. |
| `d6_board_uart_good_2026-11-30.log` | Secure boot, genuine image: `secboot: hash 411899a0 cycles 0000c32b BOOT`, then the application's `running` and `DONE` (REQ-SEC-1). | `fpga/secboot/vivado_secboot.sh good`, from main 6bd9eb8 (PR #62). |
| `d6_board_uart_tampered_2026-11-30.log` | Secure boot, one bit of the image flipped (bit 3 of application byte 500): `secboot: hash 94849c7a cycles 0000c32b REFUSED`, and nothing more. The ROM's cycle count is the same, 0xc32b. | `fpga/secboot/vivado_secboot.sh tampered`, same base. |
| `board_600d_flash_1600.jpg`, `board_banner_noflash_1600.jpg` | Photographs of the board in the genuine-image secure-boot run: the first after the application's start (it writes `600d` to the display, `doc/secure_boot.md`), the second in banner mode (SW15 up, `brU32P`) with the two RGB LEDs green. | As the two rows above. |
| `d1_dashboard_capture_2026-11-30.png` | A frame grab of the board's VGA output through the capture chain, dashboard build: the cycle-cause bar, IPC 0.868, mispredict rate 3.1 %, the IPC history (REQ-SEC-3). The PROGRAM line is blank in this frame, and the frame does not say which menu benchmark was running. | Dashboard build with `board/sw/menu.c`, commit 93f4511 as recorded on 29 Nov (timing met, `doc/board_bringup.md`). The capture's own bitstream hash was not recorded. |

The STFT frame grab of 30 Nov (plain build) is `site/img/stft_capture_2026-11-30.png`, read in `doc/stft_demo.md`; the chirp frame grab of 1 Dec is also `site/img/stft_xbrvdsp_chirp_2026-12-01.png`.

## 1 Dec 2026 (`2026-12-01/`)

| File | What it shows | Build that produced it |
|---|---|---|
| `d7_board_*_2026-12-01.log` (14 files) | Constant time on the board (REQ-SEC-4). `fpga/kem/host.py --direction board-keygen --seed N`, with and without `--tamper` (one ciphertext byte, offset 100, XOR 0x5A, with a valid frame CRC). Seed 1 was run twice each way (`valid`, `valid2`, `tampered`, `tampered2`); seeds 2 to 6 once each way (`seedN`, `seedN_tampered`): 6 keys, 14 runs. Each log ends with the board's core cycles for KeyGen and Decaps and either `shared secrets MATCH` (valid) or `implicit rejection ... PASS` (tampered). Summary table in `doc/constant_time.md`. | `kem_ext` build at main d9138f3 (the full Vivado bitstream, sha256 prefix 8556b4fcde87cc5d), loaded afresh over JTAG before every run, so each run starts with a cold predictor and cold caches. |
| `stft_xbrvdsp_chirp_2026-12-01.png` (the headline picture), `stft_xbrvdsp_tone251_2026-12-01.png`, `stft_xbrvdsp_mic_2026-12-01.png` | Frame grabs of the STFT demo's VGA output through the capture chain, Xbrvdsp build (`doc/stft_demo.md`). Chirp (SW0, SW1, SW2 up): 122,699 cycles per frame, CPU 75 %, 305 frames a second, latency 2.4 ms, 0 dropped; the chirp sweeps about 2 to 6 kHz across the 1.7 s window. Tone 251 Hz (SW0, SW1): 123,543 cycles, 74 %, 0 dropped. Microphone (SW0): 121,475 cycles, 74 %, 305 frames a second, 2.4 ms, 0 dropped. The cycle figures are read by eye from the on-screen readout, which the firmware draws from `mcycle`. | STFT build (`STFT=1`, Xbrvdsp) from branch `stft-labels` commit 4135e48: main plus the one-line firmware change that moves the LOUD and QUIET labels right of the colour bar (`board/sw/stft.c`, now in main with this change). The bitstream hash was not recorded. |
| `d1_dashboard_capture_2026-12-01.png` | A frame grab of the dashboard on the board's VGA output: IPC 0.868, mispredict rate 3.1 %, and the PROGRAM line now reads `FIR 32 TAP` (blank in the 30 Nov grab; the cause of that blank was not established). | `dash.bit` built from main 3fb66db. |
| `d6_board_uart_good_2026-12-01.log`, `d6_board_uart_tampered_2026-12-01.log` | Secure boot run again through `board/demo/demo.py`: genuine image `secboot: hash 411899a0 cycles 0000c32b BOOT` then `secboot app: running`; tampered image `hash 94849c7a cycles 0000c32b REFUSED`. **Transcribed by hand** from the run's output (two or three lines each, with a comment line saying so), not raw captures. The UART is read from just before the JTAG load, because the ROM prints at configuration. Same hashes and ROM cycle count as 30 Nov. | Bitstreams from main 3fb66db. |
| `soak_overnight_2026-12-01_summary.txt` | **An extract** of the soak host's log of the overnight run (30 Nov to 1 Dec): the start lines, the first progress block, the 12 MISMATCH records with their first differing words, and the last progress block at 09:08 on 1 Dec (431,650 programs; 21,704,666,473 instructions; 83,973,246,889 cycles; 19,538,677 interrupts; 12 mismatches, all in the `amo` configuration; 0 hangs, 0 errors). The first line gives the size, line count and sha256 of the full log (16.9 MB, 51,824 lines), which stays on the host. The soak host counts programs, instructions, cycles and interrupts from the loader's replies, which the board measures. | Soak bitstream of `board/soak/vivado_soak.sh` with the core fix of commit 0e0b32c (WNS +0.565 ns at 50 MHz); `board/soak/soak.py`, Spike as in `doc/board_soak.md`. |

## What these files do not show

* The run logs do not carry the bitstream's hash or the commit, so the build column is from the notes written at the
  time, not from the logs.
* The STFT readings of 1 Dec are one frame each, read from the screen; the build's bitstream hash was not recorded.
* The D7 runs are the Xbrvdsp build only, six keys, one tampered byte each; the reference-C build has not been run on
  the board.
* Power and electromagnetic leakage are not measured anywhere on the board (`doc/constant_time.md`).
