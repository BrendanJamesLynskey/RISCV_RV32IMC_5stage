#!/usr/bin/env bash
# run_rvc_reserved.sh — exhaustive check of compressed_decoder's illegal_c against the RV32C tables
# (all 49,152 compressed encodings: reserved ones must be illegal, HINTs legal). Needs iverilog.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
B="$HERE/build"; mkdir -p "$B"
iverilog -g2012 -o "$B/tb_rvc_reserved.vvp" "$HERE/tb_rvc_reserved.v" "$ROOT/rtl/core/compressed_decoder.v"
vvp -n "$B/tb_rvc_reserved.vvp" | grep -E '^[0-9a-f]{4} [01]$' > "$B/dump.txt"
python3 "$HERE/check_rvc_reserved.py" "$B/dump.txt"
