#!/usr/bin/env bash
# run_stft_e2e.sh — the whole chain in simulation: the Nexys A7 top level (STFT = 1), the firmware, the PDM microphone
# driven by a sigma-delta tone (or the on-chip tone), the USB stream decoded and compared bit for bit with the integer model,
# and the 720p picture checked by board/stft_frame_check.py. Run only while the machine's load is under 6.
#   fpga/audio/test/run_stft_e2e.sh            scenarios: mic 1 kHz plain build; on-chip tone 3 kHz Xbrvdsp build
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../../.." && pwd)"
B="$HERE/build_e2e"; mkdir -p "$B"
"$ROOT/board/sw/build.sh" stft | tail -n 1
HEX="$ROOT/board/sw/build/stft.hex"
(cd "$HERE/../model" && python3 -c "
import cic_model
bits = cic_model.tone_bits(freq=1000.0, amp=0.5, n_bits=64*2400)
open('$B/bits_1k.txt', 'w').write('\n'.join(str(b) for b in bits) + '\n')
")
FILES=("$ROOT"/rtl/core/*.v "$ROOT"/rtl/cache/*.v "$ROOT"/rtl/bus/*.v "$ROOT"/rtl/periph/*.v "$ROOT/rtl/brv32p_soc.v"
  "$ROOT"/rtl/board/*.v "$ROOT"/fpga/audio/rtl/pdm_mic.v "$ROOT"/fpga/audio/rtl/cic_decim.v "$ROOT"/fpga/audio/rtl/audio_regs.v
  "$ROOT"/fpga/audio/rtl/audio_pwm.v "$ROOT"/fpga/audio/rtl/tone_src.v "$ROOT"/fpga/audio/rtl/tone_rom.v "$ROOT/tb/tb_stft_top.v")
if [ "${SIM:-iverilog}" = verilator ]; then
  # about 100 times faster than Icarus (the shared-PC rule: a Verilator build is a heavy job, take a slot)
  "${VERILATOR:-verilator}" --binary --timing -Wno-fatal -Wno-lint -Wno-style --top-module tb_stft_top -DHEX="\"$HEX\"" -DWAKE=4000 \
    -I"$ROOT/rtl/pkg" -I"$ROOT/rtl/core" -O3 --x-assign fast --x-initial fast -j 2 --Mdir "$B/vobj" -o vtb "${FILES[@]}" > "$B/verilator.log" 2>&1 \
    || { tail -n 20 "$B/verilator.log"; exit 1; }
  SIMRUN=("$B/vobj/vtb")
else
  iverilog -g2005 -DHEX="\"$HEX\"" -DWAKE=4000 -o "$B/tb.vvp" -I "$ROOT/rtl/pkg" -I "$ROOT/rtl/core" "${FILES[@]}"
  SIMRUN=(vvp -n "$B/tb.vvp")
fi
fail=0
echo "=== A: microphone path, 1 kHz sigma-delta tone, plain RV32IMC build (all switches down)"
"${SIMRUN[@]}" +bits="$B/bits_1k.txt" +sw=0000 +nfr=10 +out="$B/mic_plain" | tee "$B/mic_plain.log" | grep -E "k0|TB"
k0=$(grep -o 'k0 [0-9]*' "$B/mic_plain.log" | head -n1 | cut -d' ' -f2)
python3 "$HERE/check_stft_e2e.py" "$B/mic_plain" --bits "$B/bits_1k.txt" --k0 "$k0" --tone-hz 1000 --expect-xbrvdsp 0 || fail=1
python3 "$ROOT/board/stft_frame_check.py" "$B/mic_plain_picture.ppm" --tone-hz 1000 --newest 16 --json "$B/mic_plain_frame.json" || fail=1
echo "=== B: on-chip tone 3 kHz (SW1 up, SW5:3 = 4), Xbrvdsp build (SW0 up)"
"${SIMRUN[@]}" +sw=0023 +nfr=12 +out="$B/tone_dsp" | tee "$B/tone_dsp.log" | grep -E "k0|TB"
python3 "$HERE/check_stft_e2e.py" "$B/tone_dsp" --tone-hz 3000 --expect-xbrvdsp 1 || fail=1
python3 "$ROOT/board/stft_frame_check.py" "$B/tone_dsp_picture.ppm" --tone-hz 3000 --newest 20 --json "$B/tone_dsp_frame.json" || fail=1
echo "=== C: the CQT view (SW9 up), on-chip tone 500 Hz (SW5:3 = 1), Xbrvdsp build"
"${SIMRUN[@]}" +sw=020B +nfr=12 +out="$B/cqt_dsp" | tee "$B/cqt_dsp.log" | grep -E "k0|TB"
python3 "$HERE/check_stft_e2e.py" "$B/cqt_dsp" --cqt --tone-hz 500 --peak-tol-hz 30 --expect-xbrvdsp 1 || fail=1
python3 "$ROOT/board/stft_frame_check.py" "$B/cqt_dsp_picture.ppm" --cqt --tone-hz 500 --newest 12 --json "$B/cqt_dsp_frame.json" || fail=1
[ $fail = 0 ] && echo "STFT E2E ALL PASS" || { echo "STFT E2E FAILED"; exit 1; }
