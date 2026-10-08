#!/usr/bin/env python3
"""fold_model3.py -- folding step 3: bit-exact reference for fold_decode2.v,
plus a physical snapshot generator for the two-edge (negative-pulse) chain.

    python fold_model3.py --gen fold3_vectors.txt [--n 4000] [--seed 3]
    python fold_model3.py --check fold3_vectors.txt fold3_tb_out.txt

Same API as fold_model.py (LAUNCH_W, FOLD_W, NCNT, CNT_STEP, SW, majority5,
from_hex, to_hex, decode), so dump_taps.py works with `import fold_model3 as fm`.
"""
import argparse, random, sys

LAUNCH_W, FOLD_W, NCNT, CNT_STEP, CHAIN = 32, 136, 8, 22, 352
N_MAX, FINE_BITS = 3, 10
SUM = 1                                        # step 4: fine = code_rise + code_fall (0 = step 3)
ZRUN = 6                                       # zeros required above a rising edge
SW = LAUNCH_W + FOLD_W + NCNT
E_TAP = LAUNCH_W + FOLD_W                      # first counting tap = 168
# Node C geometry (generator only -- decode() does not depend on it).
#   C_SRC = -1 : C driven by the hit net (step 4). F0 exists before the hit.
#   C_SRC >= 0 : self-timed C (step 5). F0 is born AT C when C fires; before
#                that the static 0->1 boundary at C reads as a fall at C.
C_TAP, C_SRC = 36, -1
W0_RANGE, DW_RANGE = (48, 64), (-2, 16)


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
    """bits: SW ints, LSB first. Returns (fine, valid) exactly as fold_decode2."""
    launch = majority5(bits[:LAUNCH_W])
    fold = majority5(bits[LAUNCH_W:LAUNCH_W + FOLD_W])
    cnt = bits[LAUNCH_W + FOLD_W:]
    seq = [fold[-1]] + cnt
    # E -> cnt[0] transition counts only if cnt[1] is 0 too (ragged falling edge at E)
    n = (1 if (seq[0] == 1 and seq[1] == 0 and seq[2] == 0) else 0) + \
        sum(1 for j in range(1, NCNT) if seq[j] == 1 and seq[j+1] == 0)
    def rise_ok(i):
        if fold[i-1] != 1:
            return False
        if i + ZRUN <= FOLD_W:
            return not any(fold[i:i + ZRUN])
        return not any(fold[i:]) and cnt[0] == 0 and cnt[1] == 0
    rise = [i for i in range(1, FOLD_W) if rise_ok(i)]
    fall = [i for i in range(1, FOLD_W) if fold[i-1] == 0 and fold[i] == 1]
    lc = sum(launch)
    lok = not any(launch[k] == 0 and launch[k+1] == 1 for k in range(LAUNCH_W - 1))
    in_launch = lc < LAUNCH_W
    pos = max(rise) if rise else 0
    code_r = lc if in_launch else LAUNCH_W + n * FOLD_W + pos
    edges_ok = (len(rise) in (1, 2) or (len(rise) == 0 and fold[0] == 0)) \
        and len(fall) <= 4 and n <= N_MAX
    ok_r = lok and (in_launch or edges_ok)
    fmax = (1 << FINE_BITS) - 1
    if not SUM:
        return min(code_r, fmax), int(ok_r)
    # step 4: leading (falling) edge, body (ZRUN zeros or all taps to B) below it
    def vfall_ok(i):
        if fold[i] != 1:
            return False
        lo = max(0, i - ZRUN)
        return not any(fold[lo:i])
    vfall = [i for i in range(1, FOLD_W) if vfall_ok(i)]
    f_old = max(vfall) if vfall else 0
    # falling edges past E = rising edges past E + 1 if the oldest pulse straddles E
    straddle = (not in_launch) and len(rise) > 0 and not (len(vfall) > 0 and f_old > pos)
    nf = n + (1 if straddle else 0)
    code_f = LAUNCH_W + nf * FOLD_W + f_old
    ok_f = len(vfall) in (1, 2) and nf <= N_MAX
    if lc == 0:
        return 0, int(ok_r)
    return min(code_r + code_f, fmax), int(ok_r and ok_f)


