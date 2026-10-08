#!/usr/bin/env python3
"""te_model.py -- step 6b (non-folded TWO-EDGE control): bit-exact reference
for te_decode.v plus a physical snapshot generator.

    python te_model.py --gen te_vectors.txt [--n 4000] [--seed 3]
    python te_model.py --check te_vectors.txt te_tb_out.txt
    python te_model.py --selftest

Chain (te_tdl): W taps, plain carry chain (no fold). Node C at C_TAP, S = hit,
DI = 1. Static (before the hit): taps 0..C-1 = 0, C.. = 1. After the hit one
NEGATIVE pulse travels up: taps [0, r) = 1 (behind the rising front), [r, f)
= 0 (pulse body), [f, W) = 1 (ahead of the falling edge launched at C).

Decode (after the 5-tap majority filter g, virtual 1s below bit 0):
  hit   = g[0]
  rise  = 1->0 transitions g[i-1]=1, g[i]=0  (i = 1..W-1)  -> r = i
  fall  = 0->1 transitions g[i-1]=0, g[i]=1  (i = 1..W-1)  -> f = i
  no hit (g[0] = 0): fine = 0; valid = (#rise == 0) & (#fall == 1)
  hit             : fine = r + f;  valid = (#rise == 1) & (#fall == 1)
                                          & (f - r >= ZRUN)
  A pulse whose falling edge has left the chain (no fall) is INVALID.
  Single-edge code (for comparison) = r.
"""
import argparse, random, sys

W, C_TAP, ZRUN, FINE_BITS = 416, 36, 6, 10


# ----------------------------------------------------------- RTL mirror
def majority5(bits):
    """bubble_correction: virtual 1s below bit 0, virtual 0s above the top."""
    w = len(bits)
    out = [0] * w
    out[0] = 1 if sum(bits[0:3]) >= 1 else 0
    out[1] = 1 if sum(bits[0:4]) >= 2 else 0
    for i in range(2, w - 2):
        out[i] = 1 if sum(bits[i-2:i+3]) >= 3 else 0
    out[w-2] = 1 if sum(bits[w-4:w]) >= 3 else 0
    out[w-1] = 1 if sum(bits[w-3:w]) >= 3 else 0
    return out


def decode(bits):
    """bits: W ints, LSB first. Returns (fine, valid) exactly as te_decode."""
    g = majority5(bits)
    rise = [i for i in range(1, W) if g[i-1] == 1 and g[i] == 0]
    fall = [i for i in range(1, W) if g[i-1] == 0 and g[i] == 1]
    r = f = 0                             # RTL: OR of the edge indices (exact when
    for i in rise: r |= i                 # there is exactly one; the code of an
    for i in fall: f |= i                 # invalid snapshot is don't-care but bit-exact)
    if g[0] == 0:
        return 0, int(len(rise) == 0 and len(fall) == 1)
    ok = len(rise) == 1 and len(fall) == 1 and (f - r) >= ZRUN
    fmax = (1 << FINE_BITS) - 1
    return min(r + f, fmax), int(ok)


# ----------------------------------------------------------- generator
def snapshot(t, w, rng, bubble_p):
    """t: rising front position (taps after the hit at tap 0), w: pulse width.
    Falling edge f = max(C, t + w) (C may fire before or after the hit)."""
    if t < 0:
        return [0 if i < C_TAP else 1 for i in range(W)]
    r = t
    f = max(C_TAP, t + w)
    bits = []
    for i in range(W):
        bits.append(1 if (i < r or i >= f) else 0)
    if bubble_p > 0:
        for q in (r, f):
            if rng.random() < bubble_p:
                i = int(round(q + rng.uniform(-1.0, 1.0)))
                if 0 <= i < W:
                    bits[i] ^= 1
    return bits


def to_hex(bits):
    v = 0
    for i, b in enumerate(bits):
        v |= (b & 1) << i
    return f"{v:0{(W + 3) // 4}x}"


