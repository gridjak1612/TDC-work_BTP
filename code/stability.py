#!/usr/bin/env python3
"""stability.py -- step 5: time stability and source dependence of the folded TDC.

For each capture (read_tdc.py CSV), using ONE LUT pair (code_density.py):
  * per-source A-B offset and sigma_pair            (caveat 1: source dependence)
  * per chunk of the capture (default 200k frames ~ 10 s):
      - A-B offset (median residual)  -> drift of the pair offset
      - sigma_pair                    -> precision stability
      - bin drift per chain: LUT rebuilt from the chunk vs LUT from the whole
        capture, hit-weighted mean and rms difference in ps, with the Poisson
        rms expected from the chunk size (drift = excess over Poisson)
                                                      (caveat 2: bin drift)

    python code\\stability.py --lut-a data\\lut_fold4_ro7_a.csv --lut-b data\\lut_fold4_ro7_b.csv ^
        --eval data\\raw\\A.csv data\\raw\\B.csv [--chunk 200000]
Frames from every source in a file are used; per-source lines show the split.
"""
import argparse, csv, math
from collections import Counter, defaultdict

P = 5000.0
SRC = {0: "ext", 1: "RO7", 2: "RO11", 3: "DPS"}


def load_lut(path):
    return {int(r["code"]): float(r["t_ps"]) for r in csv.DictReader(open(path, newline=""))}


def build_lut(hist):
    """code -> mid-bin time, same convention as code density (bins fill P)."""
    n = sum(hist.values())
    out, acc = {}, 0
    for c in sorted(hist, reverse=True):          # t decreases with code (as in the LUT files)
        out[c] = P * (acc + hist[c] / 2.0) / n
        acc += hist[c]
    return out


def lut_diff(h_chunk, lut_full):
    """hit-weighted mean / rms of (chunk LUT - full LUT), ps, over shared codes."""
    lc = build_lut(h_chunk)
    num = sum(h_chunk.values())
    d = [(lc[c] - lut_full[c], h_chunk[c]) for c in lc if c in lut_full]
    w = sum(k for _, k in d)
    if not w:
        return float("nan"), float("nan")
    m = sum(x * k for x, k in d) / w
    rms = math.sqrt(sum((x - m) ** 2 * k for x, k in d) / w)
    return m, rms


def robust(v):
    v = sorted(v)
    n = len(v)
    med = v[n // 2]
    core = [x - med for x in v if abs(x - med) <= 200]
    sd = math.sqrt(sum(x * x for x in core) / max(len(core) - 1, 1))
    return med, sd, 100.0 * (n - len(core)) / n


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--lut-a", required=True); ap.add_argument("--lut-b", required=True)
    ap.add_argument("--eval", nargs="+", required=True)
    ap.add_argument("--chunk", type=int, default=200000)
    a = ap.parse_args()
    la, lb = load_lut(a.lut_a), load_lut(a.lut_b)

    for path in a.eval:
        rows = []
        for r in csv.DictReader(open(path, newline="")):
            if not (int(r["valid_a"]) and int(r["valid_b"])):
                continue
            fa, fb = int(r["fine_a"]), int(r["fine_b"])
            dc = int(r["d_coarse"]); dc = dc - 16384 if dc >= 8192 else dc
            rows.append((int(r["src"]), fa, fb, dc))
        print(f"\n=== {path}: {len(rows)} valid frames")

        # ---- per source
        by_src = defaultdict(list)
        for s, fa, fb, dc in rows:
            if abs(dc) <= 1 and fa in la and fb in lb:
                by_src[s].append(dc * P + lb[fb] - la[fa])
        for s in sorted(by_src):
            med, sd, out = robust(by_src[s])
            print(f"  source {SRC.get(s, s):>4}: n {len(by_src[s]):8d}  A-B offset {med:+8.1f} ps  "
                  f"sigma_pair {sd:6.2f} ps ({sd/math.sqrt(2):5.2f}/ch)  outliers {out:.3f}%")

        # ---- per chunk (main source of the file only, so drift is not source mixing)
        main_src = max(by_src, key=lambda s: len(by_src[s]))
        rs = [x for x in rows if x[0] == main_src]
        ha_all = Counter(fa for _, fa, _, _ in rs if fa > 0)
        hb_all = Counter(fb for _, _, fb, _ in rs if fb > 0)
        fa_lut, fb_lut = build_lut(ha_all), build_lut(hb_all)
        print(f"  per chunk ({a.chunk} frames of source {SRC.get(main_src, main_src)}):")
        print(f"  {'chunk':>5} {'offset ps':>10} {'sig_pair':>9} {'outl%':>6} | "
              f"{'A bin drift mean/rms':>21} {'B bin drift mean/rms':>21} {'Poisson rms':>11}")
        offs = []
        for k in range(0, len(rs), a.chunk):
            ch = rs[k:k + a.chunk]
            if len(ch) < a.chunk // 2:
                break
            res = [dc * P + lb[fb] - la[fa] for _, fa, fb, dc in ch
                   if abs(dc) <= 1 and fa in la and fb in lb]
            med, sd, out = robust(res)
            offs.append(med)
            ha = Counter(fa for _, fa, _, _ in ch if fa > 0)
            hb = Counter(fb for _, _, fb, _ in ch if fb > 0)
            ma, ra = lut_diff(ha, fa_lut)
            mb, rb = lut_diff(hb, fb_lut)
            # Poisson rms of a mid-bin time built from n hits: ~ P*sqrt(f(1-f)/n), averaged ~ P/sqrt(6n)
            pois = P / math.sqrt(6.0 * len(ch))
            print(f"  {k // a.chunk:5d} {med:+10.1f} {sd:9.2f} {out:6.3f} | "
                  f"{ma:+9.2f} / {ra:8.2f}   {mb:+9.2f} / {rb:8.2f}   {pois:9.2f}")
        if len(offs) > 1:
            print(f"  A-B offset over the run: span {max(offs) - min(offs):.1f} ps, "
                  f"first->last {offs[-1] - offs[0]:+.1f} ps")


if __name__ == "__main__":
    main()