# ----------------------------------------------------------- physical model
def tap_of(j):
    """sampled bit j -> chain tap"""
    return j if j < E_TAP else E_TAP + CNT_STEP * (j - E_TAP)


def edges_at(t, lap_r, w0, dw):
    """All edges at time t (tap units after the hit) as (abs_tap, 'r'|'f').
    R0 leaves tap 0 at t = 0. F0 leads it by w0 (born at C before the front).
    R_k (k >= 1) is born at B when t = LAUNCH_W + k*lap_r.
    F_k leads R_k by w_k = w0 - k*dw; it exists once its position is >= B."""
    out = []
    for k in range(0, 6):
        w = w0 - k * dw
        if k == 0:
            r = t
            if C_SRC >= 0:                       # not born before C fires
                out.append((r, "r"))
                out.append((max(C_TAP, r + w), "f"))
                continue
        else:
            r = LAUNCH_W + (t - (LAUNCH_W + k * lap_r))
        f = r + w
        if k == 0 or r >= LAUNCH_W:
            out.append((r, "r"))
        if k == 0 or f >= LAUNCH_W:
            out.append((f, "f"))
    return out


def level(p, edges):
    """Level at tap p: nearest edge ABOVE p decides (F -> 0, R -> 1); none -> 1."""
    above = [(q, k) for q, k in edges if q > p]
    if not above:
        return 1
    q, k = min(above)
    return 0 if k == "f" else 1


def snapshot(t, rng, lap_r, w0, dw, bubble_p):
    if t < 0:                                        # before the hit: static
        bits = [0 if tap_of(j) < C_TAP else 1 for j in range(SW)]
        return bits
    edges = edges_at(t, lap_r, w0, dw)          # keep edges past the chain end: their pulse body still covers the top taps
    # launch only ever sees R0 / F0
    e0 = [(q, k) for q, k in edges_at(t, lap_r, w0, dw)[:2]]
    bits = []
    for j in range(SW):
        p = tap_of(j)
        bits.append(level(p, e0 if p < LAUNCH_W else edges))
    for q, k in edges:                               # E artifact seen on hardware:
        if k == "f" and E_TAP - 5 <= q <= E_TAP + 2:  # ragged falling edge at E
            if rng.random() < 0.5: bits[E_TAP - 1] = 0   # tap 167 reads 0
            if rng.random() < 0.5: bits[E_TAP] = 0       # tap 168 (cnt[0]) reads 0
            if rng.random() < 0.3: bits[E_TAP - 3] ^= 1  # bubble just below E
    if bubble_p > 0:                                  # one flip next to some edges
        for q, k in edges:
            if rng.random() < bubble_p:
                i = int(round(q + rng.uniform(-1.0, 1.0)))
                if 1 <= i < E_TAP - 1 and q < CHAIN:
                    bits[i] ^= 1
    return bits


def expected(t, lap_r, w0, dw):
    """Ideal code: launch front, or LAUNCH_W + n*FOLD_W + pos of the oldest
    rising edge inside the fold (n = rising edges already past E)."""
    if t < LAUNCH_W:
        er = t
    else:
        rs = [q for q, k in edges_at(t, lap_r, w0, dw) if k == "r"]
        inside = [q for q in rs if LAUNCH_W <= q <= E_TAP - 1]   # tap 167 still reads 0
        past = [q for q in rs if q > E_TAP - 1]
        if not inside:
            return None
        er = LAUNCH_W + len(past) * FOLD_W + (max(inside) - LAUNCH_W)
    if not SUM:
        return er
    fs = [q for q, k in edges_at(t, lap_r, w0, dw) if k == "f"]
    outs = []
    # an edge within 3 taps of E may read as gone (ragged top): both readings
    # name the same instant (dead-code jump), so accept either
    for cut in (E_TAP - 1, E_TAP - 4):
        fin = [q for q in fs if LAUNCH_W <= q <= cut]
        fpast = [q for q in fs if q > cut]
        if fin:
            outs.append(er + LAUNCH_W + len(fpast) * FOLD_W + (max(fin) - LAUNCH_W))
    return outs or None


