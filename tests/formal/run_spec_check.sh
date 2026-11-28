#!/bin/bash
# Run one riscv-formal instruction check with your own spec module.
#   tests/formal/run_spec_check.sh <spec.v> <module> [depth] [rtl-overlay-dir]
# <module> is the spec's module name (it takes riscv-formal's insn-spec ports; see
# third_party/riscv-formal/insns/insn_add.v). The check asserts, at depth, that any
# retired instruction the spec recognises (spec_valid) did what the spec says.
# rtl-overlay-dir: files copied over rtl/ first (to try a changed core).
# Exit status: 0 the check passes, 1 it fails (counterexample), 2 anything else.
set -u
REPO=${REPO:-$(cd "$(dirname "$0")/../.." && pwd)}
spec=$(readlink -f "$1"); mod=$2; depth=${3:-12}; overlay=${4:-}
RF=$REPO/third_party/riscv-formal
W=$(mktemp -d "${TMPDIR:-/tmp}/specchk.XXXXXX")
cp -r "$REPO/rtl" "$W/rtl"
[ -n "$overlay" ] && cp -r "$overlay"/. "$W/rtl/"
find "$W/rtl" -name '*.v' -o -name '*.vh' | xargs sed -i 's/posedge clk or negedge rst_n/posedge clk/g'   # see run_subset.sh
core=$(ls "$W"/rtl/core/*.v | tr '\n' ' ')
cat > "$W/spec.sby" <<EOT
[options]
mode bmc
expect pass,fail
depth $((depth+1))
skip $depth

[engines]
smtbmc boolector

[script]
verilog_defaults -add -I$W/rtl/pkg
read -sv chk.sv $REPO/tests/formal/brv32p/wrapper.sv $core
prep -flatten -nordff -top rvfi_testbench
chformal -early

[files]
$RF/checks/rvfi_macros.vh
$RF/checks/rvfi_channel.sv
$RF/checks/rvfi_testbench.sv
$RF/checks/rvfi_insn_check.sv
$spec

[file defines.sv]
\`define RISCV_FORMAL
\`define RISCV_FORMAL_NRET 1
\`define RISCV_FORMAL_XLEN 32
\`define RISCV_FORMAL_ILEN 32
\`define RISCV_FORMAL_RESET_CYCLES 1
\`define RISCV_FORMAL_CHECK_CYCLE $depth
\`define RISCV_FORMAL_CHANNEL_IDX 0
\`define RISCV_FORMAL_CHECKER rvfi_insn_check
\`define RISCV_FORMAL_INSN_MODEL $mod
\`define RISCV_FORMAL_COMPRESSED
\`define RISCV_FORMAL_ALIGNED_MEM
\`define RISCV_FORMAL_ALTOPS
\`define RISCV_FORMAL_UMODE
\`include "rvfi_macros.vh"

[file chk.sv]
\`include "defines.sv"
\`include "rvfi_channel.sv"
\`include "rvfi_testbench.sv"
\`include "rvfi_insn_check.sv"
\`include "$(basename "$spec")"
EOT
(cd "$W" && timeout "${TIMEOUT:-900}" sby -f spec.sby > sby.out 2>&1); r=$?
st=$(tail -1 "$W/spec/logfile.txt" 2>/dev/null | sed 's/.*DONE (\([A-Z]*\).*/\1/')
echo "$mod depth $depth: $st (log $W/spec/logfile.txt)"
case "$st" in PASS) exit 0;; FAIL) exit 1;; *) exit 2;; esac
