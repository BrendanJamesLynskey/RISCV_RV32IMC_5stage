#!/usr/bin/env python3
"""Embench target module for BRV32P in RTL simulation, used by Embench's
benchmark_speed.py (--target-module run_brv32p; run_embench.sh links this
file into the fetched Embench tree's pylib/).

Each benchmark runs on the testbench through run_one.sh. The time is the
mcycle difference between start_trigger and stop_trigger (boardsupport.c
prints it after the stop), divided by 1000: milliseconds at 1 MHz, the clock
the benchmarks are built for (cpu_mhz = 1). A run counts only if it ended
with RESULT PASS, which is Embench's verify_benchmark passing, and if the
testbench's marker cycles agree with mcycle to within 200 cycles.
"""
import argparse
import os
import re

HERE = os.path.dirname(os.path.realpath(__file__))


def get_target_args(remnant):
    parser = argparse.ArgumentParser(description='BRV32P RTL simulation target')
    parser.add_argument('--log-dir', type=str, default='',
                        help='where run_one.sh keeps each run\'s output')
    return parser.parse_args(remnant)


def build_benchmark_cmd(bench, args):
    cmd = ['bash', os.path.join(HERE, 'run_one.sh'), bench]
    if args.log_dir:
        cmd.append(args.log_dir)
    return cmd


def decode_results(stdout_str, stderr_str):
    if not re.search(r'^RESULT PASS', stdout_str, re.M):
        return 0.0
    m = re.search(r'^mcycle (\d+) (\d+)', stdout_str, re.M)
    k = re.search(r'^marks (\d+)', stdout_str, re.M)
    if not m or not k:
        return 0.0
    cycles = int(m.group(2)) - int(m.group(1))
    # the marker window also holds the trigger calls and the t_stop store, whose
    # write-buffer wait varies: tens of cycles, against millions
    if abs(cycles - int(k.group(1))) > 200:
        return 0.0
    return cycles / 1000.0
