#!/usr/bin/env python3
"""fold_model_z.py -- Option 3: Zhou-style sum-of-all-edges encoder for the fold TDL.
Bit-exact reference for fold_decode_z.v.

Code (11 bits):
    C = lc + S + FOLD_W * X
  lc : popcount of the 32 RAW launch taps (ones-counter, bubble tolerant)
  S  : Zhou interleaved sum. Sub-segment k (k = 0..M-1) is
         [launch tap 31] + fold taps k, k+M, ..., k+16M + [cnt0]      (19 samples, M = 8)
       every level change into sample j (j = 1..18) adds j-1. For a bubble-free
       sub-segment an edge at fold position p adds ceil((p-k)/M); summed over k
       that is exactly p (0..136). So S = sum of the positions of ALL edges in the fold.
  X  : edges already past E = 2 * (rising edges, 1->0 going up, inside cnt0..cnt7)
       + 1 if cnt0 == 0 (a pulse straddles E: its leading edge is past E).
  Each edge adds +1 per tap of delay while in the fold and FOLD_W once past E, so C
  is non-decreasing in time.
Valid:
  lc != 0 only (as in Zhou: no validity rules). lc == 0 -> fine 0, valid 0.
  A "same change count in every sub-segment" check was tried and dropped: on the
  real ea73937 dumps it rejected 10.6 % of snapshots, and every rejected snapshot
  that could be compared sat within 8 codes of the board's code (bottom-of-fold
  bubbles carry weights 0 and 1 and barely move S).

    python fold_model_z.py --gen fold_z_vectors.txt [--dump ..\\data\\dump_*.csv ...]
    python fold_model_z.py --screen ..\\data\\dump_fold4_ea73937_ro7.csv
"""
import argparse, collections, csv, math, random
import fold_model3 as fm

LAUNCH_W, FOLD_W, NCNT = fm.LAUNCH_W, fm.FOLD_W, fm.NCNT
SW = fm.SW
M = 8
FINE_BITS = 11
FMAX = (1 << FINE_BITS) - 1


def subsegment(bits, k, m=M):
    la_top = bits[LAUNCH_W - 1]
    fold = bits[LAUNCH_W:LAUNCH_W + FOLD_W]
    cnt0 = bits[LAUNCH_W + FOLD_W]
    return [la_top] + fold[k::m] + [cnt0]


def decode_z(bits, m=M):
    """bits: SW ints (LSB first). Returns (fine, valid) exactly as fold_decode_z."""
    lc = sum(bits[:LAUNCH_W])
    cnt = bits[LAUNCH_W + FOLD_W:]
    s = 0
    for k in range(m):
        sub = subsegment(bits, k, m)
        s += sum(j - 1 for j in range(1, len(sub)) if sub[j] != sub[j-1])
    nr = sum(1 for j in range(1, NCNT) if cnt[j-1] == 1 and cnt[j] == 0)
    x = 2 * nr + (1 if cnt[0] == 0 else 0)
    if lc == 0:
        return 0, 0
    return min(lc + s + FOLD_W * x, FMAX), 1


def etop_fix(bits, e=LAUNCH_W + FOLD_W):
    """Top-of-fold bubble fix, bit-exact mirror of snapshot_fold ETOP_FIX = 1: if cnt0
    (bit e) reads 1 and the 1..3 fold bits just below it read 0 with a 1 below them,
    those bits become 1. Idempotent. Used by fold_model_ze (ETOP_FIX builds)."""
    b = list(bits)
    if b[e] == 1:
        z = 0
        while z < 4 and b[e - 1 - z] == 0:
            z += 1
        if 1 <= z <= 3:                       # z <= 3 means bit e-1-z is a 1
            for i in range(z):
                b[e - 1 - i] = 1
    return b


def to_hex(bits):
    return fm.to_hex(bits)


# same API as fold_model3, so dump_taps.py --model fold_model_z works
CNT_STEP = fm.CNT_STEP
majority5 = fm.majority5
from_hex = fm.from_hex
decode = decode_z


def gen(path, n, seed, dumps):
    rng = random.Random(seed)
    vecs = []
    for raw in dumps:                                   # real hardware snapshots first
        vecs.append(fm.from_hex(raw))
    for i in range(n):
        k = i % 4
        if k == 0:
            b = [rng.getrandbits(1) for _ in range(SW)]
        elif k == 1:
            b = fm.snapshot(rng.uniform(-5, 320), rng, rng.uniform(106, 131),
                            rng.uniform(48, 64), rng.uniform(-2, 16), 0.3)
        elif k == 2:
            b = fm.snapshot(rng.uniform(0, 320), rng, rng.uniform(106, 131),
                            rng.uniform(48, 64), rng.uniform(-2, 16), 0.0)
            for _ in range(rng.randint(1, 6)):
                b[rng.randrange(SW)] ^= 1
        else:                                           # all-ones / all-zeros / sparse corners
            b = [1] * SW if rng.random() < 0.3 else [0] * SW
            for _ in range(rng.randint(0, 4)):
                b[rng.randrange(SW)] ^= 1
        vecs.append(b)
    with open(path, "w") as f:
        for b in vecs:
            fine, v = decode_z(b)
            f.write(f"{to_hex(b)} {fine} {v}\n")
    inval = sum(1 for b in vecs if decode_z(b)[1] == 0)
    print(f"{path}: {len(vecs)} vectors ({len(dumps)} real snapshots), {inval} invalid")


def screen(paths, p_ps=5000.0):
    """Code-density quantisation floor (calib_report formula) of decode_z vs the
    board's fine, on raw dump CSVs (seq, raw, fine, valid)."""
    def floor(codes):
        c = collections.Counter(codes); n = len(codes); lo, hi = min(c), max(c)
        w = [c.get(k, 0) / n * p_ps for k in range(lo, hi + 1)]
        W = [x for x in w if x > 0]
        return len(W), len(w) - len(W), math.sqrt(sum(x ** 3 for x in W) / (12 * sum(W)))
    for p in paths:
        rows = [(r["raw"], int(r["fine"])) for r in csv.DictReader(open(p))]
        cache = {}
        z = []
        nval = 0
        for raw, _ in rows:
            if raw not in cache:
                cache[raw] = decode_z(fm.from_hex(raw))
            c, v = cache[raw]
            nval += v
            if v:
                z.append(c)
        for name, codes in (("board fine", [f for _, f in rows]), ("decode_z (valid)", z)):
            nz, zw, q = floor(codes)
            print(f"{p}: {name:18s} codes {nz:4d}  zero-width {zw:4d}  range {min(codes)}..{max(codes)}  floor {q:5.2f} ps")
        print(f"{p}: decode_z valid {nval}/{len(rows)} rows ({100 * nval / len(rows):.3f} %)")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--gen")
    ap.add_argument("--n", type=int, default=6000)
    ap.add_argument("--seed", type=int, default=5)
    ap.add_argument("--dump", nargs="*", default=[])
    ap.add_argument("--screen", nargs="*")
    a = ap.parse_args()
    if a.gen:
        raws = []
        for p in a.dump:
            raws += sorted({r["raw"] for r in csv.DictReader(open(p))})
        gen(a.gen, a.n, a.seed, sorted(set(raws)))
    if a.screen:
        screen(a.screen)


if __name__ == "__main__":
    main()
