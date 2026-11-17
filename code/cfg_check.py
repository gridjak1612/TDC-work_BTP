#!/usr/bin/env python3
"""cfg_check.py -- check that every frame of a read_tdc.py capture carries the
expected cfg = {encoder_id[2:0], dual_snap, source[1:0]}.

    python cfg_check.py ..\\data\\x_ro7_raw.csv --want 41      (FOLD_Z + CAP2, RO7)
    python cfg_check.py ..\\data\\x_dps_raw.csv --want 43      (FOLD_Z + CAP2, DPS)

Prints the frame count per cfg (decoded) and exits 1 if any frame has another
cfg or the file has no frames. Replaces `Import-Csv | Group-Object cfg`
(same answer, much faster on 120 s captures).
"""
import argparse, csv, sys
from collections import Counter

SRC = {0: "ext", 1: "RO7", 2: "RO11", 3: "DPS"}


def describe(cfg):
    return f"enc {cfg >> 3}, dual_snap {(cfg >> 2) & 1}, src {cfg & 3} ({SRC[cfg & 3]})"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("csv")
    ap.add_argument("--want", type=int, required=True)
    a = ap.parse_args()
    cnt = Counter()
    with open(a.csv, newline="") as fh:
        for r in csv.DictReader(fh):
            cnt[int(r["cfg"])] += 1
    n = sum(cnt.values())
    print(f"{a.csv}: {n} frames")
    for c, k in sorted(cnt.items()):
        print(f"  cfg {c:3d} = {describe(c)}: {k} frames{'' if c == a.want else '   <-- UNEXPECTED'}")
    if n == 0:
        print("CFG CHECK FAIL: no frames")
        sys.exit(1)
    if set(cnt) != {a.want}:
        print(f"CFG CHECK FAIL: expected only cfg {a.want} ({describe(a.want)})")
        sys.exit(1)
    print(f"CFG CHECK PASS: all {n} frames cfg {a.want}")


if __name__ == "__main__":
    main()
