#!/usr/bin/env python3
"""srcdep.py -- is the per-source A-B offset just a re-weighting of ONE
code-dependent A-B error curve? (no build needed; uses existing captures)

    python code\\srcdep.py --cal RO7.csv RO7.csv RO11.csv DPS.csv [--bins 25]

LUT from --cal (calib_report maths). For every pair (|d_coarse| <= 1) the raw
A-B time r = d*P + tB - tA is binned by tA (chain A time, 0..5000 ps).
Per source and bin: share of events (%) and MEDIAN r minus the cal median.

Test: predicted offset of source X = sum_bins share_X(bin) * median_REF(bin),
REF = the first capture. If predicted ~= actual for every source, the
"source dependence" is the sources weighting a common code-dependent A-B
error differently -> a calibration effect (fixable with a per-time A-B
correction), not hit-path physics. If predicted stays ~0 while actual is
-120/+190, the bias is real per-source timing.
"""
import argparse, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import calib_report as cr


def raw(rows, la, lb):
    out = []
    for dc, fa, fb, va, vb in rows:
        if not (va and vb):
            continue
        ta, tb = la.get(fa), lb.get(fb)
        if ta is None or tb is None:
            continue
        s = cr.signed(dc)
        if abs(s) > 1:
            continue
        out.append((ta, s * cr.P + tb - ta))
    return out


def med(v):
    v = sorted(v)
    return v[len(v) // 2] if v else None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--cal', required=True)
    ap.add_argument('--rail-max', type=int, default=1023)
    ap.add_argument('--bins', type=int, default=25)
    ap.add_argument('evals', nargs='+')
    a = ap.parse_args()
    cr.RAIL = (0, a.rail_max)
    rc = cr.load(a.cal)
    la = cr.chain(rc, rc, 0)['lut']
    lb = cr.chain(rc, rc, 1)['lut']
    r0 = med([r for _, r in raw(rc, la, lb)])
    nb, bw = a.bins, cr.P / a.bins

    per = []
    for path in a.evals:
        pr = raw(cr.load(path), la, lb)
        bins = [[] for _ in range(nb)]
        for ta, r in pr:
            i = min(nb - 1, max(0, int(ta / bw)))
            bins[i].append(r - r0)
        n = len(pr)
        share = [len(b) / n for b in bins]
        mb = [med(b) for b in bins]
        actual = med([r - r0 for _, r in pr])
        per.append((os.path.basename(path), share, mb, actual))

    names = [p[0][:18] for p in per]
    print("bin = chain-A time window; per source: share of events %, median A-B (ps, vs cal median)")
    print(f"{'tA (ps)':>11s} " + " ".join(f"{nm:>22s}" for nm in names))
    for i in range(nb):
        cells = []
        for _, share, mb, _ in per:
            m = "   --" if mb[i] is None else f"{mb[i]:7.1f}"
            cells.append(f"{100 * share[i]:6.2f}% {m:>14s}")
        print(f"{i * bw:5.0f}-{(i + 1) * bw:5.0f} " + " ".join(f"{c:>22s}" for c in cells))

    ref_mb = per[0][2]
    print("\nre-weighting test (REF curve = first capture):")
    print(f"{'capture':44s} {'actual':>9s} {'predicted':>10s} {'unexplained':>12s}")
    for name, share, mb, actual in per:
        pred = sum(s * m for s, m in zip(share, ref_mb) if m is not None)
        print(f"{name:44s} {actual:9.1f} {pred:10.1f} {actual - pred:12.1f}")
    print("\nAlso compare the median columns bin by bin: if the curves of all sources lie on")
    print("top of each other, the A-B error depends on time-in-period, not on the source.")


if __name__ == '__main__':
    main()
