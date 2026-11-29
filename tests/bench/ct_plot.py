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

    for t, rows in builds.items():
        base = rows[0]["cycles"]
        offs = [r["cycles"] - base for r in rows]
        a.hist(offs, bins=range(min(offs) - 20, max(offs) + 40, 20) if t == "ref_leaky" else 10, alpha=.7,
               color=colour[t], label=f"{label[t]} ({len(rows)} trials)")
    a.set_xlabel("Decaps cycles minus the valid ciphertext's")
    a.set_ylabel("trials")
    a.set_title("ML-KEM-512 Decaps: cycles over the trials")
    a.legend(fontsize=7)

    rows = builds.get("ref_leaky")
    if rows:
        pts = sorted((r["byte"] if r["xor"] else 767 + 1, r["cycles"]) for r in rows)
        b.plot([p for p, _ in pts], [c for _, c in pts], "o-", color=colour["ref_leaky"])
        b.set_xlabel("first differing byte of the ciphertext (768 = identical, i.e. valid)")
        b.set_ylabel("Decaps cycles")
        b.set_title("The leaky compare (teaching aid): time shows the position")
    plt.savefig(os.path.join(doc, "img", "const_time.png"), dpi=130)


if __name__ == "__main__":
    main()
