#!/usr/bin/env python3
"""make_report.py — run every t-test of doc/leakage_assessment.md on the simulated traces in tests/leakage/build
(made by run_leak.sh, seed SEED) and write doc/leakage/: one PNG and JSON per result, summary.json, results.md (the
table the document quotes) and site/data/leakage.json (the t-traces the site section draws).

All of it is SIMULATED (a power model of the RTL's register toggles and weights plus placeholder Gaussian noise).

usage: [KSEP=<n>] make_report.py [seed]       (default seed 26, KSEP 1)"""
import json, os, sys
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tvla

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
DOC = os.path.join(ROOT, "doc", "leakage")
SITE = os.path.join(ROOT, "site", "data", "leakage.json")
SEED = sys.argv[1] if len(sys.argv) > 1 else "26"      # the seed of the compare runs; each entry below names its own
SIGMA = 5.0            # PLACEHOLDER noise (standard deviation, in toggle/weight units per cycle); calibrate on the board
SIGMAS = [0, 2, 5, 10, 20, 50, 100]

KSEP = os.environ.get("KSEP", "1")          # the default MASK_SEP of tests/bench/mlkem_masked.inc (constant writes between shares)

# (name, label, build, trace target tag, N requested [, seed])
# the tag is <target>[m: bit-matched | n: null run]k<MASK_SEP> where the build was made with -DMASK_SEP (run_leak.sh SEP=...);
# k0 = no share separation (the plain C of the first masked version, "before"), k<KSEP> = the shipped code ("after")
RESULTS = [
    ("decode_unmasked", "Message decode, unmasked", "unmasked", "1", 4000, "25"),
    ("decode_masked_before", "Message decode, masked, before the fix (no share separation)", "masked", "1k0", 3000, "25"),
    ("decode_masked", "Message decode, masked, shares separated", "masked", "1k" + KSEP, 3000, "25"),
    ("decode_broken", "Message decode, broken mask", "broken", "1", 4000, "25"),
    ("decodem_unmasked", "Decode, unmasked, bit-matched classes", "unmasked", "1m", 4000, "25"),
    ("decodem_masked", "Decode, masked, shares separated, bit-matched classes", "masked", "1mk" + KSEP, 3000, "25"),
    ("decodem_broken", "Decode, broken mask, bit-matched classes", "broken", "1m", 4000, "25"),
    ("compare_unmasked", "Re-encryption compare, unmasked", "unmasked", "2", 1000, "26"),
    ("compare_masked", "Re-encryption compare, masked, shares separated (c' arrives unshared)", "masked", "2", 500, "26"),
    ("compare_shares_before", "Compare of shares (c' arrives shared), before the fix", "masked", "3k0", 2000, "26"),
    ("compare_shares", "Compare of shares (c' arrives shared), shares separated", "masked", "3k" + KSEP, 2000, "26"),
    ("compare_isolated", "Compare of shares, one constant write between shares (C-level experiment)", "masked", "5", 2000, "26"),
    ("compare_isolated5", "Compare of shares, five constant writes between shares (C-level experiment)", "masked", "6", 2000, "26"),
    ("null_decode", "Null run: masked decode, shares separated, identical inputs, random labels", "masked", "1nk" + KSEP, 2000, "33"),
    ("null_compare", "Null run: masked compare of shares, shares separated, identical inputs, random labels", "masked", "3nk" + KSEP, 2000, "36"),
    ("null_compare_iso5", "Null run: five-write C-level compare, identical inputs, random labels", "masked", "6n", 2000, "36"),
    ("aes_unmasked", "AES-128 first round, Zkne, unmasked", "unmasked", "4", 6000, "25"),
]
MODELS = ["hd", "hw", "hdhw"]


