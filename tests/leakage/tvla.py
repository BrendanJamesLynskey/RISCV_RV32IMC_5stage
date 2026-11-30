#!/usr/bin/env python3
"""tvla.py — the leakage assessment of doc/leakage_assessment.md: power model from the simulated toggle traces,
Gaussian noise, Welch t-test (TVLA, |t| > 4.5), second-order (centred product) t-test, plots, self-checks.

Every number and plot is SIMULATED, from a Hamming-distance (toggle count) model of the RTL, not a measurement.
The noise level is a PLACEHOLDER until the D9-pre / D9c board measurements calibrate it.

MODEL=hd|hw|hdhw selects the power model (default hd).
usage:
  tvla.py selfcheck                               the attack code's self-checks (planted leak / pure noise)
  tvla.py test <name> <sigma> <n> <build> <target> [seed ...]
                                                  first-order t-test of the simulated traces of
                                                  build/<build>_t<target>_s<seed>.trace (seeds concatenated)
  tvla.py order2 <name> <sigma> <n> <build> <target> <seed> [window]
                                                  second-order test on the first n traces
"""
import json, os, sys
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
BUILD = os.path.join(HERE, "build")
OUT = os.path.join(HERE, "results")
THRESH = 4.5
LAST_DROPPED = 0
WARMUP = 8                                  # traces dropped at the start of each run (cold caches, predictor)
COLS = ["pipe_data", "pipe_ctrl", "rf", "bus", "hw_pipe", "hw_rf", "hw_bus"]
# power models: HD = toggle counts (the brief's model), HW = Hamming weights of the values, HD+HW = both. Equal weight per
# toggle or per set bit is a PLACEHOLDER (no board calibration yet).
MODELS = {"hd": np.array([1, 1, 1, 1, 0, 0, 0], dtype=np.float32),
          "hw": np.array([0, 0, 0, 0, 1, 1, 1], dtype=np.float32),
          "hdhw": np.ones(7, dtype=np.float32)}
WEIGHTS = MODELS["hd"]
LABEL = "simulated, Hamming-distance model"
LABELS = {"hd": "simulated, Hamming-distance model", "hw": "simulated, Hamming-weight model", "hdhw": "simulated, Hamming-distance + weight model"}


def load(path_trace, path_classes):
    """-> (traces [n, L, 4] uint16, classes [n]); the warm-up traces are dropped; every window must have the same length."""
    text = open(path_trace).read().replace("T\n", "-1 -1 -1 -1 -1 -1 -1\n")
    flat = np.fromstring(text, sep=" ", dtype=np.int32).reshape(-1, 7)
    starts = np.flatnonzero(flat[:, 0] < 0)
    cls = np.array([int(c) for c in open(path_classes).read().strip()], dtype=np.int8)
    if len(starts) != len(cls):
        raise SystemExit("%s: %d windows for %d classes" % (path_trace, len(starts), len(cls)))
    ends = np.append(starts[1:], len(flat))
    lens = (ends - starts - 1)[WARMUP:]
    starts, cls = starts[WARMUP:], cls[WARMUP:]
    # A few windows (about 1 in 64, at a fixed period of the trace index, not related to the class) are 13 cycles longer:
    # a cache-line refill of the harness's input table lands inside the window. They cannot be aligned by cycle count,
    # so they are dropped; the number dropped is reported (LAST_DROPPED) and their class mix is checked in the document.
    L = int(np.bincount(lens).argmax())
    keep = lens == L
    global LAST_DROPPED
    LAST_DROPPED = int((~keep).sum())
    arr = np.stack([flat[s0 + 1:s0 + 1 + L] for s0 in starts[keep]]).astype(np.uint16)
    return arr, cls[keep], LAST_DROPPED


def welch_t(a, b):
    """Welch t per column of a [na, L] and b [nb, L]. A point where both classes have zero variance and equal
    means gives 0; with different means, a large finite value (the model without noise can be exactly flat)."""
    ma, mb = a.mean(0, dtype=np.float64), b.mean(0, dtype=np.float64)
    va, vb = a.var(0, ddof=1, dtype=np.float64), b.var(0, ddof=1, dtype=np.float64)
    se2 = va / len(a) + vb / len(b)
    d = ma - mb
    with np.errstate(divide="ignore", invalid="ignore"):
        t = d / np.sqrt(se2)
    t = np.where(se2 == 0, np.where(d == 0, 0.0, np.sign(d) * 1e3), t)
    return t


