#!/usr/bin/env python3
"""pulse_width_z.py -- measured negative-pulse widths of chain A from a DUMP=1
raw capture (dump_taps.py CSV: seq, raw, fine, valid), against the build gate.

    python pulse_width_z.py ..\\data\\dump_zc5p2_7039878_ro7.csv ^
           [--gate ..\\data\\build_fold_zc5p2_dump_7039878.txt]

raw = 176-bit snapshot, bit i = sampled tap i (LSB first):
    0..31 launch, 32..167 fold, 168..175 = counting taps cnt0..cnt7 (pitch 22).
Method (same as the 2026-11-17 v3/v5 analysis in the results doc):
  pulse  = a run of >= 4 zeros inside the fold section (bits 32..167), RAW bits
           (no bubble filter), with a 1 directly below AND directly above it,
           both inside the fold section; width = run length in taps.
  thirds = the run's lower edge (first zero) in fold positions 0..44 / 45..90 / 91..135.
  cnt 1011 = snapshots with cnt0..cnt3 = 1,0,1,1 (only cnt1 inside the pulse;
           10 773x in v5, 0x in v3). Also printed: any isolated single 0 in cnt0..7.
Percentiles: sorted widths, index int(p * n) (p1 = 1 %, p10 = 10 %).

Verdict (stated thresholds): PASS if min width > CNT_STEP (22) and cnt 1011 = 0.
The gate comparison (median vs the predicted range of chan_a from the
build_report summary) is reported, not gated: the model was calibrated on one
build (v5: predicted 31..35, median 30..34).
Output is ASCII only.
"""
import argparse, csv, re, sys
from collections import Counter

LAUNCH_W, FOLD_W, NCNT, CNT_STEP = 32, 136, 8, 22
SW = LAUNCH_W + FOLD_W + NCNT
MINRUN = 4
TOPX = 8          # secondary stat: ignore pulses whose upper edge is in the top TOPX fold taps
REF = [("v3 0457563 (clean)", (31, 31, 38, 49, 62), (48, 52)),
       ("v5 2c347a8 (bad)", (15, 18, 22, 32, 46), (30, 34))]


def bits_of(h):
    v = int(h, 16)
    return [(v >> i) & 1 for i in range(SW)]


def pulses(fold, minrun=MINRUN):
    """[(start, width)] of zero-runs >= minrun bounded by 1 on both sides inside fold."""
    out, i, n = [], 0, len(fold)
    while i < n:
        if fold[i] == 0:
            j = i
            while j < n and fold[j] == 0:
                j += 1
            if i > 0 and j < n and fold[i - 1] == 1 and fold[j] == 1 and j - i >= minrun:
                out.append((i, j - i))
            i = j
        else:
            i += 1
    return out


def pct(ws, p):
    return ws[min(len(ws) - 1, int(p * len(ws)))]


def gate_pred(path):
    txt = open(path, "rb").read().decode("utf-8", "replace")
    m = re.search(r"pulse chan_a: ([\d.]+) \.\. ([\d.]+) taps", txt)
    return (float(m.group(1)), float(m.group(2))) if m else None


