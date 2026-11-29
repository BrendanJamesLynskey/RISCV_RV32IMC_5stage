#!/usr/bin/env python3
"""Plot the constant-time study: doc/img/const_time.png from run_ct.sh's results.

Usage: ct_plot.py <build dir> <doc dir>

Reads <build>/ct_ref.json, ct_ext.json and ct_ref_leaky.json (ct_ref_warm.json
too, if present), writes <doc>/const_time.json (the data, small) and
<doc>/img/const_time.png: a histogram of the Decaps cycles over all the trials
of each build (minus the build's valid-ciphertext count, so zero is "the same
as a valid ciphertext"), and the leaky build's cycles against the byte at which
the re-encryption first differs from the ciphertext.
"""
import json
import os
import sys

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402


def load(build, tag):
    path = os.path.join(build, f"ct_{tag}.json")
    return json.load(open(path))["rows"] if os.path.exists(path) else None


def main():
    build, doc = sys.argv[1], sys.argv[2]
    builds = {t: load(build, t) for t in ("ref", "ext", "ref_leaky", "ref_warm")}
    builds = {t: r for t, r in builds.items() if r}
    os.makedirs(os.path.join(doc, "img"), exist_ok=True)
    with open(os.path.join(doc, "const_time.json"), "w") as f:
        json.dump(builds, f, indent=1)

    label = {"ref": "reference C, constant-time compare", "ext": "Xbrvdsp kernels, constant-time compare",
             "ref_warm": "reference C, warm start", "ref_leaky": "reference C, LEAKY early-exit compare"}
    colour = {"ref": "#1f77b4", "ext": "#2ca02c", "ref_warm": "#7f7f7f", "ref_leaky": "#d62728"}
    fig, (a, b) = plt.subplots(1, 2, figsize=(11, 4), constrained_layout=True)

    from collections import Counter
    for y, (t, rows) in enumerate(builds.items()):
        base = rows[0]["cycles"]
        for off, n in sorted(Counter(r["cycles"] - base for r in rows).items()):
            a.scatter([off], [y], s=60 * n, color=colour[t], alpha=.8)
            a.annotate(f"{n}", (off, y), textcoords="offset points", xytext=(0, 9), ha="center", fontsize=8)
    a.set_yticks(range(len(builds)))
    a.set_yticklabels([f"{label[t]}\n({len(r)} trials)" for t, r in builds.items()], fontsize=7)
    a.set_ylim(-.6, len(builds) - .4)
    a.set_xlabel("cycles minus the valid ciphertext's (number = trials)")
    a.set_title("ML-KEM-512 Decaps: cycles over the trials")

    rows = builds.get("ref_leaky")
    if rows:
        pts = sorted({(768 if not r["xor"] else r["byte"] if r["case"].startswith("p") else 0, r["cycles"])
                      for r in rows})
        b.plot([p for p, _ in pts], [c for _, c in pts], "o-", color=colour["ref_leaky"])
        b.set_xlabel("first differing byte of the ciphertext (768 = valid;\nmessage-changing ones differ at byte 0)")
        b.set_ylabel("Decaps cycles")
        b.set_title("The leaky compare (teaching aid): time shows the position", fontsize=9)
    plt.savefig(os.path.join(doc, "img", "const_time.png"), dpi=130)


if __name__ == "__main__":
    main()