def make_power(tr, sigma, rng, weights=WEIGHTS):
    """per-cycle power = weighted toggle counts (+ Gaussian noise of standard deviation sigma, in toggle units)"""
    p = (tr.astype(np.float32) * weights).sum(2)
    if sigma > 0:
        p = p + rng.normal(0, sigma, p.shape).astype(np.float32)
    return p


def second_order(p, cls, lo, hi):
    """centred-product second order over the points lo..hi-1: each point is centred on its class mean, the product
    of two points is t-tested between classes. Returns the t matrix [W, W] (upper triangle) and its maximum |t|."""
    x = p[:, lo:hi].astype(np.float32)
    for c in (0, 1):
        x[cls == c] -= x[cls == c].mean(0)
    W = hi - lo
    t = np.zeros((W, W), dtype=np.float32)
    g0, g1 = x[cls == 0], x[cls == 1]
    n0, n1 = len(g0), len(g1)
    for i in range(W - 1):
        z0 = g0[:, i:i + 1] * g0[:, i + 1:]
        z1 = g1[:, i:i + 1] * g1[:, i + 1:]
        m0, m1 = z0.mean(0, dtype=np.float64), z1.mean(0, dtype=np.float64)
        v0, v1 = z0.var(0, ddof=1, dtype=np.float64), z1.var(0, ddof=1, dtype=np.float64)
        se2 = v0 / n0 + v1 / n1
        with np.errstate(divide="ignore", invalid="ignore"):
            tt = np.where(se2 > 0, (m0 - m1) / np.sqrt(se2), 0.0)
        t[i, i + 1:] = tt
    return t


def first_order(p, cls):
    """fixed (class 0) against random (class 1): t-trace, plus a split-half confirmation (the points that exceed
    4.5 in BOTH independent halves of the traces)"""
    t = welch_t(p[cls == 0], p[cls == 1])
    idx = np.arange(len(p))
    h1, h2 = idx % 2 == 0, idx % 2 == 1
    ta = welch_t(p[h1 & (cls == 0)], p[h1 & (cls == 1)])
    tb = welch_t(p[h2 & (cls == 0)], p[h2 & (cls == 1)])
    conf = (np.abs(ta) > THRESH) & (np.abs(tb) > THRESH) & (np.sign(ta) == np.sign(tb))
    return t, int(conf.sum())


