#!/usr/bin/env python3
"""Check a 1280x720 picture of the STFT demo (a simulation PPM, or a frame grabbed from the capture chain).

  board/stft_frame_check.py --grab out.png --tone-hz 1000      grab from /dev/video0 (YUYV, 60 frames discarded) and check
  board/stft_frame_check.py picture.png --tone-hz 1000         check a file
  board/stft_frame_check.py picture.png --chirp                 check that the bright line climbs (the on-chip chirp)
  board/stft_frame_check.py picture.png --calibrate            print the measured colour-bar colours against the ideal ones

What it looks for (layout of rtl/board/stft_vga.v: waterfall x 128..1151, y 96..607, 4 pixels per bin, 76.29 Hz per bin,
bin 0 at the bottom; colour bar x 1176..1199; peak marker x 1156..1169; ticks x 116..127; text 16x32 cells):
  frame      the grey rectangle round the waterfall (found by search, so a shifted picture still works)
  text       bright text pixels in the header rows and in the axis-label band
  ticks      the ten tick marks (0..9 kHz) at their rows
  colour bar the 'inferno' gradient, brightness rising upward, colours near the ideal ones (tolerance: the capture chain
             does not return ideal colours, e.g. pure red comes back as 238,0,0; --tol sets it, default 60 per channel)
  peak line  with --tone-hz: the brightest bin over the newest columns is the tone's, within --bins-tol bins, and the
             marker at the right is on the same row
Writes JSON (--json) and prints PASS or FAIL per item. Exit status 0 when every requested item passes. The tool never
opens /dev/video0 unless --grab is given."""
import argparse, json, subprocess, sys
import numpy as np
from PIL import Image

BIN_HZ = 39062.5 / 512
X0, X1, Y0, Y1 = 128, 1152, 96, 608
TICK_Y = [606, 554, 501, 449, 396, 344, 291, 239, 187, 134]


def inferno(n=256):
    from matplotlib import colormaps
    return (np.array([colormaps["inferno"](i / (n - 1))[:3] for i in range(n)]) * 255).round().astype(int)


def grab(out, dev="/dev/video0"):
    subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-f", "v4l2", "-input_format", "yuyv422",
                    "-video_size", "1280x720", "-i", dev, "-frames:v", "60", "-update", "1", "-y", out], check=True, timeout=60)


