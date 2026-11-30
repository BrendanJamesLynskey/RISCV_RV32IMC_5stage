#!/usr/bin/env python3
"""Checks the board-top simulation (tb/tb_stft_top.v) against the integer model: every frame of the USB stream must equal
the model's frame computed from the same PDM bits (or the same on-chip tone) through the CIC model, bit for bit, at a
sample offset the checker finds; the peak must be the tone's frequency; the header must agree with the firmware's claims.
  check_stft_e2e.py <prefix> --bits FILE --k0 N [--gain G]      microphone path (sigma-delta bits)
  check_stft_e2e.py <prefix> --tone-hz F [--amp-sh S] [--gain G]  on-chip tone path
Prints one line per frame and 'E2E PASS' / 'E2E FAIL ...'; exit status 0 on pass."""
import argparse, os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "model"))
sys.path.insert(0, os.path.join(HERE, "..", "..", "..", "board"))
import cic_model, tone_model, stft_model as M, stft_frames as SF

ap = argparse.ArgumentParser()
ap.add_argument("prefix")
ap.add_argument("--bits"); ap.add_argument("--k0", type=int, default=0)
ap.add_argument("--tone-hz", type=float); ap.add_argument("--amp-sh", type=int, default=0)
ap.add_argument("--gain", type=int, default=0)
ap.add_argument("--expect-xbrvdsp", type=int, default=-1)
ap.add_argument("--peak-tol-hz", type=float, default=20.0)
ap.add_argument("--cqt", action="store_true", help="the CQT view: 512 new samples per frame, state from zero at the first frame")
a = ap.parse_args()

fr = list(SF.frames(SF.read_sim_stream(a.prefix + "_stream.txt")))
print(f"{len(fr)} valid stream frames")
if not fr:
    print("E2E FAIL no frames"); sys.exit(1)
if a.bits:
    bits = [int(l) for l in open(a.bits) if l.strip()]
    samples = cic_model.cic_decimate(bits[a.k0:])
else:
    ftw = tone_model.ftw_for(a.tone_hz)
    nbit = 64 * (512 * (len(fr) + 2) + 600)
    # the CIC takes the source's bit from before the strobe's update: one bit late (the reset value, 1, first)
    samples = cic_model.cic_decimate([1] + tone_model.tone_bits(ftw, nbit, a.amp_sh))
print(f"{len(samples)} model samples")

if a.cqt:
    import cqt_model as CQ
    def expand(d60):
        return CQ.display_row(d60)[:120]
    off = None
    for o in range(0, 400, 2):
        r = CQ.CQT().frame(samples[o:o + 512])
        if expand(r["d"]) == fr[0][1][:120]:
            off = o; break
    if off is None:
        print("E2E FAIL: CQT frame 0 matches the model at no sample offset"); sys.exit(1)
    print(f"CQT frame 0 = model samples {off}..{off + 511}")
    c = CQ.CQT(); ok = bad = 0
    for i, (h, d) in enumerate(fr):
        r = c.frame(samples[off + 512 * i: off + 512 * (i + 1)])
        pb, phz = CQ.peak(r["L"], r["mags"])
        same = expand(r["d"]) == d[:120]
        good = same and phz == h["peak_hz"] and h["peak_bin"] == 2 * pb
        ok += good; bad += (not good)
        print(f"  frame {i} seq {h['seq']}: {'bytes equal' if same else 'DIFFERENT'}, peak {h['peak_hz']} Hz (model {phz}) cycles {h['cycles']} load {h['load_pct']} % flags {h['flag_names']}")
    cond = [all(h["flags"] & 2 for h, _ in fr)]
    if a.tone_hz: cond.append(all(abs(h["peak_hz"] - a.tone_hz) <= a.peak_tol_hz for h, _ in fr[6:]))
    if a.expect_xbrvdsp >= 0: cond.append(all(h["flags"] & 1 == a.expect_xbrvdsp for h, _ in fr))
    if bad == 0 and all(cond):
        print(f"E2E PASS: {ok}/{len(fr)} CQT frames bit-exact against the model"); sys.exit(0)
    print(f"E2E FAIL: {ok}/{len(fr)} match, conditions {cond}"); sys.exit(1)

def model_d(o):
    return M.frame(samples[o:o + 512], a.gain)["d"]

# find the alignment of the first frame: an even sample offset where every one of the 128 bytes matches
off = None
d0 = fr[0][1]
for o in range(0, len(samples) - 512, 2):
    if model_d(o) == d0:
        off = o; break
if off is None:
    print("E2E FAIL: frame 0 matches the model at no sample offset"); sys.exit(1)
print(f"frame 0 = model samples {off}..{off + 511}")
ok = bad = 0
nxt = off
for i, (h, d) in enumerate(fr):
    # frames follow at +128 unless the firmware dropped some; try +128 first, then later ones
    found = None
    for step in (128, 256, 384, 512):
        o = nxt + (step if i else 0)
        if o + 512 > len(samples): break
        m = M.frame(samples[o:o + 512], a.gain)
        if m["d"] == d:
            found = (o, m); break
    if not found:
        bad += 1; print(f"  frame {i} seq {h['seq']}: NO MATCH"); continue
    o, m = found; nxt = o; ok += 1
    hz_ok = m["peak_hz"] == h["peak_hz"] and m["peak_bin"] == h["peak_bin"]
    if not hz_ok: bad += 1
    print(f"  frame {i} seq {h['seq']} samples {o}: bytes equal, peak {h['peak_hz']} Hz bin {h['peak_bin']} "
          f"(model {m['peak_hz']} Hz) cycles {h['cycles']} load {h['load_pct']} % clip {h['clip']} flags {h['flag_names']}")
cond = []
if a.bits or a.tone_hz:
    f = a.tone_hz if a.tone_hz else None
    if f: cond.append(all(abs(h["peak_hz"] - f) <= a.peak_tol_hz for h, _ in fr[1:]))
if a.expect_xbrvdsp >= 0:
    cond.append(all(h["flags"] & 1 == a.expect_xbrvdsp for h, _ in fr))
if bad == 0 and all(cond) and ok == len(fr):
    print(f"E2E PASS: {ok}/{len(fr)} frames bit-exact against the model"); sys.exit(0)
print(f"E2E FAIL: {ok}/{len(fr)} frames match, {bad} bad, conditions {cond}"); sys.exit(1)