def t_vs_n(p, cls, steps=24):
    """max |t| over the window against the number of traces used (the first n)"""
    n = len(p)
    out = []
    for k in np.unique(np.linspace(max(40, n // steps), n, steps).astype(int)):
        a, b = p[:k][cls[:k] == 0], p[:k][cls[:k] == 1]
        if len(a) > 3 and len(b) > 3:
            out.append((int(k), float(np.abs(welch_t(a, b)).max())))
    return out


# ---------------------------------------------------------------------------- plots

def plot_t(path, t, title, n, sigma, order=1, label=LABEL):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    fig, ax = plt.subplots(figsize=(9, 3.2))
    ax.plot(np.clip(t, -60, 60) if order == 1 else t, lw=0.8, color="#1f4e79")
    for s in (-THRESH, THRESH):
        ax.axhline(s, color="#b03030", lw=0.8, ls="--")
    ax.set_xlabel("cycle in the window")
    ax.set_ylabel("Welch t (clipped at +-60)" if order == 1 else "Welch t")
    ax.set_title("%s\nN = %d traces, noise sigma = %g (placeholder). %s" % (title, n, sigma, label), fontsize=9)
    ax.grid(alpha=0.25)
    fig.tight_layout()
    fig.savefig(path, dpi=110)
    plt.close(fig)


def plot_heat(path, t, lo, title, n, sigma, label=LABEL):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    fig, ax = plt.subplots(figsize=(5.2, 4.6))
    m = np.abs(t)
    im = ax.imshow(m, origin="lower", cmap="Blues", extent=(lo, lo + m.shape[1], lo, lo + m.shape[0]))
    fig.colorbar(im, ax=ax, label="|t|")
    ax.set_xlabel("cycle j")
    ax.set_ylabel("cycle i")
    ax.set_title("%s\nN = %d, sigma = %g (placeholder). %s" % (title, n, sigma, label), fontsize=8)
    fig.tight_layout()
    fig.savefig(path, dpi=110)
    plt.close(fig)


# ---------------------------------------------------------------------------- self-checks

def selfcheck(verbose=True):
    """The test code must be able to fail and able to pass:
      1. synthetic traces with a planted first-order leak: must detect it, at the planted point only;
      2. pure noise: must not detect anything (false alarm rate over many runs near the theoretical one);
      3. a planted SECOND-order leak (two points that are shares of the class bit): first order must not see it,
         second order must;
      4. the same on a constant window (zero variance) must not divide by zero."""
    rng = np.random.default_rng(12345)
    res = {}
    L, N = 200, 2000
    cls = rng.integers(0, 2, N).astype(np.int8)
    x = rng.normal(0, 1, (N, L)).astype(np.float32)
    x[:, 77] += 0.3 * cls                                   # planted: 0.3 sigma at point 77
    t = welch_t(x[cls == 0], x[cls == 1])
    res["planted_first_order_max_t"] = float(np.abs(t).max())
    res["planted_first_order_at"] = int(np.abs(t).argmax())
    ok1 = np.abs(t).max() > THRESH and int(np.abs(t).argmax()) == 77 and (np.abs(np.delete(t, 77)) > THRESH).sum() == 0
    # noise only, 200 independent runs of 200 points: expected exceedances 200*200*P(|t|>4.5), P about 7e-6
    fa = 0
    for _ in range(200):
        c = rng.integers(0, 2, 1000).astype(np.int8)
        y = rng.normal(0, 1, (1000, L))
        fa += int((np.abs(welch_t(y[c == 0], y[c == 1])) > THRESH).sum())
    res["noise_only_exceedances_in_40000_points"] = fa
    ok2 = fa <= 2                                          # expected 40000 * 7e-6 = 0.3
    # second order: a mask m (random bit per trace) at point 50, m ^ s at point 120, s the class bit. Each point alone is
    # uniform, independent of s; together they reveal s.
    s = cls
    m = rng.integers(0, 2, N)
    z = rng.normal(0, 0.5, (N, L)).astype(np.float32)
    z[:, 50] += m
    z[:, 120] += (m ^ s)
    t1 = welch_t(z[s == 0], z[s == 1])
    t2 = second_order(z, s, 40, 130)
    res["second_order_planted_first_order_max_t"] = float(np.abs(t1).max())
    res["second_order_planted_second_order_max_t"] = float(np.abs(t2).max())
    i2, j2 = np.unravel_index(np.abs(t2).argmax(), t2.shape)
    res["second_order_planted_at"] = [int(i2) + 40, int(j2) + 40]
    ok3 = np.abs(t1).max() < THRESH and np.abs(t2).max() > THRESH and (i2 + 40, j2 + 40) == (50, 120)
    # no leak at second order: pure noise
    t2n = second_order(rng.normal(0, 1, (N, 90)).astype(np.float32), cls, 0, 90)
    res["second_order_noise_max_t"] = float(np.abs(t2n).max())
    ok4 = np.abs(t2n).max() < THRESH
    flat = np.ones((50, 10), dtype=np.float32)
    ok5 = np.all(np.isfinite(welch_t(flat[:25], flat[25:])))
    res["pass"] = bool(ok1 and ok2 and ok3 and ok4 and ok5)
    res["checks"] = {"planted first-order leak found, only there": bool(ok1), "pure noise gives no detection": bool(ok2),
                     "planted second-order leak: not seen at first order, found at second order at the planted pair": bool(ok3),
                     "second order on pure noise: no detection": bool(ok4), "flat window: no division by zero": bool(ok5)}
    if verbose:
        print(json.dumps(res, indent=1))
    return res


# ---------------------------------------------------------------------------- driver

def load_runs(build, target, seeds):
    parts = [load(os.path.join(BUILD, "%s_t%s_s%s.trace" % (build, target, s)),
                  os.path.join(BUILD, "%s_t%s_s%s.classes" % (build, target, s))) for s in seeds]
    global LAST_DROPPED
    LAST_DROPPED = sum(p[2] for p in parts)
    L = {p[0].shape[1] for p in parts}
    if len(L) != 1:
        raise SystemExit("runs differ in window length: %s" % sorted(L))
    return np.concatenate([p[0] for p in parts]), np.concatenate([p[1] for p in parts])


def cmd_test(name, sigma, n, build, target, seeds, model="hd", noise_seed=1):
    os.makedirs(OUT, exist_ok=True)
    tr, cls = load_runs(build, target, seeds)
    n = min(n, len(tr))
    tr, cls = tr[:n], cls[:n]
    rng = np.random.default_rng(noise_seed)
    p = make_power(tr, sigma, rng, MODELS[model])
    t, conf = first_order(p, cls)
    i = int(np.abs(t).argmax())
    res = {"name": name, "build": build, "target": int("".join(ch for ch in str(target) if ch.isdigit())), "n": int(n), "n_fixed": int((cls == 0).sum()),
           "n_random": int((cls == 1).sum()), "window_cycles": int(p.shape[1]), "sigma": sigma,
           "max_abs_t": float(np.abs(t[np.isfinite(t)]).max()), "at_cycle": i,
           "points_over_4_5": int((np.abs(t) > THRESH).sum()), "confirmed_in_both_halves": conf,
           "verdict": "FAIL (leaks)" if (np.abs(t) > THRESH).any() and conf > 0 else "pass (no leak seen)",
           "t_vs_n": t_vs_n(p, cls), "dropped_misaligned": LAST_DROPPED, "model": model, "label": LABELS[model]}
    # which component leaks: the t-test of each toggle-count column alone, noise added at the same sigma
    comp = {}
    for k, cname in enumerate(COLS):
        w = np.zeros(7, dtype=np.float32); w[k] = 1
        pk = make_power(tr, sigma, np.random.default_rng(noise_seed + 10 + k), w)
        tk = welch_t(pk[cls == 0], pk[cls == 1])
        comp[cname] = float(np.abs(tk).max())
    res["max_abs_t_by_component"] = comp
    res["mean_power_per_cycle"] = float(p.mean())
    res["signal_std_across_traces_per_cycle"] = float(p.std(0).mean())
    json.dump(res, open(os.path.join(OUT, name + ".json"), "w"), indent=1)
    plot_t(os.path.join(OUT, name + ".png"), t, name.replace("_", " "), n, sigma, label=LABELS[model])
    np.save(os.path.join(OUT, name + "_t.npy"), t.astype(np.float32))
    print(json.dumps({k: v for k, v in res.items() if k != "t_vs_n"}))
    return res


def cmd_order2(name, sigma, n, build, target, seeds, win=None, model="hd", noise_seed=2):
    os.makedirs(OUT, exist_ok=True)
    tr, cls = load_runs(build, target, seeds)
    n = min(n, len(tr))
    tr, cls = tr[:n], cls[:n]
    p = make_power(tr, sigma, np.random.default_rng(noise_seed), MODELS[model])
    lo, hi = (0, p.shape[1]) if win is None else win
    t1 = welch_t(p[cls == 0], p[cls == 1])
    t2 = second_order(p, cls, lo, hi)
    i, j = np.unravel_index(np.abs(t2).argmax(), t2.shape)
    res = {"name": name, "build": build, "target": int("".join(ch for ch in str(target) if ch.isdigit())), "n": int(n), "sigma": sigma, "window": [lo, hi],
           "first_order_max_abs_t": float(np.abs(t1).max()), "second_order_max_abs_t": float(np.abs(t2).max()),
           "second_order_at": [int(i) + lo, int(j) + lo], "second_order_pairs_over_4_5": int((np.abs(t2) > THRESH).sum()),
           "model": model, "label": LABELS[model]}
    json.dump(res, open(os.path.join(OUT, name + ".json"), "w"), indent=1)
    plot_heat(os.path.join(OUT, name + ".png"), t2, lo, name.replace("_", " "), n, sigma, LABELS[model])
    print(json.dumps(res))
    return res


if __name__ == "__main__":
    a = sys.argv[1:]
    if not a or a[0] == "selfcheck":
        r = selfcheck()
        os.makedirs(OUT, exist_ok=True)
        json.dump(r, open(os.path.join(OUT, "selfcheck.json"), "w"), indent=1)
        sys.exit(0 if r["pass"] else 1)
    elif a[0] == "test":
        mdl = os.environ.get("MODEL", "hd")
        cmd_test(a[1], float(a[2]), int(a[3]), a[4], a[5], a[6:], mdl)
    elif a[0] == "order2":
        w = None
        cmd_order2(a[1], float(a[2]), int(a[3]), a[4], a[5], [a[6]], (int(a[7]), int(a[8])) if len(a) > 8 else None, os.environ.get("MODEL", "hd"))
