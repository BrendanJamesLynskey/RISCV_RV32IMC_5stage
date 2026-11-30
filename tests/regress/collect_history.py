#!/usr/bin/env python3
"""Merge the nightly summaries into site/data/nightly_history.json (the site's results page reads that file).

  collect_history.py [--ref origin/nightly-results] [--out site/data/nightly_history.json]

Each night the two nightly workflows add a file to the branch nightly-results: history/<date>-python.json (benches,
coverage bins, mutation kill rates) and history/<date>-random.json (the random batch's pass rate). This merges them,
one row per date, keeps what is already in the output (the file is committed, so the page needs no network), and sorts
by date. Run it, then `python3 site/build.py`.
"""
import argparse
import json
import os
import subprocess

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ref", default="origin/nightly-results")
    ap.add_argument("--out", default=os.path.join(ROOT, "site", "data", "nightly_history.json"))
    a = ap.parse_args()
    rows = {}
    if os.path.exists(a.out):
        for r in json.load(open(a.out)):
            rows[r["date"]] = r
    try:
        names = subprocess.check_output(["git", "-C", ROOT, "ls-tree", "-r", "--name-only", a.ref, "history/"], text=True).split()
    except subprocess.CalledProcessError:
        names = []
    for n in sorted(names):
        d = json.loads(subprocess.check_output(["git", "-C", ROOT, "show", f"{a.ref}:{n}"], text=True))
        row = rows.setdefault(d["date"], {"date": d["date"]})
        for k in ("commit", "tests", "units", "dcache", "coverage_bins", "mutation", "random"):
            if k in d and d[k] and not (k in ("tests", "coverage_bins") and not d[k].get("total")):
                row[k] = d[k]
    out = [rows[k] for k in sorted(rows)]
    json.dump(out, open(a.out, "w"), indent=1)
    print(f"{len(out)} nights -> {a.out}")


if __name__ == "__main__":
    main()