def analyse(path):
    rows = list(csv.DictReader(open(path, newline="")))
    n = len(rows)
    widths, thirds, thirds_end = [], {0: [], 1: [], 2: []}, {0: [], 1: [], 2: []}
    per_snap = Counter()
    p1011 = single0 = 0
    narrow_snaps = 0
    for r in rows:
        b = bits_of(r["raw"])
        fold = b[LAUNCH_W:LAUNCH_W + FOLD_W]
        cnt = b[LAUNCH_W + FOLD_W:]
        ps = pulses(fold)
        per_snap[len(ps)] += 1
        for s, w in ps:
            widths.append(w)
            thirds[min(2, s * 3 // FOLD_W)].append(w)
            if s + w < FOLD_W - TOPX:
                thirds_end[min(2, s * 3 // FOLD_W)].append(w)
        if any(w <= CNT_STEP for _, w in ps):
            narrow_snaps += 1
        if cnt[:4] == [1, 0, 1, 1]:
            p1011 += 1
        if any(cnt[j - 1] == 1 and cnt[j] == 0 and cnt[j + 1] == 1 for j in range(1, NCNT - 1)):
            single0 += 1
    return dict(n=n, widths=sorted(widths), thirds=thirds, thirds_end=thirds_end, per_snap=per_snap,
                p1011=p1011, single0=single0, narrow_snaps=narrow_snaps)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("csv")
    ap.add_argument("--gate", help="build_<tag>_<h>.txt from build_report.tcl (for the predicted width)")
    a = ap.parse_args()
    r = analyse(a.csv)
    ws = r["widths"]
    print(f"{a.csv}: {r['n']} snapshots, {len(ws)} pulses (zero-runs >= {MINRUN} taps, bounded by 1s, bits 32..167)")
    print("pulses per snapshot:", ", ".join(f"{k}: {v}" for k, v in sorted(r["per_snap"].items())))
    if not ws:
        print("NO PULSES FOUND -> PULSE CHECK FAIL")
        sys.exit(1)
    st = (ws[0], pct(ws, 0.01), pct(ws, 0.10), pct(ws, 0.50), ws[-1])
    print("chain A pulse width, taps   min / p1 / p10 / median / max")
    print(f"  this dump                  {st[0]:3d} / {st[1]:3d} / {st[2]:3d} / {st[3]:3d} / {st[4]:3d}"
          f"   (median {st[3] * 17.3:.0f} ps at 17.3 ps/tap)")
    for lab, ref, _ in REF:
        print(f"  {lab:26s} {ref[0]:3d} / {ref[1]:3d} / {ref[2]:3d} / {ref[3]:3d} / {ref[4]:3d}")
    med3 = []
    for k in range(3):
        t = sorted(r["thirds"][k])
        med3.append(t[len(t) // 2] if t else None)
    lo = ["0-44", "45-90", "91-135"]
    print("median per third of the fold (by lower edge): " +
          "  ".join(f"{lo[k]}: {med3[k] if med3[k] is not None else '-'} (n {len(r['thirds'][k])})" for k in range(3)))
    print("  refs: " + "   ".join(f"{lab} {rng[0]}-{rng[1]}" for lab, _, rng in REF))
    hist = Counter((w // 4) * 4 for w in ws)
    print("histogram (4-tap bins): " + "  ".join(f"{k}-{k + 3}:{v}" for k, v in sorted(hist.items())))
    inner = sorted(w for k in range(3) for w in r["thirds_end"][k])
    if inner:
        print(f"same, pulses ending below fold pos {FOLD_W - TOPX} only (the E end has a known ragged-edge artifact): "
              f"min {inner[0]} / p1 {pct(inner, 0.01)} / median {pct(inner, 0.5)} (n {len(inner)})")
    nn = sum(1 for w in ws if w <= CNT_STEP)
    n30 = sum(1 for w in ws if w < 30)
    print(f"pulses <= CNT_STEP ({CNT_STEP}): {nn}   pulses < 30: {n30}   snapshots with a pulse <= {CNT_STEP}: {r['narrow_snaps']}")
    print(f"cnt0..3 = 1011: {r['p1011']}   (v3 0, v5 10 773)    any isolated single 0 in cnt0..7: {r['single0']}")
    if a.gate:
        g = gate_pred(a.gate)
        if g:
            mid = (g[0] + g[1]) / 2
            d = st[3] - mid
            inside = g[0] - 1 <= st[3] <= g[1] + 1
            print(f"gate prediction chan_a {g[0]:.1f} .. {g[1]:.1f} taps; measured median {st[3]} "
                  f"({d:+.1f} vs mid) -> {'AGREES (within 1 tap)' if inside else 'DIFFERS: gate model off by %.1f taps' % d}")
        else:
            print(f"gate file {a.gate}: no 'pulse chan_a' line found")
    ok = ws[0] > CNT_STEP and r["p1011"] == 0
    print(f"margin: narrowest pulse {ws[0]} taps vs CNT_STEP {CNT_STEP} -> {ws[0] - CNT_STEP:+d} taps")
    print("PULSE CHECK PASS" if ok else "PULSE CHECK FAIL")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