def to_hex(bits):
    v = 0
    for i, b in enumerate(bits):
        v |= (b & 1) << i
    return f"{v:0{(SW + 3) // 4}x}"


def from_hex(s):
    v = int(s, 16)
    return [(v >> i) & 1 for i in range(SW)]


def gen(path, n, seed):
    rng = random.Random(seed)
    lines, bad, n_valid, n_inval_clean = [], 0, 0, 0
    for i in range(n):
        lap_r = rng.uniform(106, 126)                # rising lap, taps
        w0 = rng.uniform(*W0_RANGE)                  # width at launch
        dw = rng.uniform(*DW_RANGE)                  # narrowing per lap
        kind = rng.random()
        if kind < 0.04:
            t = rng.uniform(-10, -0.1)
        elif kind < 0.14:
            t = rng.uniform(0, LAUNCH_W)
        elif kind < 0.30:                            # edges near B / E
            m = rng.randrange(0, 3)
            t = LAUNCH_W + m * lap_r + rng.choice([0, FOLD_W - 1]) + rng.uniform(-2, 2)
            t = min(t, 300.0)                        # stay inside the ~5.2 ns window
        else:
            t = rng.uniform(0, 300)                  # ~5.2 ns
        bub = 0.0 if i % 2 == 0 else 0.3
        bits = snapshot(t, rng, lap_r, w0, dw, bub)
        fine, valid = decode(bits)
        n_valid += valid
        if valid and t > 0:
            e = expected(t, lap_r, w0, dw)
            es = e if isinstance(e, list) else ([e] if e is not None else [])
            if es and min(abs(fine - x) for x in es) > (8 if SUM else 4):
                bad += 1
                if bad <= 5:
                    print(f"  off: t={t:.1f} lap={lap_r:.1f} w0={w0:.1f} dw={dw:.1f} fine={fine} expect={e}")
        if bub == 0.0 and t > 1 and not valid:
            n_inval_clean += 1
        lines.append(f"{to_hex(bits)} {fine} {valid}")
    with open(path, "w") as fh:
        fh.write("\n".join(lines) + "\n")
    print(f"{n} vectors -> {path}: {n_valid} valid, {bad} valid codes off by >{8 if SUM else 4} taps, "
          f"{n_inval_clean} bubble-free snapshots marked invalid")
    return bad == 0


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


def main():
    global C_TAP, C_SRC, W0_RANGE, DW_RANGE
    ap = argparse.ArgumentParser()
    ap.add_argument("--gen")
    ap.add_argument("--n", type=int, default=4000)
    ap.add_argument("--seed", type=int, default=3)
    ap.add_argument("--check", nargs=2)
    ap.add_argument("--c-tap", type=int, default=C_TAP, help="node C tap (generator)")
    ap.add_argument("--c-src", type=int, default=C_SRC, help="-1 hit-driven C, else self-timed")
    ap.add_argument("--w0", type=float, nargs=2, default=W0_RANGE, help="lap-0 width range, taps")
    ap.add_argument("--dw", type=float, nargs=2, default=DW_RANGE, help="narrowing per lap range, taps")
    a = ap.parse_args()
    C_TAP, C_SRC, W0_RANGE, DW_RANGE = a.c_tap, a.c_src, tuple(a.w0), tuple(a.dw)
    if a.gen:
        sys.exit(0 if gen(a.gen, a.n, a.seed) else 1)
    if a.check:
        sys.exit(0 if check(*a.check) else 1)
    ap.print_help()


if __name__ == "__main__":
    main()
