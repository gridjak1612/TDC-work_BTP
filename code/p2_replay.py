#!/usr/bin/env python3
"""p2_replay.py -- Part 2 offline study, steps 1-2: replay raw chain-A dumps through the
decoder model and measure what the line itself shows (read-only; sandbox analysis).

    python p2_replay.py ..\\data\\dump_zc5p2_5455407_ro7.csv [--etop] [--label 5455407+ETOP]
           [--taps-out ..\\data\\p2_taps_5455407.csv] [--period 5000]

Input: dump_taps.py CSV (seq, raw, fine, valid); raw = 176-bit snapshot, bit i = tap i
(0..31 launch, 32..167 fold, 168..175 counting taps cnt0..cnt7, pitch 22). RO7 hits are
uniform in phase, so every histogram below is a code-density measurement.

Prints:
  1. replay: decode_z (fold_model_z, = fold_decode_z.v) of every raw snapshot, after
     etop_fix if --etop (= snapshot_fold ETOP_FIX = 1, i.e. a Build 6/7 line); mismatches
     against the board's fine (expected 0 without --etop on a non-ETOP build);
  2. code density of the replayed codes: distinct codes, zero-width codes inside the span,
     LSB, quantisation floor sqrt(sum w^3 / (12 sum w)) (calib_report's formula), with the
     bin widths w = H / sum(H) * period;
  3. per-tap delays measured from the snapshots themselves:
     - launch taps: P(lc = j) * period, lc = popcount of the 32 launch bits (the front sits
       between taps j-1 and j). Absolute, in ps. Only taps the capture rule can show are used
       (CAP2 fires once the front is past tap 8, so lc < 9 never occurs);
     - fold taps 1..135: occupancy of a level change between fold taps p-1 and p after a
       5-tap majority filter (one transition per edge; raw bits are also printed), scaled so
       the fold mean equals the launch mean (same CARRY4 column type). Shape measured, scale
       assumed;
     - even/odd and position-mod-4 means (the CARRY4 bin pattern, ~28.6 / 4.7 ps on the
       unfolded baseline);
  4. edges (raw level changes) per snapshot in the fold.
--taps-out writes tap,section,tau_ps; --hist-out writes code,count (input of p2_shift.py).
ASCII output only.
"""
import argparse, collections, csv, math, os, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fold_model_z as fz                      # noqa: E402
import fold_model3 as fm                       # noqa: E402  (majority5 = the old bubble filter)

LAUNCH_W, FOLD_W, NCNT, SW = fz.LAUNCH_W, fz.FOLD_W, fz.NCNT, fz.SW


def bits_of(h):
    v = int(h, 16)
    return [(v >> i) & 1 for i in range(SW)]


