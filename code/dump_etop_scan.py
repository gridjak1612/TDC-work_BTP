#!/usr/bin/env python3
"""dump_etop_scan.py DUMP.csv [...] -- top-of-fold runt readings and what ETOP_FIX does to them.

For each chain-A raw dump: snapshots with cnt0 = 1 and a 1..3-tap zero run at the top of
the fold (bits 165-167) bounded by a 1 below (= what snapshot_fold ETOP_FIX removes), by
run width; and the code span / zero-width codes before and after fold_model_z.etop_fix.
"""
import csv, collections, sys
import fold_model3 as fm, fold_model_z as z

E = z.LAUNCH_W + z.FOLD_W


def desc(c):
    ks = sorted(k for k in c if k > 0)
    lo, hi = ks[0], ks[-1]
    return f"{lo}..{hi} span {hi - lo + 1} zero-width {sum(1 for k in range(lo, hi + 1) if c[k] == 0)}"


for f in sys.argv[1:]:
    n = 0; wid = collections.Counter(); c0 = collections.Counter(); c1 = collections.Counter()
    moves = collections.Counter()
    for r in csv.DictReader(open(f)):
        b = fm.from_hex(r["raw"]); n += 1
        a = z.decode_z(b)[0]; fb = z.etop_fix(b); p = z.decode_z(fb)[0]
        c0[a] += 1; c1[p] += 1
        if fb != b:
            k = sum(1 for i in range(1, 4) if b[E - i] != fb[E - i])
            wid[k] += 1; moves[(a, p)] += 1
    t = sum(wid.values())
    print(f"{f}\n  {n} snapshots; runts at E: {t} ({100 * t / n:.3f} %), by width {dict(sorted(wid.items()))}")
    print(f"  codes before: {desc(c0)}\n  codes after : {desc(c1)}")
    print("  largest code moves (from, to): n ->", moves.most_common(6))
