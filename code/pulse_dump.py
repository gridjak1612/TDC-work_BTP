#!/usr/bin/env python3
"""pulse_dump.py -- folding step 3c: characterise the two-edge pulse from a
DUMP=1 capture (frame v5 CSV written by dump_taps.py: seq, raw, fine, valid).

    python code\\pulse_dump.py data\\raw\\dump_fold3c_ro7_<h>.csv

raw = 175-bit snapshot, bit i = sampled tap i (LSB first):
    0..31 launch, 32..167 fold (B..E), 168+j = tap 168+30j (counting).
Edge naming along increasing tap index (the direction of travel):
    RISING  edge (trailing, step-2 front) : 1 below, 0 above   ("10" going up)
    FALLING edge (leading)                : 0 below, 1 above   ("01" going up)
A negative pulse = rising edge at r, falling edge at f > r, width f - r.
Prints everything 3d needs: pulse widths, per-lap width change, lap lengths
(-> FOLD_W), narrowest pulse / gap (-> CNT_STEP), launch pulse width vs the
front (-> hit skew at C), and how often no pulse exists at all.
"""
import csv, sys
from collections import Counter

LAUNCH_W, FOLD_W, NCNT, CNT_STEP, C_TAP, TAU = 32, 136, 7, 30, 36, 17.26
SW = LAUNCH_W + FOLD_W + NCNT


def bits_of(h):
    v = int(h, 16)
    return [(v >> i) & 1 for i in range(SW)]


def maj5(b):
    w = len(b); o = b[:]
    for i in range(2, w - 2):
        o[i] = 1 if sum(b[i-2:i+3]) >= 3 else 0
    return o


def edges(fold):
    """[(pos_in_fold, 'r'|'f')], pos = index of the first tap AFTER the edge."""
    e = []
    for i in range(1, len(fold)):
        if fold[i-1] == 1 and fold[i] == 0: e.append((i, "r"))
        elif fold[i-1] == 0 and fold[i] == 1: e.append((i, "f"))
    return e


def pct(c, n):
    return f"{100.0 * c / max(n, 1):5.1f}%"


def hist_line(cnt, step=4, top=None):
    if not cnt: return "  (none)"
    lo, hi = min(cnt), max(cnt)
    out = []
    for b in range(lo - lo % step, hi + 1, step):
        n = sum(v for k, v in cnt.items() if b <= k < b + step)
        if n: out.append(f"{b}-{b+step-1}:{n}")
    return "  " + "  ".join(out)