def floor_of(hist, period):
    """hist: code -> count (valid codes). Returns dict like calib_report's figures."""
    codes = sorted(hist)
    n = sum(hist.values())
    lo, hi = codes[0], codes[-1]
    w = [hist.get(c, 0) / n * period for c in range(lo, hi + 1)]
    W = [x for x in w if x > 0]
    q = math.sqrt(sum(x ** 3 for x in W) / (12 * sum(W)))
    return dict(n=n, lo=lo, hi=hi, distinct=len(W), zero=sum(1 for x in w if x == 0),
                lsb=period / len(W), floor=q, wmax=max(W))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("csv")
    ap.add_argument("--etop", action="store_true", help="apply etop_fix before decoding (Build 6/7 line)")
    ap.add_argument("--label", default="")
    ap.add_argument("--period", type=float, default=5000.0, help="ps (clk200 = 5000)")
    ap.add_argument("--taps-out")
    ap.add_argument("--hist-out", help="code,count of the replayed codes (input of p2_shift.py)")
    ap.add_argument("--max", type=int, default=0, help="use only the first N snapshots (0 = all)")
    a = ap.parse_args()

    hist = collections.Counter()
    lc_h = collections.Counter()
    occ = [0] * FOLD_W
    occf = [0] * FOLD_W
    edges_h = collections.Counter()
    n = mism = mism_ref = inval = 0
    with open(a.csv, newline="") as fh:
        for r in csv.DictReader(fh):
            bits = bits_of(r["raw"])
            n += 1
            lc_h[sum(bits[:LAUNCH_W])] += 1
            fold = bits[LAUNCH_W:LAUNCH_W + FOLD_W]
            ne = 0
            for p in range(1, FOLD_W):
                if fold[p] != fold[p - 1]:
                    occ[p] += 1
                    ne += 1
            edges_h[ne] += 1
            ff = fm.majority5(fold)
            for p in range(1, FOLD_W):
                if ff[p] != ff[p - 1]:
                    occf[p] += 1
            f0, v0 = fz.decode_z(bits)
            if (f0, v0) != (int(r["fine"]), int(r["valid"])):
                mism_ref += 1
            if a.etop:
                bits = fz.etop_fix(bits)
            f, v = fz.decode_z(bits)
            if not v:
                inval += 1
                continue
            hist[f] += 1
            if a.max and n >= a.max:
                break

    tag = a.label or os.path.basename(a.csv)
    print(f"== p2_replay {tag}: {n} snapshots, ETOP {'on' if a.etop else 'off'}")
    print(f"  replay without ETOP vs board fine/valid: {mism_ref} mismatches"
          f"{'  (board decodes as the model)' if mism_ref == 0 else '  <-- the board does NOT decode as this model'}")
    print(f"  invalid after replay: {inval}")
    s = floor_of(hist, a.period)
    print(f"  code density: span {s['lo']}..{s['hi']}, {s['distinct']} distinct codes, {s['zero']} zero-width inside the span")
    print(f"  LSB {s['lsb']:.2f} ps, widest bin {s['wmax']:.1f} ps, quantisation floor {s['floor']:.2f} ps")

    # launch-tap delays (absolute, reachable taps only) and fold-tap delays (shape, scaled to the launch mean)
    j0 = min((j for j in range(1, LAUNCH_W) if lc_h.get(j, 0) > 0), default=1)
    tau_l = {j: lc_h.get(j, 0) / n * a.period for j in range(j0, LAUNCH_W)}
    lm = sum(tau_l.values()) / len(tau_l)
    omf = sum(occf[1:]) / (FOLD_W - 1)
    tau_f = {p: (occf[p] / omf * lm if omf else 0.0) for p in range(1, FOLD_W)}
    om = sum(occ[1:]) / (FOLD_W - 1)
    tau_fr = {p: (occ[p] / om * lm if om else 0.0) for p in range(1, FOLD_W)}
    print(f"  launch taps {j0}..31 (reachable): mean {lm:.2f} ps/tap (absolute, from P(lc = j)); P(lc = 32) = {lc_h.get(32, 0) / n:.3f}")
    print(f"  fold taps 1..135 (majority-filtered occupancy, scaled to the launch mean): sum {sum(tau_f.values()):.0f} ps")

    def pattern(tau, off):
        ev = [t for i, t in tau.items() if (i + off) % 2 == 0]
        od = [t for i, t in tau.items() if (i + off) % 2 == 1]
        m4 = [sum(t for i, t in tau.items() if (i + off) % 4 == k) / max(1, sum(1 for i in tau if (i + off) % 4 == k))
              for k in range(4)]
        return sum(ev) / len(ev), sum(od) / len(od), m4
    for name, tau, off in (("launch", tau_l, 0), ("fold (filtered)", tau_f, LAUNCH_W), ("fold (raw bits)", tau_fr, LAUNCH_W)):
        e, o, m4 = pattern(tau, off)
        print(f"  {name}: even taps {e:.1f} ps, odd taps {o:.1f} ps (ratio {max(e, o) / max(1e-9, min(e, o)):.2f}); "
              f"tap mod 4 = 0/1/2/3: " + " / ".join(f"{x:.1f}" for x in m4))
    tot = sum(edges_h.values())
    print("  raw level changes per snapshot in the fold: " +
          ", ".join(f"{k}: {100 * v / tot:.1f} %" for k, v in sorted(edges_h.items()) if v / tot >= 0.001))
    if a.taps_out:
        with open(a.taps_out, "w", newline="") as fh:
            w = csv.writer(fh)
            w.writerow(["tap", "section", "tau_ps"])
            for j in range(j0, LAUNCH_W):
                w.writerow([j, "launch", f"{tau_l[j]:.3f}"])
            for p in range(1, FOLD_W):
                w.writerow([LAUNCH_W + p, "fold", f"{tau_f[p]:.3f}"])
        print(f"  per-tap delays -> {a.taps_out}")
    if a.hist_out:
        with open(a.hist_out, "w", newline="") as fh:
            w = csv.writer(fh)
            w.writerow(["code", "count"])
            for c in sorted(hist):
                w.writerow([c, hist[c]])
        print(f"  code histogram -> {a.hist_out}")


if __name__ == "__main__":
    main()
