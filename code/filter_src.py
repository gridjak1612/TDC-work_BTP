#!/usr/bin/env python3
"""filter_src.py -- keep only frames from one event source (src column).
    python code\\filter_src.py IN.csv OUT.csv --src 1      (1=RO7, 2=RO11, 3=DPS, 0=ext)
"""
import argparse, csv
from collections import Counter

ap = argparse.ArgumentParser()
ap.add_argument("inp"); ap.add_argument("out"); ap.add_argument("--src", type=int, required=True)
a = ap.parse_args()
seen, kept = Counter(), 0
with open(a.inp, newline="") as fi, open(a.out, "w", newline="") as fo:
    r = csv.DictReader(fi)
    w = csv.DictWriter(fo, fieldnames=r.fieldnames); w.writeheader()
    for row in r:
        s = int(row["src"]); seen[s] += 1
        if s == a.src:
            w.writerow(row); kept += 1
print(f"{a.inp}: sources {dict(seen)} -> kept {kept} frames of src {a.src} in {a.out}")
