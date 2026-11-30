#!/usr/bin/env python3
"""Summarise one night's (or one run's) Python-bench results into a small JSON file.

  summarise.py [--mutation mutation.json] [--random results.txt] [--out summary.json]

Reads the cocotb results.xml files under tests/units/build and tests/pyuvm/build, the coverage JSON next to them,
and optionally the mutation check's mutation.json and a tests/random results.txt. The numbers are counted, not
estimated: each is a count of test cases, coverage bins, mutants or seeds.
"""
import argparse
import datetime
import glob
import json
import os
import subprocess
import xml.etree.ElementTree as ET

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))


def results(path):
    n = f = 0
    for tc in ET.parse(path).getroot().iter("testcase"):
        n += 1
        f += any(c.tag in ("failure", "error") for c in tc)
    return n, f


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--mutation")
    ap.add_argument("--random")
    ap.add_argument("--out", default="summary.json")
    a = ap.parse_args()
    s = {"date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d")}
    try:
        s["commit"] = subprocess.check_output(["git", "-C", ROOT, "rev-parse", "--short", "HEAD"], text=True).strip()
    except Exception:
        s["commit"] = ""
    units = {}
    for x in sorted(glob.glob(os.path.join(ROOT, "tests", "units", "build", "*", "results.xml"))):
        units[os.path.basename(os.path.dirname(x))] = results(x)
    s["units"] = {k: {"tests": n, "failed": f} for k, (n, f) in units.items() if not k.startswith(("mutation", "dcache", "base"))}
    dc = {}
    for x in sorted(glob.glob(os.path.join(ROOT, "tests", "pyuvm", "build", "dcache_sets*", "results.xml"))):
        dc[os.path.basename(os.path.dirname(x))] = results(x)
    s["dcache"] = {k: {"tests": n, "failed": f} for k, (n, f) in dc.items()}
    tot = got = 0
    for x in glob.glob(os.path.join(ROOT, "tests", "units", "build", "cov", "cov_*.json")) + \
            glob.glob(os.path.join(ROOT, "tests", "pyuvm", "build", "cov", "cov_dcache_sets4.json")):
        d = json.load(open(x))
        if "bins" in d:
            for name, bins in d["bins"].items():
                tot += len(bins)
                got += sum(1 for b in bins if d["hits"][name].get(str(b)))
        else:
            for g, h in d.items():
                tot += len(h)
                got += sum(1 for v in h.values() if v)
    s["coverage_bins"] = {"hit": got, "total": tot}
    t = sum(v["tests"] for v in s["units"].values()) + sum(v["tests"] for v in s["dcache"].values())
    fl = sum(v["failed"] for v in s["units"].values()) + sum(v["failed"] for v in s["dcache"].values())
    s["tests"] = {"total": t, "failed": fl}
    if a.mutation and os.path.exists(a.mutation):
        m = json.load(open(a.mutation))
        s["mutation"] = {"mutants": len(m), "killed": sum(x["status"] == "killed" for x in m),
                         "survived": sum(x["status"] == "survived" for x in m)}
    if a.random and os.path.exists(a.random):
        line = [l for l in open(a.random) if " / " in l and "passed" in l]
        if line:
            p, n = line[-1].split()[0], line[-1].split()[2]
            s["random"] = {"passed": int(p), "total": int(n)}
    json.dump(s, open(a.out, "w"), indent=1)
    print(json.dumps(s))


if __name__ == "__main__":
    main()
