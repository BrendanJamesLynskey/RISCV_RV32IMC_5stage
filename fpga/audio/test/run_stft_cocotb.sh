#!/usr/bin/env bash
# run_stft_cocotb.sh — the four cocotb benches of the STFT demo's blocks (Icarus): colour map, column buffer + stream,
# tone source, audio front end. Run only while the machine's load is under 6 (the shared-PC rule).
set -euo pipefail
cd "$(dirname "$0")"
for t in cmap wf tone audio; do
  echo "=== $t"
  make -f Makefile.stft T=$t 2>&1 | grep -E "PASS|FAIL|TESTS=|Error|error" | tail -n 12
done
