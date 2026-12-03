#!/usr/bin/env python3
"""Run the cocotb unit benches on Icarus.

  run_units.py [unit ...]              build and run (default: all units)
  run_units.py alu --rtl alu.v=/tmp/mutant.v    take one RTL file from another path (mutation testing)
  run_units.py --list

Each unit: its RTL files, its test module. Results go to build/<unit>/results.xml; the exit status is non-zero
if any test failed. Icarus must come from the system, not from oss-cad-suite (the PATH is cleaned here).
"""
import argparse
import json
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
RTL = os.path.join(ROOT, "rtl")

UNITS = {
    "alu":        (["core/alu.v"], "alu", "test_alu"),
    "zb":         (["core/zk_unit.v"], "zk_unit", "test_zb"),
    "muldiv":     (["core/muldiv.v"], "muldiv", "test_muldiv"),
    "decoder":    (["core/decoder.v"], "decoder", "test_decoder"),
    "rvc":        (["core/compressed_decoder.v"], "compressed_decoder", "test_rvc"),
    "hazard":     (["core/hazard_unit.v"], "hazard_unit", "test_hazard"),
    "csr":        (["core/csr.v"], "csr", "test_csr"),
    "bp":         (["core/branch_predictor.v"], "branch_predictor", "test_bp"),
}


def clean_path():
    os.environ["PATH"] = os.pathsep.join(p for p in os.environ["PATH"].split(os.pathsep) if "oss-cad-suite" not in p)


def run_unit(unit, overrides=None, build_root=None, quiet=True):
    """Build and run one unit. Returns (tests, failed). overrides maps an RTL path (core/alu.v) to a replacement file."""
    from cocotb_tools.runner import get_results, get_runner
    files, top, module = UNITS[unit]
    overrides = overrides or {}
    srcs = [overrides.get(f, os.path.join(RTL, f)) for f in files]
    bdir = os.path.join(build_root or os.path.join(HERE, "build"), unit)
    runner = get_runner("icarus")
    runner.build(sources=srcs, hdl_toplevel=top, build_dir=bdir, always=True, includes=[os.path.join(RTL, "pkg")],
                 build_args=["-g2005"], timescale=("1ns", "1ps"), log_file=os.path.join(bdir, "build.log"))
    os.environ["UNIT_COV_DIR"] = os.path.join(build_root or os.path.join(HERE, "build"), "cov")
    xml = runner.test(hdl_toplevel=top, test_module=module, test_dir=HERE, build_dir=bdir, results_xml=os.path.join(bdir, "results.xml"),
                      log_file=os.path.join(bdir, "sim.log"), seed=1)
    return get_results(xml)


def main():
    clean_path()
    ap = argparse.ArgumentParser()
    ap.add_argument("units", nargs="*")
    ap.add_argument("--rtl", action="append", default=[], help="core/alu.v=/path/to/replacement.v")
    ap.add_argument("--list", action="store_true")
    ap.add_argument("--json", help="write a summary here")
    a = ap.parse_args()
    if a.list:
        print("\n".join(UNITS)); return 0
    over = dict(x.split("=", 1) for x in a.rtl)
    units = a.units or list(UNITS)
    rows, bad = [], 0
    for u in units:
        t0 = time.time()
        n, f = run_unit(u, over)
        rows.append({"unit": u, "tests": n, "failed": f, "seconds": round(time.time() - t0, 1)})
        print(f"UNIT {u}: {n - f}/{n} tests passed ({rows[-1]['seconds']} s)")
        bad += f
    if a.json:
        json.dump(rows, open(a.json, "w"), indent=1)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.path.insert(0, HERE)
    sys.exit(main())
