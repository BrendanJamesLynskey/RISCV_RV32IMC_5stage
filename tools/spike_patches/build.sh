#!/usr/bin/env bash
# build.sh - build Spike with the patches in this directory and install it next to (not over) the stock one.
#   tools/spike_patches/build.sh [SRC_CLONE_DIR [PREFIX]]
# SRC_CLONE_DIR: a riscv-isa-sim checkout at the revision the CI uses (SPIKE_REV in .github/workflows/ci.yml) with
# its submodule; default ~/.local/src/spike-soak-build. PREFIX default ~/.local/opt/spike-soak.
# Run it under: systemd-run --user --scope -p MemoryMax=4G nice -n 5 (and only while the load is under 6).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="${1:-$HOME/.local/src/spike-soak-build}"
PREFIX="${2:-$HOME/.local/opt/spike-soak}"
cd "$SRC"
for p in "$HERE"/*.patch; do git apply --check "$p" 2>/dev/null && git apply "$p" || echo "skipping $p (already applied?)"; done
mkdir -p build && cd build
../configure --prefix="$PREFIX" --with-boost=no
make -j3
make install
touch "$PREFIX/PATCHED_single_hart_reservation"      # board/soak/sc_quantum.py is_patched() looks for this
