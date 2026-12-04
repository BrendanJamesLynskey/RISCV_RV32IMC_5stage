#!/usr/bin/env bash
# run_embench.sh — Embench IoT 1.0 on BRV32P in RTL simulation: fetch the pinned
# Embench tree and a C library into build/, link this directory's board and
# chip configurations into it, build every benchmark with Embench's own
# build_all.py, run each on the Verilator testbench through Embench's own
# benchmark_speed.py (target module run_brv32p.py), and compute the size score
# with benchmark_size.py. embench_report.py then writes the per-benchmark table.
#
# Usage: tests/embench/run_embench.sh [speed] [size] [cpi]     (default: speed size)
#   cpi: also the CPI breakdown of every benchmark's timed window (CPI=1 run_one.sh,
#        three at a time); the cycle counts must equal the speed run's
#   CHIP=brv32p-b  the speed build for the B extension (-march rv32imac_zicsr_zba_zbb_zbs; chips/brv32p-b); CHIP=brv32p-bz adds Zcb and
#        Zicond (chips/brv32p-bz); EMB_BUILD=<dir>
#        keeps its results apart from the default build's (default: tests/embench/build)
# Needs: riscv64-unknown-elf-gcc, Verilator (tests/bench/sim.sh; a heavy job:
#        take a slot first); the size score's pyelftools (0.31) is installed
#        into a venv in build/ if python3 lacks it.
# Embench is GPL-3.0: it is fetched into build/ and nothing of it is copied
# here. Its benchmarks need a C library and libm (newlib-nano, as the Embench
# reference build): the Ubuntu cross-compiler has none, so the newlib-nano
# 4.5.0 headers and rv32imc/ilp32 libraries are taken from the pinned xPack
# GCC 13.4.0-1 release (rv32imc is the closest multilib to rv32imac; the
# libraries use no atomics). The benchmarks themselves are compiled by
# riscv64-unknown-elf-gcc with the flags in config/riscv32/chips/brv32p.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
steps=("$@"); [ ${#steps[@]} -eq 0 ] && steps=(speed size)
EMBENCH_REPO="https://github.com/embench/embench-iot.git"
EMBENCH_TAG="embench-1.0"
EMBENCH_COMMIT="0466a18e4f6b47e19598d7c6ba72916d54b68f65"
XPACK_URL="https://github.com/xpack-dev-tools/riscv-none-elf-gcc-xpack/releases/download/v13.4.0-1/xpack-riscv-none-elf-gcc-13.4.0-1-linux-x64.tar.gz"
XPACK_SHA256="2f669492e131906f21641de3ed5cb808d17eff2716b551c73651fe6650565a5f"
E="$ROOT/build/embench-iot"
X="$ROOT/build/xpack"
XL="$X/xpack-riscv-none-elf-gcc-13.4.0-1/riscv-none-elf"
B="${EMB_BUILD:-$HERE/build}"
CHIP="${CHIP:-brv32p}"
mkdir -p "$B"

# 1. Embench, pinned
[ -d "$E/.git" ] || git clone -q "$EMBENCH_REPO" "$E"
[ "$(git -C "$E" rev-parse HEAD)" = "$EMBENCH_COMMIT" ] || git -C "$E" checkout -q "$EMBENCH_TAG"
[ "$(git -C "$E" rev-parse HEAD)" = "$EMBENCH_COMMIT" ]
# 2. newlib-nano headers and libraries from the pinned xPack release
if [ ! -f "$XL/lib/rv32imc/ilp32/libm.a" ]; then
  mkdir -p "$X"
  curl -sSL -o "$X/xpack.tar.gz" "$XPACK_URL"
  echo "$XPACK_SHA256  $X/xpack.tar.gz" | sha256sum -c -
  P=xpack-riscv-none-elf-gcc-13.4.0-1/riscv-none-elf
  tar -C "$X" -xzf "$X/xpack.tar.gz" "$P/include" "$P/lib/rv32imc/ilp32/libc_nano.a" "$P/lib/rv32imc/ilp32/libm.a"
fi
# 3. this directory's configurations and target module, linked into the tree
for d in chips/brv32p chips/brv32p-b chips/brv32p-bz chips/brv32p-size boards/brv32p; do
  ln -sfn "$HERE/config/riscv32/$d" "$E/config/riscv32/$d"
done
ln -sf "$HERE/run_brv32p.py" "$E/pylib/run_brv32p.py"

INC="-I$ROOT/tests/bench -isystem $XL/include"
LDX="-T $HERE/link.ld"

build() {   # build <chip> <builddir> [extra build_all args]
  local chip="$1" bd="$2"; shift 2
  (cd "$E" && python3 ./build_all.py --arch riscv32 --chip "$chip" --board brv32p --builddir "$bd" \
     --logdir "$bd/logs" --cflags "$INC" --ldflags "$LDX" --clean "$@") > "$bd.build.log" 2>&1 \
    || { echo "build_all.py failed for $chip; end of $bd.build.log:" >&2; tail -n 20 "$bd.build.log" >&2; return 1; }
}

for s in "${steps[@]}"; do
  case "$s" in
  speed|cpi)
    if [ ! -d "$B/speed/src" ] || [ "$s" = speed ]; then
      build "$CHIP" "$B/speed" --user-libs "-L$XL/lib/rv32imc/ilp32 -lm -lc_nano -lgcc"
      # what fits the SoC's default 32 KB SRAM (code, data and an 8 KB stack, as link.ld asks of 64 KB)
      for elf in "$B"/speed/src/*/*; do
        [ -f "$elf" ] && [ -x "$elf" ] || continue
        end=$(riscv64-unknown-elf-nm "$elf" | awk '$3 == "_end" { print $1 }')
        echo "$(basename "$elf") $((16#$end - 0x80000000))"
      done > "$B/speed_end.txt"
    fi
    . "$ROOT/tests/bench/sim.sh"
    export EMBENCH_SIM="${VTB:-$B/sim}"
    [ -n "${VTB:-}" ] || SIM=verilator sim_build "$EMBENCH_SIM" 16384
    if [ "$s" = speed ]; then
      (cd "$E" && python3 ./benchmark_speed.py --builddir "$B/speed" --logdir "$B/speed/logs" \
         --target-module run_brv32p --timeout 7200 --text-output --log-dir "$B/speed/runs") | tee "$B/speed.txt"
    else
      ls "$B/speed/src" | xargs -P 3 -I{} sh -c 'cd "$1/speed/src/$2" && CPI=1 bash "$3/run_one.sh" "$2" "$1/cpi" > /dev/null' _ "$B" {} "$HERE"
    fi
    ;;
  size)
    build brv32p-size "$B/size"
    PY=python3
    if ! python3 -c 'import elftools' 2> /dev/null; then
      [ -x "$ROOT/build/venv/bin/python" ] || { python3 -m venv "$ROOT/build/venv"; "$ROOT/build/venv/bin/pip" install -q pyelftools==0.31; }
      PY="$ROOT/build/venv/bin/python"
    fi
    (cd "$E" && "$PY" ./benchmark_size.py --builddir "$B/size" --logdir "$B/size/logs" --text-output) | tee "$B/size.txt"
    ;;
  *) echo "unknown step $s" >&2; exit 2 ;;
  esac
done
python3 "$HERE/embench_report.py" "$B" "$E/baseline-data" | tee "$B/report.md"
