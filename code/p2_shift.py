#!/usr/bin/env python3
"""p2_shift.py -- Part 2 offline study, step 3 (resolution part): what would a second pulse
in the same line do to the quantisation floor? Built only from MEASURED bins (sandbox).

    python p2_shift.py ..\\data\\p2_hist_5455407_etop.csv [--period 5000] [--dmin 100]
           [--dmax 2500] [--spread 75] [--rest 11.1] [--label 5455407+ETOP]

Input: code,count from p2_replay.py --hist-out (RO7 code density of a raw dump).
Model:
  - today's code staircase c(t) is known exactly from the code density: code k occupies
    w_k = count_k / N * period, so its bin edges B = cumulative sums of w (ps);
  - a second pulse in the same line crosses the same taps as the first, Delta later, so it
    adds a step at every edge in B shifted by Delta. The 4-edge staircase has the union of
    B and (B + Delta) as its edges. Shifted edges past the period are wrapped (mod period):
    the fold repeats its tap pattern every lap, so the local mix of bin widths is kept; the
    exact boundary near the wrap point is an approximation;
  - floor(Delta) = sqrt(sum w^3 / (12 sum w)) of the union partition (calib_report formula).
Assumptions (state them with any number from here): the decoder sums all four edges
(fold_decode_z does, while pulses and gaps stay wider than the counting pitch), the new
pulse sees the same tap delays as the old one, and nothing else in sigma changes
(sigma^2 = floor^2 + rest, rest = 11.1 ps^2 from Build 7).
Reports: today's floor; floor over Delta in [dmin, dmax]: min / median / max and the best
Delta; the best Delta again averaged over +-spread ps (build-to-build routing changes the
real Delta by tens of ps); projected sigma and sigma^2 gain in dB for each case.
ASCII output only.
"""
import argparse, csv, math, statistics


def floor_from_edges(edges, period):
    e = sorted(edges)
    w = [b - a for a, b in zip(e, e[1:])] + [period - e[-1] + e[0]]
    w = [x for x in w if x > 1e-9]
    return math.sqrt(sum(x ** 3 for x in w) / (12 * sum(w))), len(w)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("hist")
    ap.add_argument("--period", type=float, default=5000.0)
    ap.add_argument("--dmin", type=float, default=100.0, help="ps, smallest Delta to consider")
    ap.add_argument("--dmax", type=float, default=2500.0, help="ps, largest Delta to consider")
    ap.add_argument("--step", type=float, default=1.0, help="ps")
    ap.add_argument("--spread", type=float, default=75.0, help="ps, +- window for the robust value")
    ap.add_argument("--rest", type=float, default=11.1, help="ps^2, non-quantisation part of sigma^2")
    ap.add_argument("--label", default="")
    a = ap.parse_args()

    hist = {}
    with open(a.hist, newline="") as fh:
        for r in csv.DictReader(fh):
            hist[int(r["code"])] = int(r["count"])
    n = sum(hist.values())
    codes = sorted(hist)
    t, B = 0.0, []
    for c in range(codes[0], codes[-1] + 1):
        B.append(t)
        t += hist.get(c, 0) / n * a.period
    B = sorted(set(round(x, 6) for x in B))
    q0, nb0 = floor_from_edges(B, a.period)

    deltas, floors = [], []
    d = a.dmin
    while d <= a.dmax + 1e-9:
        E = B + [(x + d) % a.period for x in B]
        q, _ = floor_from_edges(E, a.period)
        deltas.append(d)
        floors.append(q)
        d += a.step
    k = min(range(len(floors)), key=lambda i: floors[i])
    win = max(1, int(round(a.spread / a.step)))
    robust = []
    for i in range(len(floors)):
        lo, hi = max(0, i - win), min(len(floors), i + win + 1)
        robust.append(statistics.mean(floors[lo:hi]))
    kr = min(range(len(robust)), key=lambda i: robust[i])

    def sig(q):
        return math.sqrt(q * q + a.rest)

    def gain(q):
        return 10 * math.log10((q0 * q0 + a.rest) / (q * q + a.rest))
    tag = a.label or a.hist
    print(f"== p2_shift {tag}: {n} hits, {nb0} occupied bins, today's floor {q0:.2f} ps "
          f"(sigma {sig(q0):.2f} ps with rest {a.rest} ps^2)")
    med = statistics.median(floors)
    print(f"  second pulse, Delta {a.dmin:.0f}..{a.dmax:.0f} ps: floor min {floors[k]:.2f} (Delta {deltas[k]:.0f}) / "
          f"median {med:.2f} / max {max(floors):.2f} ps; ideal halving {q0 / 2:.2f} ps")
    print(f"  best Delta averaged over +-{a.spread:.0f} ps: {deltas[kr]:.0f} ps -> floor {robust[kr]:.2f} ps")
    for name, q in (("best", floors[k]), ("robust best", robust[kr]), ("median Delta", med), ("worst", max(floors))):
        print(f"    {name:12s}: floor {q:.2f} ps -> sigma {sig(q):.2f} ps, sigma^2 gain {gain(q):+.2f} dB "
              f"(before any C / T_dead cost)")
    frac = sum(1 for q in floors if q <= q0 / math.sqrt(2)) / len(floors)
    print(f"  fraction of Delta values with floor <= today / sqrt(2): {100 * frac:.1f} %")


if __name__ == "__main__":
    main()
