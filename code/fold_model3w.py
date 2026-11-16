#!/usr/bin/env python3
"""fold_model3w.py -- structural mirror of fold_decode3.v (Target 1).

decode_w() follows fold_decode3's structure (7-tap windows with one-hot
index, pair-OR fall counts, saturating merges). It must equal
fold_model3.decode() on EVERY input; this script checks that on
fold3_vectors.txt, on raw dump CSVs, and on random snapshots.

    python fold_model3w.py --vectors fold3_vectors.txt --dump ..\\data\\dump_x.csv [...] --fuzz 200000
Run from code/ (imports fold_model3).
"""
import argparse, csv, random, sys
import fold_model3 as fm

CH, NCH, ZRUN = 16, 9, 6
FW, LW = fm.FOLD_W, fm.LAUNCH_W


def oh7(v):                       # v: 7 bits, at most one set
    return (4 if (v[4] or v[5] or v[6]) else 0) | (2 if (v[2] or v[3] or v[6]) else 0) | \
           (1 if (v[1] or v[3] or v[5]) else 0)


def enc16(v):                     # -> any, count (exact, <= 3), highest index
    a0, a1, a2 = any(v[0:7]), any(v[7:14]), any(v[14:16])
    h = (14 + v[15]) if a2 else ((7 + oh7(v[7:14])) if a1 else oh7(v[0:7]))
    return int(a0 or a1 or a2), int(a0) + int(a1) + int(a2), h


def fcnt16(v):
    return min(5, sum(1 for k in range(8) if v[2*k] or v[2*k+1]))


def decode_w(bits):
    la = fm.majority5(bits[:LW]); fa = fm.majority5(bits[LW:LW + FW]); ca = bits[LW + FW:]
    NB = NCH * CH
    rise, fall, vfall = [0] * NB, [0] * NB, [0] * NB
    for g in range(1, FW):
        if g + ZRUN <= FW:
            rise[g] = int(fa[g-1] == 1 and not any(fa[g:g + ZRUN]))
        else:
            rise[g] = int(fa[g-1] == 1 and not any(fa[g:]) and ca[0] == 0 and ca[1] == 0)
        vfall[g] = int(fa[g] == 1 and not any(fa[max(0, g - ZRUN):g]))
        fall[g] = int(fa[g-1] == 0 and fa[g] == 1)
    seq = [fa[-1]] + ca
    n = int(seq[0] == 1 and seq[1] == 0 and seq[2] == 0) + \
        sum(1 for j in range(1, fm.NCNT) if seq[j] == 1 and seq[j+1] == 0)
    r = f = 0; rt = vft = ft = 0
    for c in range(NCH):
        ar, cr, hr = enc16(rise[c*CH:(c+1)*CH])
        af, cf, hf = enc16(vfall[c*CH:(c+1)*CH])
        if ar: r = c * CH + hr
        if af: f = c * CH + hf
        rt = min(3, rt + cr); vft = min(3, vft + cf); ft = min(5, ft + fcnt16(fall[c*CH:(c+1)*CH]))
    lc = sum(la)
    lok = not any(la[k] == 0 and la[k+1] == 1 for k in range(LW - 1))
    in_launch = lc < LW
    code_r = lc if in_launch else LW + n * FW + r
    straddle = (not in_launch) and rt != 0 and not (vft != 0 and f > r)
    nf = n + int(straddle)
    code_f = LW + nf * FW + f
    n_ok = True if fm.SUM else (n <= fm.N_MAX)
    ok_r = lok and (in_launch or (rt in (1, 2) or (rt == 0 and fa[0] == 0)) and ft != 5 and n_ok)
    ok_f = vft in (1, 2) and nf <= fm.N_MAX
    fmax = (1 << fm.FINE_BITS) - 1
    if not fm.SUM:
        return min(code_r, fmax), int(ok_r)
    if lc == 0:
        return 0, int(ok_r)
    return min(code_r + code_f, fmax), int(ok_r and ok_f)


def compare(tag, it):
    n = bad = inval = 0
    for bits in it:
        a = fm.decode(bits); b = decode_w(bits)
        n += 1; inval += (a[1] == 0)
        if a != b:
            bad += 1
            if bad <= 5:
                print(f"  {tag} MISMATCH ref={a} new={b} raw={fm.to_hex(bits)}")
    print(f"{tag}: {n} inputs ({inval} invalid in the reference), mismatches {bad}")
    return bad


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--vectors")
    ap.add_argument("--dump", nargs="*", default=[])
    ap.add_argument("--fuzz", type=int, default=0)
    ap.add_argument("--seed", type=int, default=7)
    a = ap.parse_args()
    bad = 0
    if a.vectors:
        bad += compare("vectors", (fm.from_hex(l.split()[0]) for l in open(a.vectors) if l.strip()))
    for p in a.dump:
        uniq = {r["raw"] for r in csv.DictReader(open(p))}
        bad += compare(f"dump {p} (unique)", (fm.from_hex(h) for h in sorted(uniq)))
    if a.fuzz:
        rng = random.Random(a.seed)
        def gen():
            for i in range(a.fuzz):
                k = i % 3
                if k == 0:               # uniform random bits (mostly invalid)
                    yield [rng.getrandbits(1) for _ in range(fm.SW)]
                elif k == 1:             # physical model + bubbles (mostly valid)
                    yield fm.snapshot(rng.uniform(-5, 300), rng, rng.uniform(106, 126),
                                      rng.uniform(48, 64), rng.uniform(-2, 16), 0.3)
                else:                    # physical snapshot with 1-6 random flips
                    b = fm.snapshot(rng.uniform(0, 300), rng, rng.uniform(106, 126),
                                    rng.uniform(48, 64), rng.uniform(-2, 16), 0.0)
                    for _ in range(rng.randint(1, 6)):
                        b[rng.randrange(fm.SW)] ^= 1
                    yield b
        bad += compare(f"fuzz seed {a.seed}", gen())
    print("STRUCTURAL MODEL PASS" if bad == 0 else f"STRUCTURAL MODEL FAIL: {bad}")
    sys.exit(0 if bad == 0 else 1)


if __name__ == "__main__":
    main()
