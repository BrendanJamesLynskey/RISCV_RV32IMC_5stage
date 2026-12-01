#!/usr/bin/env bash
# run_stft_harness.sh — the STFT check of the test harness on the simulation target (REQ-TH-15, doc/test_harness.md):
# the Nexys A7 top level with STFT = 1 and HARNESS_EN = 1; all switches physically down; the host's harness frame (built by
# board/harness/harness.py) sets SW0 (Xbrvdsp), SW1 (on-chip tone) and SW5:3 = 4 (3 kHz); the stream's peak frequency must be
# the commanded tone to within one bin (76.3 Hz) and the stream must match the integer model bit for bit (check_stft_e2e.py).
# The same check on the board is tests/harness/test_shared.py --target board (the stream read from the STFT port).
# Run only while the machine's load is under 6 (Icarus, one process; the picture is skipped by stopping after the frames).
#   fpga/audio/test/run_stft_harness.sh [tone_code]      tone_code = SW5:3 (default 4 = 3 kHz)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../../.." && pwd)"
B="$HERE/build_e2e"; mkdir -p "$B"
CODE="${1:-4}"
declare -A HZ=([0]=250 [1]=500 [2]=1000 [3]=2000 [4]=3000 [5]=4000 [6]=6000 [7]=8000)
"$ROOT/board/sw/build.sh" stft | tail -n 1
HEX="$ROOT/board/sw/build/stft.hex"
FILES=("$ROOT"/rtl/core/*.v "$ROOT"/rtl/cache/*.v "$ROOT"/rtl/bus/*.v "$ROOT"/rtl/periph/*.v "$ROOT/rtl/brv32p_soc.v"
  "$ROOT"/rtl/board/*.v "$ROOT"/fpga/audio/rtl/pdm_mic.v "$ROOT"/fpga/audio/rtl/cic_decim.v "$ROOT"/fpga/audio/rtl/audio_regs.v
  "$ROOT"/fpga/audio/rtl/audio_pwm.v "$ROOT"/fpga/audio/rtl/tone_src.v "$ROOT"/fpga/audio/rtl/tone_rom.v "$ROOT/tb/tb_stft_top.v")
iverilog -g2005 -DHARNESS -DHEX="\"$HEX\"" -DWAKE=4000 -o "$B/tb_h.vvp" -I "$ROOT/rtl/pkg" -I "$ROOT/rtl/core" "${FILES[@]}"
# SW0 + SW1 + SW5:3 = CODE, set through one SW_OVR write: value << 16 | mask
FRAME=$(python3 - "$CODE" <<'PY'
import sys
sys.path.insert(0, "board/harness")
import harness
code = int(sys.argv[1])
sm, sv, _, _ = harness.parse_switches(f"SW0=1,SW1=1,SW5:3={code}")
print(harness.frame(harness.OP_WRITE, harness.REGS["SW_OVR"], sv << 16 | sm).hex())
PY
)
echo "harness frame: $FRAME"
vvp -n "$B/tb_h.vvp" +sw=0000 +nfr=12 +hframe="$FRAME" +out="$B/harness_tone" | tee "$B/harness_tone.log" | grep -E "k0|TB"
python3 "$HERE/check_stft_e2e.py" "$B/harness_tone" --tone-hz "${HZ[$CODE]}" --peak-tol-hz 76.3 --expect-xbrvdsp 1
