#!/usr/bin/env python3
"""diag_chain.py -- compare per-chain code histograms and A-B pair structure of
two read_tdc captures (a known-good build and a suspect build).

Usage (from the repo root):
    python code\\diag_chain.py GOOD.csv BAD.csv [--fold 136] [--launch 32]

Prints, per chain, for each file:
  - code range, number of codes in range, empty codes, and for the suspect file
    the codes whose density differs most from the good file (normalised);
  - empty / extra codes folded onto (lap, pos) with pos = (code - launch) % fold,
    to show whether the damage sits at fixed fold positions or at lap boundaries;
then the A-B pair difference (fine_a - fine_b, rows with d_coarse == 0 and both
valid): main peak, spread, and the satellite peaks that hold the outliers.
Reads only the columns d_coarse, fine_a, fine_b, valid_a, valid_b.
"""
import argparse
import collections
import csv
import statistics


def load(path):
    a, b, pairs = collections.Counter(), collections.Counter(), []
    with open(path, newline="") as fh:
        for r in csv.DictReader(fh):
            va, vb = int(r["valid_a"]), int(r["valid_b"])
            fa, fb, dc = int(r["fine_a"]), int(r["fine_b"]), int(r["d_coarse"])
            if va:
                a[fa] += 1
            if vb:
                b[fb] += 1
            if va and vb and dc == 0:
                pairs.append(fa - fb)
    return a, b, pairs


def span(h, trim=1e-5):
    """code range holding all but a tiny tail (drops a few stray codes)."""
    n = sum(h.values())
    lo_cut, hi_cut, acc = n * trim, n * (1 - trim), 0
    lo = hi = None
    for c in sorted(h):
        acc += h[c]
        if lo is None and acc > lo_cut:
            lo = c
        if hi is None and acc >= hi_cut:
            hi = c
    return lo, hi


def chain_report(name, hg, hb, fold, launch):
    print(f"\n=== chain {name} ===")
    for tag, h in (("good", hg), ("bad ", hb)):
        lo, hi = span(h)
        empty = [c for c in range(lo, hi + 1) if h.get(c, 0) == 0]
        print(f"  {tag}: n={sum(h.values())}  codes {lo}..{hi} ({hi - lo + 1} in range)  empty {len(empty)}")
        if empty:
            print("        empty (code:lap/pos): " +
                  " ".join(f"{c}:{(c - launch) // fold}/{(c - launch) % fold}" for c in empty[:40]) +
                  (" ..." if len(empty) > 40 else ""))
    ng, nb = sum(hg.values()), sum(hb.values())
    lo = min(span(hg)[0], span(hb)[0])
    hi = max(span(hg)[1], span(hb)[1])
    diffs = []
    for c in range(lo, hi + 1):
        pg, pb = hg.get(c, 0) / ng, hb.get(c, 0) / nb
        diffs.append((pb - pg, c, pg, pb))
    mean_p = 1.0 / (hi - lo + 1)
    print("  largest density changes bad - good (in units of the mean bin):")
    for d, c, pg, pb in sorted(diffs, key=lambda t: -abs(t[0]))[:12]:
        print(f"    code {c:4d} (lap {(c - launch) // fold}, pos {(c - launch) % fold:3d}): "
              f"good {pg / mean_p:5.2f}  bad {pb / mean_p:5.2f}")
    # where the bad file has mass the good file lacks, by lap
    by_lap = collections.defaultdict(float)
    for d, c, pg, pb in diffs:
        by_lap[(c - launch) // fold] += d
    print("  net density change per lap (bad - good, fraction of hits): " +
          "  ".join(f"lap {k}: {v:+.4f}" for k, v in sorted(by_lap.items())))


def pair_report(tag, pairs):
    if not pairs:
        print(f"  {tag}: no pairs")
        return
    med = statistics.median(pairs)
    core = [p for p in pairs if abs(p - med) <= 30]
    far = [p for p in pairs if abs(p - med) > 30]
    sd = statistics.pstdev(core) if len(core) > 1 else 0.0
    print(f"  {tag}: pairs {len(pairs)}  median {med:.0f}  core sd {sd:.2f} codes  "
          f"far (>30 codes from median) {len(far)} = {100.0 * len(far) / len(pairs):.3f} %")
    if far:
        hist = collections.Counter(int((p - med) // 8 * 8) for p in far)
        print("        far offsets from median (8-code bins, top 10): " +
              "  ".join(f"{k:+d}:{v}" for k, v in hist.most_common(10)))


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("good")
    ap.add_argument("bad")
    ap.add_argument("--fold", type=int, default=136, help="taps per fold lap (FOLD_W)")
    ap.add_argument("--launch", type=int, default=32, help="code offset of lap 0 (LAUNCH_W)")
    a = ap.parse_args()
    ga, gb, gp = load(a.good)
    ba, bb, bp = load(a.bad)
    print(f"good: {a.good}\nbad : {a.bad}")
    chain_report("A", ga, ba, a.fold, a.launch)
    chain_report("B", gb, bb, a.fold, a.launch)
    print("\n=== A-B pair difference (d_coarse == 0, both valid) ===")
    pair_report("good", gp)
    pair_report("bad ", bp)


if __name__ == "__main__":
    main()
