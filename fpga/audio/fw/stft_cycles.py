#!/usr/bin/env python3
"""Cycle table from the marks file of run_stft.sh: frames in order are plain case 0 (cold), plain case 0 (warm),
plain cases 1.., then the same for Xbrvdsp. Prints the warm cycles per phase, averaged over the cases."""
import sys
ev = [tuple(map(int, l.split())) for l in open(sys.argv[1]) if l.strip()]
frames, cur = [], None
for m, c in ev:
    if m == 20: cur = {20: c}
    elif m in (10, 11, 12, 13, 14) and cur is not None: cur[m] = c
    elif m == 25 and cur is not None:
        cur[25] = c; frames.append(cur); cur = None
ncase = len(frames) // 2 - 0
per = (len(frames)) // 2           # frames per build
def phases(fr):
    return [fr[11] - fr[10], fr[12] - fr[11], fr[13] - fr[12], fr[14] - fr[13], fr[25] - fr[20]]
names = ["gain", "window+copy", "FFT", "magnitudes", "frame total"]
res = {}
for b, label in ((0, "plain RV32IMC"), (1, "Xbrvdsp")):
    fr = frames[b * per:(b + 1) * per]
    cold, warm = phases(fr[0]), [phases(f) for f in fr[1:]]
    avg = [sum(w[i] for w in warm) / len(warm) for i in range(5)]
    res[label] = avg
    print(f"{label:<16}" + "".join(f"{n}={a:9.0f}  " for n, a in zip(names, avg)) + f"(cold total {cold[4]})")
p, x = res["plain RV32IMC"], res["Xbrvdsp"]
print("speed-up per phase: " + "  ".join(f"{n} {a / b:.2f}x" for n, a, b in zip(names, p, x)))
hop = 128 * 1280
for label, v in res.items():
    print(f"{label}: {v[4]:.0f} cycles per frame, {100 * v[4] / hop:.1f} % of the {hop}-cycle hop period at 50 MHz")
# the CQT frames (marks 30..35): 2 builds x 2 cases x 5 frames; the first frame of each case is cold-ish, so it is excluded
cq = []
cur = None
for m, c in ev:
    if m == 30: cur = c
    elif m == 35 and cur is not None: cq.append(c - cur); cur = None
if cq:
    per = len(cq) // 2
    chop = 512 * 1280
    print("CQT frame (512 new samples, 5 octaves; hop period %d cycles):" % chop)
    for b, label in ((0, "plain RV32IMC"), (1, "Xbrvdsp")):
        v = cq[b * per:(b + 1) * per]
        v = [x for i, x in enumerate(v) if i % (per // 2) != 0]
        print(f"  {label:<16}{sum(v) / len(v):10.0f} cycles per CQT frame, {100 * sum(v) / len(v) / chop:.1f} % of the hop period")