def find_frame(lum):
    """The grey frame lines: the column pair and the row pair with the strongest step. Returns (dx, dy) offsets from nominal."""
    best = None
    for dx in range(-16, 17):
        c = lum[Y0 + 40:Y1 - 40, X0 - 1 + dx].mean() + lum[Y0 + 40:Y1 - 40, X1 + dx].mean()
        if best is None or c > best[0]: best = (c, dx)
    dx = best[1]
    bestr = None
    for dy in range(-16, 17):
        c = lum[Y0 - 1 + dy, X0 + 40 + dx:X1 - 40 + dx].mean() + lum[Y1 + dy, X0 + 40 + dx:X1 - 40 + dx].mean()
        if bestr is None or c > bestr[0]: bestr = (c, dy)
    return dx, bestr[1], best[0] / 2, bestr[0] / 2


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("image", nargs="?")
    ap.add_argument("--grab"); ap.add_argument("--json")
    ap.add_argument("--tone-hz", type=float); ap.add_argument("--chirp", action="store_true")
    ap.add_argument("--tol", type=int, default=60); ap.add_argument("--bins-tol", type=float, default=1.5)
    ap.add_argument("--newest", type=int, default=60, help="newest waterfall columns used for the peak line")
    ap.add_argument("--calibrate", action="store_true")
    ap.add_argument("--cqt", action="store_true", help="the CQT view: 4 pixels per half-semitone entry from A2 (110 Hz), 24 entries per octave")
    a = ap.parse_args()
    path = a.image
    if a.grab:
        grab(a.grab); path = a.grab
    if not path:
        ap.error("an image or --grab is needed")
    img = np.asarray(Image.open(path).convert("RGB")).astype(int)
    res = {"image": path, "size": [img.shape[1], img.shape[0]], "items": {}}
    if img.shape[1] != 1280 or img.shape[0] != 720:
        res["items"]["size"] = {"pass": False, "note": "expected 1280x720"}
        return finish(a, res)
    lum = img.mean(axis=2)

    dx, dy, sx, sy = find_frame(lum)
    res["items"]["frame"] = {"pass": abs(dx) <= 3 and abs(dy) <= 3 and sx > 100 and sy > 100,
                             "offset_x": dx, "offset_y": dy, "grey_x": round(float(sx), 1), "grey_y": round(float(sy), 1)}
    ox, oy = dx, dy      # shift every nominal position by the measured offset

    # text: header rows (y 0..95) and the left label band
    hdr = lum[0 + max(0, oy):96 + oy, :]
    lab = lum[96 + oy:640 + oy, 16 + ox:112 + ox]
    nh, nl = int((hdr > 180).sum()), int((lab > 180).sum())
    res["items"]["text"] = {"pass": nh > 800 and nl > 150, "header_bright_pixels": nh, "axis_label_bright_pixels": nl}

    # ticks: grey (0x99) in x 116..127 at the ten rows (the octave A's for the CQT view: six long ticks from x 104), against the dark background around them
    tk = []
    for y in ([606, 510, 414, 318, 222, 126] if a.cqt else TICK_Y):
        x_a = 106 if a.cqt else 117
        seg = lum[y + oy, x_a + ox:127 + ox].mean()
        bg = lum[y + oy + 2, x_a + ox:127 + ox].mean()
        tk.append(bool(seg > bg + 60))
    res["items"]["ticks"] = {"pass": sum(tk) >= len(tk) - 1, "found": sum(tk), "of": len(tk)}

    # colour bar: x 1176..1199, y 96..607, level 255 at the top
    cm = inferno()
    col = img[Y0 + oy:Y1 + oy, 1180 + ox:1196 + ox].mean(axis=1)
    lv = np.clip(255 - (np.arange(512) // 2), 0, 255)
    ideal = (np.round(cm[lv] / 17) * 17).astype(int)
    err = np.abs(col - ideal).max(axis=1)
    bar_lum = col.mean(axis=1)
    rising = bool(np.corrcoef(-np.arange(512), bar_lum)[0, 1] > 0.9)
    res["items"]["colour_bar"] = {"pass": bool(rising and np.median(err) <= a.tol), "brightness_rises_upward": rising,
                                  "median_error": float(np.median(err)), "p95_error": float(np.percentile(err, 95)), "tol": a.tol}
    if a.calibrate:
        for yy in (0, 64, 128, 192, 256, 320, 384, 448, 511):
            print(f"bar row {yy:3d} level {lv[yy]:3d}: ideal {tuple(int(v) for v in ideal[yy])} measured {tuple(int(v) for v in col[yy])}")

    # the waterfall: per-bin brightness over the newest columns (the right edge of the plot)
    plot = img[Y0 + oy:Y1 + oy, X0 + ox:X1 + ox]
    binlum = plot.mean(axis=2).reshape(128, 4, 512, 2).mean(axis=(1, 3))[::-1]      # [bin 0 at index 0][column]
    new = binlum[:, -a.newest // 2:] if a.newest // 2 < 512 else binlum
    prof = new.mean(axis=1)
    pk = int(np.argmax(prof[2:])) + 2 if not a.cqt else int(np.argmax(prof[:120]))
    contrast = float(prof[pk] / (np.median(prof) + 1))
    res["measured"] = {"peak_bin": pk, "peak_hz": round(110 * 2 ** (pk / 24) if a.cqt else pk * BIN_HZ, 1), "peak_over_median": round(contrast, 1)}
    # the marker at the right (x 1156..1169): the white row
    mk = lum[Y0 + oy:Y1 + oy, 1158 + ox:1168 + ox].mean(axis=1)
    if mk.max() > 150:
        top = int(np.argmax(mk > 150)); mbin = 127 - (top + 2) // 4
        res["measured"]["marker_bin"] = int(mbin)
    if a.tone_hz:
        want = 24 * np.log2(a.tone_hz / 110.0) if a.cqt else a.tone_hz / BIN_HZ
        res["items"]["peak_line"] = {"pass": bool(abs(pk - want) <= a.bins_tol and contrast > 3), "expected_bin": round(want, 2),
                                     "measured_bin": pk, "contrast": round(contrast, 1)}
        # the line is along the whole width: the fraction of columns whose brightest bin is within 1 of the tone's
        cols = np.argmax(binlum[2:, :], axis=0) + 2
        nc = max(4, a.newest // 2)
        frac = float((np.abs(cols[-nc:] - want) <= a.bins_tol).mean())
        res["items"]["peak_line"]["fraction_of_newest_columns"] = round(frac, 2)
        res["items"]["peak_line"]["pass"] = bool(res["items"]["peak_line"]["pass"] and frac > 0.8)
        if "marker_bin" in res["measured"]:
            res["items"]["marker"] = {"pass": abs(res["measured"]["marker_bin"] - pk) <= 1, "marker_bin": res["measured"]["marker_bin"]}
    if a.chirp:
        cols = np.argmax(binlum[2:, :], axis=0) + 2
        bright = binlum.max(axis=0) > 60
        c = cols[bright]
        steps = np.diff(c)
        up = float((steps >= -1).mean()) if len(steps) else 0.0
        res["items"]["chirp"] = {"pass": bool(len(c) > 100 and up > 0.8 and c.max() - c.min() > 20),
                                 "columns_with_signal": int(bright.sum()), "fraction_non_decreasing": round(up, 2),
                                 "bin_range": [int(c.min()), int(c.max())] if len(c) else None}
    return finish(a, res)


def finish(a, res):
    ok = all(v["pass"] for v in res["items"].values())
    res["pass"] = bool(ok)
    for k, v in res["items"].items():
        print(f"{'PASS' if v['pass'] else 'FAIL'}  {k}: " + ", ".join(f"{kk}={vv}" for kk, vv in v.items() if kk != "pass"))
    if "measured" in res: print("measured:", res["measured"])
    print("FRAME CHECK", "PASS" if ok else "FAIL")
    if a.json:
        json.dump(res, open(a.json, "w"), indent=2, default=lambda o: o.item() if hasattr(o, "item") else str(o))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
