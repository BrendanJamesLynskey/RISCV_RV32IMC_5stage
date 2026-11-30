#!/usr/bin/env python3
"""Build and run the D-cache pyuvm bench on Icarus.

  run_dcache.py [--sets N] [--rtl core/dcache.v=/path] [--tests a,b]

The default is a 4-set cache, so that evictions are frequent (the shipped cache has 64 sets; the logic is the same for
any SETS, and --sets 64 runs the shipped size). Results: build/dcache_sets<N>/results.xml; non-zero exit on a failure.
"""
import argparse
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
RTL = os.path.join(ROOT, "rtl")


def run(sets=4, overrides=None, build_root=None, testcase=None):
    from cocotb_tools.runner import get_results, get_runner
    overrides = overrides or {}
    files = ["cache/dcache.v", "bus/axi_interconnect.v"]
    srcs = [overrides.get(f, os.path.join(RTL, f)) for f in files] + [os.path.join(HERE, "dcache_tb.v")]
    bdir = os.path.join(build_root or os.path.join(HERE, "build"), f"dcache_sets{sets}")
    r = get_runner("icarus")
    r.build(sources=srcs, hdl_toplevel="dcache_tb", build_dir=bdir, always=True, includes=[os.path.join(RTL, "pkg")],
            parameters={"SETS": sets}, build_args=["-g2005"], timescale=("1ns", "1ps"), log_file=os.path.join(bdir, "build.log"))
    os.environ["DC_SETS"] = str(sets)
    os.environ["UNIT_COV_DIR"] = os.path.join(build_root or os.path.join(HERE, "build"), "cov")
    xml = r.test(hdl_toplevel="dcache_tb", test_module="test_dcache", test_dir=HERE, build_dir=bdir,
                 results_xml=os.path.join(bdir, "results.xml"), log_file=os.path.join(bdir, "sim.log"), seed=1,
                 test_filter=testcase)
    return get_results(xml)


def main():
    os.environ["PATH"] = os.pathsep.join(p for p in os.environ["PATH"].split(os.pathsep) if "oss-cad-suite" not in p)
    sys.path.insert(0, HERE)
    ap = argparse.ArgumentParser()
    ap.add_argument("--sets", type=int, default=4)
    ap.add_argument("--rtl", action="append", default=[])
    ap.add_argument("--test", default=None)
    a = ap.parse_args()
    n, f = run(a.sets, dict(x.split("=", 1) for x in a.rtl), testcase=a.test)
    print(f"DCACHE sets={a.sets}: {n - f}/{n} tests passed")
    return 1 if f else 0


if __name__ == "__main__":
    sys.exit(main())
