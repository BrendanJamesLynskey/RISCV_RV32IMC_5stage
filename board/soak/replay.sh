#!/usr/bin/env bash
# replay.sh — replay one soak program in simulation: board/soak/replay.sh <log line | record.jsonl | soak_fail/seedN> [--skip-lockstep] [--skip-board]
# Rebuilds the program from its seed and generator configuration, runs it in Spike, on the bare core in lockstep with Spike,
# and through the loader ROM on the board top level with the logged interrupt seed (doc/board_soak.md). Icarus: run only
# while `uptime` shows a load under 6.
set -euo pipefail
exec python3 "$(cd "$(dirname "$0")" && pwd)/replay.py" "$@"
