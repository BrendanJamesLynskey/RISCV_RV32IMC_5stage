#!/usr/bin/env python3
"""Mutation check for the unit benches and the D-cache bench.

  mutate.py [unit ...] [-j N] [--out DIR]

For each seeded fault in mutants.py: copy the RTL file, apply the change, run the unit's bench on it. The mutant is
killed if any bench test fails; it survives if all pass; it is 'invalid' if it does not compile (not counted).
Writes <out>/mutation.json and mutation.md (the table the docs include). The unmutated RTL must pass first.
"""
import argparse
import json
import multiprocessing as mp
import os
import shutil
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tests", "pyuvm"))
import mutants as MU  # noqa: E402


def work(m):
    os.environ["PATH"] = os.pathsep.join(p for p in os.environ["PATH"].split(os.pathsep) if "oss-cad-suite" not in p)
    out = os.path.join(OUT, "work", f"{m['unit']}_{m['id']}")
    os.makedirs(out, exist_ok=True)
    src = open(os.path.join(ROOT, "rtl", m["file"])).read()
    parts = src.split(m["old"])
    i = m["nth"]
    mutated = m["old"].join(parts[:i]) + m["new"] + m["old"].join(parts[i:])
    mpath = os.path.join(out, os.path.basename(m["file"]))
    open(mpath, "w").write(mutated)
    t0 = time.time()
    try:
        if m["unit"] == "dcache":
            import run_dcache
            n, f = run_dcache.run(4, {m["file"]: mpath}, build_root=out)
        else:
            import run_units
            n, f = run_units.run_unit(m["unit"], {m["file"]: mpath}, build_root=out)
        status = "killed" if f else "survived"
        if n == 0:
            status = "invalid"
    except Exception as e:      # a compile error is an invalid mutant
        status, n, f = "invalid", 0, 0
        open(os.path.join(out, "error.txt"), "w").write(repr(e))
    shutil.rmtree(os.path.join(out, "dcache_sets4"), ignore_errors=True)
    return dict(m, status=status, failed=f, tests=n, seconds=round(time.time() - t0, 1))


def main():
    global OUT
    ap = argparse.ArgumentParser()
    ap.add_argument("units", nargs="*")
    ap.add_argument("-j", type=int, default=3)
    ap.add_argument("--out", default=os.path.join(HERE, "build", "mutation"))
    ap.add_argument("--only", help="a mutant id (for a rerun)")
    a = ap.parse_args()
    OUT = a.out
    os.makedirs(OUT, exist_ok=True)
    sys.path.insert(0, HERE)
    todo = [m for m in MU.M if (not a.units or m["unit"] in a.units) and (not a.only or m["id"] == a.only)]
    # the unmutated RTL must pass
    import run_units
    run_units.clean_path()
    base = {}
    for u in sorted({m["unit"] for m in todo}):
        if u == "dcache":
            import run_dcache
            n, f = run_dcache.run(4, build_root=os.path.join(OUT, "base"))
        else:
            n, f = run_units.run_unit(u, build_root=os.path.join(OUT, "base"))
        assert f == 0, f"the unmutated {u} bench fails: fix it first"
        base[u] = n
    with mp.Pool(a.j) as pool:
        res = pool.map(work, todo, chunksize=1)
    json.dump(res, open(os.path.join(OUT, "mutation.json"), "w"), indent=1)
    lines = ["| Unit | Mutants | Killed | Survived | Invalid | Kill rate |", "|---|---|---|---|---|---|"]
    tot = [0, 0]
    for u in dict.fromkeys(m["unit"] for m in todo):
        r = [x for x in res if x["unit"] == u]
        k, s, inv = (sum(x["status"] == t for x in r) for t in ("killed", "survived", "invalid"))
        lines.append(f"| {u} | {len(r)} | {k} | {s} | {inv} | {100 * k / max(1, k + s):.0f}% |")
        tot[0] += k; tot[1] += k + s
    lines.append(f"| all | {len(res)} | {tot[0]} | {tot[1] - tot[0]} | {sum(x['status'] == 'invalid' for x in res)} | {100 * tot[0] / max(1, tot[1]):.0f}% |")
    surv = [x for x in res if x["status"] != "killed"]
    lines += ["", "Survivors and invalid mutants:", "", "| Unit | Mutant | What it changes | Result |", "|---|---|---|---|"]
    lines += [f"| {x['unit']} | {x['id']} | {x['note']} | {x['status']} |" for x in surv]
    open(os.path.join(OUT, "mutation.md"), "w").write("\n".join(lines) + "\n")
    print("\n".join(lines))
    return 0


if __name__ == "__main__":
    sys.exit(main())
