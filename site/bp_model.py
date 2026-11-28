"""Functional model of the five BP_KIND predictors (rtl/core/branch_predictor.v):
256 entries indexed by pc[8:1], 8-bit global history, counters start weakly
not-taken, history and chooser as in the RTL. Each branch is predicted and then
trained at once; the RTL trains a few cycles later, so its counts differ slightly."""
N, GH = 256, 8


def run(stream):
    kinds = ["never taken", "1-bit", "2-bit (default)", "gshare", "tournament"]
    mis = [0] * 5
    b1 = [0] * N; b2 = [1] * N; gc = [1] * N; ch = [1] * N; ghr = 0
    for pc, t in stream:
        i = (pc >> 1) & (N - 1); gi = i ^ (ghr & ((1 << GH) - 1))
        loc, glb = b2[i] >> 1, gc[gi] >> 1
        pred = [0, b1[i], loc, glb, glb if ch[i] >> 1 else loc]
        for k in range(5):
            mis[k] += pred[k] != t
        b1[i] = t
        b2[i] = min(3, b2[i] + 1) if t else max(0, b2[i] - 1)
        gc[gi] = min(3, gc[gi] + 1) if t else max(0, gc[gi] - 1)
        if loc != glb:
            ch[i] = min(3, ch[i] + 1) if glb == t else max(0, ch[i] - 1)
        ghr = ((ghr << 1) | t) & ((1 << GH) - 1)
    return kinds, mis