def main(path):
    rows = list(csv.DictReader(open(path, newline="")))
    N = len(rows)
    raw_tr, clean_tr = Counter(), Counter()
    n_edges = Counter()
    no_pulse = in_launch = 0
    width = Counter()              # all complete pulses in the fold, taps
    width_by_r = {}                # rising-edge position band -> widths
    dwidth = Counter()             # older - newer pulse width in one snapshot (per-lap change)
    lap_r, lap_f = Counter(), Counter()
    gap = Counter()                # 1-region between pulses (falling of newer .. rising of older)
    launch_w = Counter()           # in-launch snapshots: falling-edge tap - front tap
    odd = Counter()

    for r in rows:
        b = bits_of(r["raw"])
        launch, fold = b[:LAUNCH_W], b[LAUNCH_W:LAUNCH_W + FOLD_W]
        raw_tr[len(edges(fold))] += 1
        fc = maj5(fold)
        e = edges(fc)
        clean_tr[len(e)] += 1
        lp = sum(launch)

        if lp < LAUNCH_W:          # front still in the launch section
            in_launch += 1
            if lp == 0:
                continue           # before the hit
            fs = [p for p, k in e if k == "f"]
            if len(e) == 1 and fs:
                launch_w[LAUNCH_W + fs[0] - lp] += 1
            elif e:
                odd["launch: unexpected edges " + "".join(k for _, k in e)] += 1
            continue

        if not e:
            no_pulse += 1
            odd["fold flat " + ("1s" if fc[0] else "0s")] += 1
            continue

        # pair each rising edge with the falling edge right above it
        pulses = []
        for i, (p, k) in enumerate(e):
            if k == "r" and i + 1 < len(e) and e[i+1][1] == "f":
                pulses.append((p, e[i+1][0]))
        seq = "".join(k for _, k in e)
        if "rr" in seq or "ff" in seq:
            odd["same-polarity edges adjacent: " + seq] += 1
        n_edges[len(e)] += 1
        for rr, ff in pulses:
            w = ff - rr
            width[w] += 1
            width_by_r.setdefault(rr // 34, Counter())[w] += 1
        # adjacent pulses in one snapshot: older is higher up
        for (r1, f1), (r2, f2) in zip(pulses, pulses[1:]):
            lap_r[r2 - r1] += 1
            lap_f[f2 - f1] += 1
            dwidth[(f2 - r2) - (f1 - r1)] += 1
            gap[r2 - f1] += 1

    print(f"{path}: {N} snapshots, front in launch {pct(in_launch, N)}, "
          f"no pulse in fold {no_pulse} ({pct(no_pulse, N)})")
    print("transitions in fold, raw   :", dict(sorted(raw_tr.items())))
    print("transitions in fold, maj5  :", dict(sorted(clean_tr.items())))

    print("\nLAUNCH pulse (front in launch): falling-edge tap - front tap, taps")
    print("  (= pulse width at birth; small/negative => hit reaches C late)")
    print(hist_line(launch_w, 2))

    print("\nPULSE WIDTH in the fold, taps (falling - rising):")
    print(hist_line(width, 2))
    if width:
        ws = sorted(width.elements())
        print(f"  min {ws[0]}  p1 {ws[len(ws)//100]}  median {ws[len(ws)//2]}  max {ws[-1]}"
              f"   (median {ws[len(ws)//2] * TAU:.0f} ps)")
    print("  by rising-edge position (34-tap bands, B = 0):")
    for band in sorted(width_by_r):
        c = width_by_r[band]; ws = sorted(c.elements())
        print(f"    r {band*34:3d}-{band*34+33:3d}: n {len(ws):6d}  median {ws[len(ws)//2]}  min {ws[0]}  max {ws[-1]}")

    print("\nPER-LAP WIDTH CHANGE (older - newer pulse, same snapshot), taps:")
    print(hist_line(dwidth, 2))
    if dwidth:
        ds = sorted(dwidth.elements())
        print(f"  median {ds[len(ds)//2]:+d} taps/lap ({ds[len(ds)//2] * TAU:+.0f} ps/lap)"
              f"  -> {'WIDENS' if ds[len(ds)//2] > 0 else 'NARROWS' if ds[len(ds)//2] < 0 else 'flat'}")

    print("\nLAP LENGTH, taps (older - newer edge, same snapshot):")
    print("  rising :", hist_line(lap_r, 2).strip())
    print("  falling:", hist_line(lap_f, 2).strip())
    if lap_r:
        print(f"  max rising lap {max(lap_r)}  max falling lap {max(lap_f)}"
              f"  -> FOLD_W must exceed {max(max(lap_r), max(lap_f))} (+ margin)")

    print("\nGAP between pulses (1-region), taps:")
    print(hist_line(gap, 4))
    mins = [min(width) if width else 0, min(gap) if gap else 0]
    print(f"  narrowest pulse {mins[0]}, narrowest gap {mins[1]} "
          f"-> CNT_STEP must be < {min(mins) if min(mins) else '?'}")

    print("\nEdges per snapshot (after maj5):", dict(sorted(n_edges.items())))
    if odd:
        print("\nUNEXPECTED patterns (top 10):")
        for k, v in odd.most_common(10):
            print(f"  {v:7d}  {k}")


if __name__ == "__main__":
    main(sys.argv[1])