def main():
    os.makedirs(DOC, exist_ok=True)
    summary, site = [], {"sigma": SIGMA, "label_note": "simulated; noise placeholder", "results": []}
    for name, label, build, tgt, n, *sd in RESULTS:
        if not os.path.exists(os.path.join(tvla.BUILD, "%s_t%s_s%s.trace" % (build, tgt, sd[0] if sd else SEED))):
            print("skipped (no trace):", name); continue
        tr, cls = tvla.load_runs(build, tgt, [sd[0] if sd else SEED])
        dropped = tvla.LAST_DROPPED
        n = min(n, len(tr))
        tr, cls = tr[:n], cls[:n]
        per_model = {}
        for model in MODELS:
            p = tvla.make_power(tr, SIGMA, np.random.default_rng(1), tvla.MODELS[model])
            t, conf = tvla.first_order(p, cls)
            fo = {"max_abs_t": float(np.abs(t).max()), "at_cycle": int(np.abs(t).argmax()),
                  "points_over_4_5": int((np.abs(t) > tvla.THRESH).sum()), "confirmed_in_both_halves": conf}
            fo["verdict"] = "FAIL" if fo["points_over_4_5"] > 0 and conf > 0 else "pass"
            fo["t_vs_n"] = tvla.t_vs_n(p, cls)
            # the same data at other noise levels (HD model: the noise placeholder decides what N is needed)
            fo["sigma_sweep"] = {}
            for s in SIGMAS:
                ps = tvla.make_power(tr, s, np.random.default_rng(3), tvla.MODELS[model])
                ts = tvla.welch_t(ps[cls == 0], ps[cls == 1])
                fo["sigma_sweep"][str(s)] = round(float(np.abs(ts).max()), 2)
            comp = {}
            for k, c in enumerate(tvla.COLS):
                w = np.zeros(7, dtype=np.float32); w[k] = 1
                pk = tvla.make_power(tr, SIGMA, np.random.default_rng(10 + k), w)
                comp[c] = round(float(np.abs(tvla.welch_t(pk[cls == 0], pk[cls == 1])).max()), 1)
            fo["max_abs_t_by_column"] = comp
            per_model[model] = fo
            tvla.plot_t(os.path.join(DOC, "%s_%s.png" % (name, model)), t, "%s (%s)" % (label, build), n, SIGMA, label=tvla.LABELS[model])
            if model in ("hd", "hw"):
                step = 1 if t.size <= 700 else 3
                site["results"].append({"id": "%s_%s" % (name, model), "name": label, "build": build, "model": model,
                                        "n": int(n), "sigma": SIGMA, "window": int(t.size), "step": step,
                                        "t": [round(float(x), 1) for x in np.clip(t, -60, 60)[::step]],
                                        "max_abs_t": round(fo["max_abs_t"], 1), "verdict": fo["verdict"],
                                        "tn": [[k, round(v, 1)] for k, v in fo["t_vs_n"]]})
        rec = {"name": name, "label": label, "build": build, "trace_target": tgt, "n": int(n), "n_fixed": int((cls == 0).sum()),
               "n_random": int((cls == 1).sum()), "window_cycles": int(tr.shape[1]), "sigma": SIGMA, "seed": SEED,
               "dropped_misaligned": dropped, "models": per_model}
        summary.append(rec)
        json.dump(rec, open(os.path.join(DOC, name + ".json"), "w"), indent=1)
        print(name, n, {m: (round(per_model[m]["max_abs_t"], 1), per_model[m]["verdict"]) for m in MODELS}, flush=True)
    json.dump(summary, open(os.path.join(DOC, "summary.json"), "w"), indent=1)
    # second order, small N, on the build whose first order passes; window = the first two loop iterations
    so = []
    tr, cls = tvla.load_runs("masked", "3k" + KSEP, [SEED])      # the separated compare of shares: first order passes (HD), so second order is the question
    n2, lo, hi = 2000, 0, 600
    tr, cls = tr[:n2], cls[:n2]
    for model in ("hw", "hd"):
        p = tvla.make_power(tr, SIGMA, np.random.default_rng(2), tvla.MODELS[model])
        t1 = tvla.welch_t(p[cls == 0], p[cls == 1])
        t2 = tvla.second_order(p, cls, lo, hi)
        i, j = np.unravel_index(np.abs(t2).argmax(), t2.shape)
        rec = {"name": "order2_compare_shares_" + model, "build": "masked", "model": model, "n": n2, "window": [lo, hi], "sigma": SIGMA,
               "first_order_max_abs_t_in_window": round(float(np.abs(t1[lo:hi]).max()), 2),
               "second_order_max_abs_t": round(float(np.abs(t2).max()), 2), "second_order_at": [int(i) + lo, int(j) + lo],
               "pairs_tested": int(t2.shape[0] * (t2.shape[0] - 1) // 2), "pairs_over_4_5": int((np.abs(t2) > tvla.THRESH).sum()),
               "label": tvla.LABELS[model]}
        so.append(rec)
        tvla.plot_heat(os.path.join(DOC, rec["name"] + ".png"), t2, lo, "Separated compare of shares, second order (centred product)", n2, SIGMA, tvla.LABELS[model])
        print(rec["name"], rec["first_order_max_abs_t_in_window"], rec["second_order_max_abs_t"], flush=True)
    json.dump(so, open(os.path.join(DOC, "second_order.json"), "w"), indent=1)
    json.dump(tvla.selfcheck(verbose=False), open(os.path.join(DOC, "selfcheck.json"), "w"), indent=1)
    with open(os.path.join(DOC, "results.md"), "w") as f:
        f.write("| Result | Build | N (fixed / random) | cycles | HD model max abs t | HW model max abs t | HD+HW model max abs t |\n|---|---|---|---|---|---|---|\n")
        for r in summary:
            m = r["models"]
            cell = lambda k: "%.1f (%s)" % (m[k]["max_abs_t"], m[k]["verdict"])
            f.write("| %s | %s | %d (%d / %d) | %d | %s | %s | %s |\n" % (r["label"], r["build"], r["n"], r["n_fixed"], r["n_random"],
                                                                          r["window_cycles"], cell("hd"), cell("hw"), cell("hdhw")))
    os.makedirs(os.path.dirname(SITE), exist_ok=True)
    json.dump(site, open(SITE, "w"), separators=(",", ":"))
    print("wrote", DOC)


if __name__ == "__main__":
    main()
