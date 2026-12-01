#!/usr/bin/env bash
# demo_bug4.sh — the seeded-bug demo: board/soak/demo_bug4.sh [--dry-run] [--yes]
# Loads the soak bitstream with the bug-4 core (commit 1ddd85a), runs seeds 76-78 (expected: match, match, MISMATCH on seed 78,
# rnd_buf[20]), shows the diff and the replay command, then loads the fixed core (0e0b32c) and reruns: 3 match.
# The same entry is `board/demo/demo.py --only BUG`; this wrapper is the short name. Bitstreams: $BRV32P_DEMO_BITS
# (soak_bug4_prefix_1ddd85a.bit, soak_fixed_0e0b32c.bit); how they are built: doc/demo_runbook.md. SW14 up. SRAM only, no flash.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
exec python3 "$HERE/../demo/demo.py" --only BUG "$@"
