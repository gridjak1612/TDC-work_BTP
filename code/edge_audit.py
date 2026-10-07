#!/usr/bin/env python3
"""edge_audit.py -- does fold_decode2 pick a FAKE rising edge?

Runs fold_decode2's edge logic (5-tap majority, rising = 1->0 going up,
reference = highest rising edge) on raw snapshots from a DUMP capture and
checks the structure around the edge it picks. Fold = 136 taps after a
32-tap launch in both 3c and step-3 geometry; counting taps are not used.

    python code\\edge_audit.py data\\raw\\dump_fold3c_ro7_3b2d657.csv

FAKE spike = a 1-run inside a pulse (fall .. rise) shorter than --spike taps.
If the picked edge is the top of such a spike, the decoder reports a position
inside the pulse instead of the pulse's real trailing edge.
"""
import argparse, csv
from collections import Counter

LAUNCH_W, FOLD_W = 32, 136


def maj5(b):
    w = len(b); o = [0] * w
    o[0] = 1 if sum(b[0:3]) >= 1 else 0
    o[1] = 1 if sum(b[0:4]) >= 2 else 0
    for i in range(2, w - 2):
        o[i] = 1 if sum(b[i-2:i+3]) >= 3 else 0
    o[w-2] = 1 if sum(b[w-4:w]) >= 3 else 0
    o[w-1] = 1 if sum(b[w-3:w]) >= 3 else 0
    return o


def runs(f):
    """[(value, start, end_exclusive)]"""
    out, s = [], 0
    for i in range(1, len(f) + 1):
        if i == len(f) or f[i] != f[s]:
            out.append((f[s], s, i)); s = i
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("csv")
    ap.add_argument("--spike", type=int, default=12, help="1-runs shorter than this inside the fold = suspicious")
    ap.add_argument("--zero", type=int, default=20, help="0-runs (pulses) shorter than this = suspicious")
    ap.add_argument("--show", type=int, default=12)
    a = ap.parse_args()

    n = n_fold = n_bad = 0
    kinds, one_runs, zero_runs, spacing = Counter(), Counter(), Counter(), Counter()
    shown = 0
    for r in csv.DictReader(open(a.csv, newline="")):
        v = int(r["raw"], 16)
        bits = [(v >> i) & 1 for i in range(LAUNCH_W + FOLD_W)]
        n += 1
        if sum(maj5(bits[:LAUNCH_W])) < LAUNCH_W:
            continue
        n_fold += 1
        f = maj5(bits[LAUNCH_W:])
        rs = runs(f)
        rise = [i for i in range(1, FOLD_W) if f[i-1] == 1 and f[i] == 0]
        # interior runs (not touching B or E) tell us about spikes / short pulses
        for val, s, e in rs:
            if s > 0 and e < FOLD_W:
                (one_runs if val else zero_runs)[e - s] += 1
        if len(rise) == 2:
            spacing[rise[1] - rise[0]] += 1
        if not rise:
            continue
        top = max(rise)
        # the 1-run that ends at `top` (just below the picked edge)
        below = next((e - s, s) for val, s, e in rs if val == 1 and e == top)
        # the 0-run that starts at `top`
        above = next((e - s, e) for val, s, e in rs if val == 0 and s == top)
        kind = None
        if below[1] > 0 and below[0] < a.spike:
            kind = f"picked edge tops a 1-spike <{a.spike} taps (fake)"
        elif above[1] < FOLD_W and above[0] < a.zero:
            kind = f"picked edge starts a 0-run <{a.zero} taps (short pulse)"
        if kind:
            n_bad += 1; kinds[kind] += 1
            if shown < a.show:
                shown += 1
                s = "".join(str(x) for x in f)
                print(f"  seq {r['seq']:>3} fine {r['fine']:>4} rises {rise}  {s}")
    print(f"\n{n} snapshots, {n_fold} with the front past B")
    print(f"picked edge suspicious: {n_bad} = {100.0 * n_bad / max(n_fold, 1):.2f}% of fold snapshots")
    for k, c in kinds.most_common():
        print(f"  {c:7d}  {k}")
    print("\ninterior 1-run lengths (gaps; spikes are the short ones):")
    print("  " + "  ".join(f"{k}:{c}" for k, c in sorted(one_runs.items()) if k < 40 or c > 50))
    print("interior 0-run lengths (pulses; bubbles are the short ones):")
    print("  " + "  ".join(f"{k}:{c}" for k, c in sorted(zero_runs.items()) if k < 30 or c > 50))
    print("spacing of the two rising edges when two are present (should be one lap, ~105-125):")
    print("  " + "  ".join(f"{k}:{c}" for k, c in sorted(spacing.items())))


if __name__ == "__main__":
    main()