def from_hex(s):
    v = int(s, 16)
    return [(v >> i) & 1 for i in range(W)]


def gen(path, n, seed):
    rng = random.Random(seed)
    lines, bad, n_valid, n_clean_inval = [], 0, 0, 0
    for i in range(n):
        w = rng.uniform(30, 80)
        kind = rng.random()
        if kind < 0.04:
            t = -1
        elif kind < 0.10:                    # falling edge near / past the chain end
            t = rng.uniform(W - w - 8, W - w + 8)
        else:
            t = rng.uniform(0, 340)          # ~5.8 ns at 17 ps/tap
        t = int(round(t)) if t >= 0 else -1
        bub = 0.0 if i % 2 == 0 else 0.3
        bits = snapshot(t, int(round(w)), rng, bub)
        fine, valid = decode(bits)
        n_valid += valid
        if t >= 2:                           # t = 0..1 reads as "no hit" (code 0), as on the baseline
            fexp = max(C_TAP, t + int(round(w)))
            if valid and fexp < W and abs(fine - (t + fexp)) > 2:
                bad += 1
                if bad <= 5:
                    print(f"  off: t={t} w={w:.1f} fine={fine} expect={t + fexp}")
            if valid and fexp >= W:
                bad += 1
                if bad <= 5:
                    print(f"  valid but fall past the chain end: t={t} w={w:.1f} fine={fine}")
            if bub == 0.0 and t >= 1 and fexp < W - 2 and not valid:
                n_clean_inval += 1
        lines.append(f"{to_hex(bits)} {fine} {valid}")
    with open(path, "w") as fh:
        fh.write("\n".join(lines) + "\n")
    print(f"{n} vectors -> {path}: {n_valid} valid, {bad} valid codes off by >2 taps, "
          f"{n_clean_inval} clean in-range snapshots marked invalid")
    return bad == 0 and n_clean_inval == 0


def check(vec_path, out_path):
    exp = [l.split() for l in open(vec_path) if l.strip()]
    got = [l.split() for l in open(out_path) if l.strip()]
    if len(got) != len(exp):
        print(f"MODEL CHECK FAIL: {len(got)} outputs for {len(exp)} vectors"); return False
    bad = 0
    for i, (e, g) in enumerate(zip(exp, got)):
        if int(e[1]) != int(g[0]) or int(e[2]) != int(g[1]):
            bad += 1
            if bad <= 10:
                print(f"  vec {i}: model fine={e[1]} valid={e[2]}  rtl fine={g[0]} valid={g[1]}")
    print("MODEL CHECK PASS" if bad == 0 else f"MODEL CHECK FAIL: {bad} mismatches")
    return bad == 0


def selftest():
    ok = True
    s = snapshot(-1, 50, None, 0)
    ok &= decode(s) == (0, 1)
    for t, w in ((0, 58), (10, 58), (200, 40), (300, 80), (340, 60)):
        f = max(C_TAP, t + w)
        got = decode(snapshot(t, w, None, 0))
        want = (t + f, 1) if (t >= 1 and f < W) else None
        if t == 0:
            want = (0, 1)                    # front not yet at tap 0's filter: reads as no hit
        if want and got != want:
            print("  selftest", t, w, got, want); ok = False
    got = decode(snapshot(370, 60, None, 0))   # fall past the end
    ok &= got[1] == 0
    print("selftest", "PASS" if ok else "FAIL")
    return ok


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--gen")
    ap.add_argument("--n", type=int, default=4000)
    ap.add_argument("--seed", type=int, default=3)
    ap.add_argument("--check", nargs=2)
    ap.add_argument("--selftest", action="store_true")
    a = ap.parse_args()
    if a.selftest:
        sys.exit(0 if selftest() else 1)
    if a.gen:
        sys.exit(0 if gen(a.gen, a.n, a.seed) else 1)
    if a.check:
        sys.exit(0 if check(*a.check) else 1)
    ap.print_help()


if __name__ == "__main__":
    main()
