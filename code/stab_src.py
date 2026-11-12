#!/usr/bin/env python3
"""stab_src.py -- per-source A-B offsets and chunk stability for ONE bitstream.

    python code\\stab_src.py --cal RO7.csv RO7.csv RO11.csv DPS.csv [--chunks 12]

LUT and pair maths are imported from calib_report.py (same code-density LUT,
same |d_coarse| <= 1 pairs, same median offset), so numbers are comparable
with calib_report. The LUT is built from --cal (filter it to one source first).

Per capture: n pairs, median A-B offset, offset relative to the FIRST capture,
sigma_pair with all pairs (as calib_report) and with |res| < 200 ps only
(core jitter, outliers excluded), outlier %, then the same per chunk
(equal frame-count chunks; at ~18k frames/s a 120 s capture -> 12 x ~10 s).
"""
import argparse, math, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import calib_report as cr


def stats(res):
    if not res:
        return 0, float('nan'), float('nan'), float('nan')
    core = [x for x in res if abs(x) < 200.0]
    def sd(v):
        if len(v) < 2:
            return float('nan')
        m = sum(v) / len(v)
        return math.sqrt(sum((x - m) ** 2 for x in v) / len(v))
    return len(res), sd(res), sd(core), 100.0 * (len(res) - len(core)) / len(res)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--cal', required=True)
    ap.add_argument('--rail-max', type=int, default=1023)
    ap.add_argument('--chunks', type=int, default=12)
    ap.add_argument('evals', nargs='+')
    a = ap.parse_args()
    cr.RAIL = (0, a.rail_max)

    rc = cr.load(a.cal)
    la = cr.chain(rc, rc, 0)['lut']
    lb = cr.chain(rc, rc, 1)['lut']
    print(f"LUT from {a.cal} ({len(rc)} frames)\n")
    print(f"{'capture':44s} {'pairs':>8s} {'offset':>9s} {'vs 1st':>8s} "
          f"{'sig_all':>8s} {'sig_core':>8s} {'outl%':>7s}")
    ref = None
    for path in a.evals:
        rows = cr.load(path)
        off, _, res = cr.pairs(rows, la, lb)
        if ref is None:
            ref = off
        n, s_all, s_core, outl = stats(res)
        print(f"{os.path.basename(path):44s} {n:8d} {off:9.1f} {off - ref:8.1f} "
              f"{s_all:8.2f} {s_core:8.2f} {outl:7.3f}")
        k = max(1, len(rows) // a.chunks)
        line_o, line_s = [], []
        for i in range(a.chunks):
            part = rows[i * k:(i + 1) * k] if i < a.chunks - 1 else rows[i * k:]
            if not part:
                continue
            o, _, r = cr.pairs(part, la, lb)
            line_o.append(f"{o - ref:7.1f}")
            line_s.append(f"{stats(r)[2]:7.2f}")
        print(f"   chunk offset vs 1st (ps):{''.join(line_o)}")
        print(f"   chunk sigma_core   (ps):{''.join(line_s)}")
        print()
    print("sigma_core = sigma_pair of pairs with |res| < 200 ps; divide by sqrt(2) for per-channel.")


if __name__ == '__main__':
    main()
