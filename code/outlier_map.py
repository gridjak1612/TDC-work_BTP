#!/usr/bin/env python3
"""outlier_map.py -- WHERE are the >200 ps outliers? (no rebuild needed)

Same pairing/LUT/residual as fold_lap_sigma.py. For every code of each chain:
outlier rate among the pairs that contain it. A chain whose outliers pile up
on a few codes is the broken one; the (lap, pos) of those codes says which
fold event causes it (old edge leaving E, new edge born at B, a fixed tap).

    python code\\outlier_map.py --lut-a data\\lut_fold3_ro7_a.csv --lut-b data\\lut_fold3_ro7_b.csv --eval $r11
"""
import argparse, csv
from collections import Counter, defaultdict

P, LAUNCH_W, FOLD_W = 5000.0, 32, 136


def load_lut(path):
    lut = {}
    for r in csv.DictReader(open(path, newline="")):
        lut[int(r["code"])] = float(r["t_ps"])
    return lut


def lp(code):
    if code < LAUNCH_W:
        return f"L{code}"
    n, p = divmod(code - LAUNCH_W, FOLD_W)
    return f"n{n}p{p:3d}"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--lut-a", required=True); ap.add_argument("--lut-b", required=True)
    ap.add_argument("--eval", required=True)
    ap.add_argument("--top", type=int, default=20)
    a = ap.parse_args()
    la, lb = load_lut(a.lut_a), load_lut(a.lut_b)
    rows = []
    for r in csv.DictReader(open(a.eval, newline="")):
        if not (int(r["valid_a"]) and int(r["valid_b"])):
            continue
        dc = int(r["d_coarse"]); dc = dc - 16384 if dc >= 8192 else dc
        if abs(dc) > 1:
            continue
        fa, fb = int(r["fine_a"]), int(r["fine_b"])
        if fa in la and fb in lb:
            rows.append((fa, fb, dc * P + lb[fb] - la[fa]))
    off = sorted(t for _, _, t in rows)[len(rows) // 2]
    tot_a, tot_b, out_a, out_b = Counter(), Counter(), Counter(), Counter()
    res_a, res_b = defaultdict(list), defaultdict(list)
    pairs = Counter()
    n_out = 0
    for fa, fb, t in rows:
        t -= off
        tot_a[fa] += 1; tot_b[fb] += 1
        if abs(t) > 200:
            n_out += 1
            out_a[fa] += 1; out_b[fb] += 1
            res_a[fa].append(t); res_b[fb].append(t)
            pairs[(fa, fb)] += 1
    print(f"{len(rows)} pairs, {n_out} outliers ({100.0 * n_out / len(rows):.3f}%)")

    for name, tot, out, res in (("A", tot_a, out_a, res_a), ("B", tot_b, out_b, res_b)):
        # concentration: share of all outliers carried by the top codes
        ranked = sorted(out, key=lambda c: -out[c])
        top_share = 100.0 * sum(out[c] for c in ranked[:a.top]) / max(n_out, 1)
        print(f"\nchain {name}: top {a.top} codes carry {top_share:.1f}% of all outliers")
        print(f"  {'code':>5} {'lap/pos':>9} {'outl':>7} {'of':>8} {'rate%':>6} {'median res ps':>13}")
        for c in ranked[:a.top]:
            v = sorted(res[c])
            print(f"  {c:5d} {lp(c):>9} {out[c]:7d} {tot[c]:8d} {100.0*out[c]/tot[c]:6.1f} {v[len(v)//2]:13.0f}")
        # outlier rate by position band, all laps together
        band = defaultdict(lambda: [0, 0])
        for c in tot:
            k = "launch" if c < LAUNCH_W else f"pos {((c - LAUNCH_W) % FOLD_W) // 8 * 8:3d}-{((c - LAUNCH_W) % FOLD_W) // 8 * 8 + 7:3d}"
            band[k][0] += out[c]; band[k][1] += tot[c]
        print(f"  outlier rate by fold position (8-tap bands, laps merged):")
        line = []
        for k in sorted(band, key=lambda s: (s != "launch", s)):
            o, t = band[k]
            line.append(f"{k}: {100.0*o/max(t,1):.1f}%")
        for i in range(0, len(line), 6):
            print("    " + "  ".join(line[i:i+6]))

    print(f"\nmost common outlier (code_a, code_b) pairs:")
    for (fa, fb), c in pairs.most_common(15):
        print(f"  A {fa:4d} ({lp(fa)})   B {fb:4d} ({lp(fb)})   x{c}")


if __name__ == "__main__":
    main()
