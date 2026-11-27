#!/usr/bin/env python3
"""dt_analyse.py -- dead time from a dt_read.py capture (Step 4).

    python dt_analyse.py ..\\data\\dt_<hash>.csv [--tclk 5.0] [--out ..\\data\\dt_<hash>_report.txt]

What the build does (DT_MODE, sw_src = 00): bursts of NPULSE ring-oscillator pulses,
period T(sel) swept over 16 settings, high ~ low ~ T/2, random phase to clk200,
fed to BOTH chains (tied). Each channel re-arms itself and reports every capture.

Per channel, per capture: t = coarse * Tclk - tau(fine), with tau(fine) from code
density over all valid records of that channel (random phase -> uniform over Tclk;
codes increase with time from hit to the sampling edge). Within one burst the
captures are in order; consecutive captures give intervals.

Per period setting:
  T          median interval between consecutive captures in fully captured bursts
             (all NPULSE captured on that channel) -- the TDC measures its own T
  capture    captures / (bursts x NPULSE), per channel; 100 % = no hit lost
  sigma      A-B pairs (same hit: same burst, |tA - tB| < Tclk/2): sigma_pair / sqrt 2,
             for the FIRST capture of a burst (line idle before it) and for LATER
             captures (previous hit T earlier); outliers > 200 ps counted apart
  interval   std of (dA - dB) over consecutive pairs: interval jitter check
A setting is CLEAN when both channels capture 100.00 % (>= 99.99 % if > 10 000
hits), there are no outliers, and sigma(later) <= sigma(first) + 0.5 ps.
T_dead (measured) = the smallest T such that its setting and every setting with a
longer T are CLEAN. With high ~ low ~ T/2 this is the pulse-pair spacing at which
every hit is still measured; the simulation expects ~10.1-10.4 ns (5.1 ns high +
5.0 ns low, two clk200 cycles). ASCII output only.
"""
import argparse, csv, math, sys
from collections import defaultdict


def load(path):
    rows = []
    with open(path, newline="") as fh:
        for r in csv.DictReader(fh):
            rows.append({k: int(v) for k, v in r.items()})
    return rows


def bursts_of(rows):
    """Split the stream into burst instances (burst id changes; 8-bit wrap handled)."""
    out, cur, key = [], None, None
    for r in rows:
        k = (r["burst"], r["sel"])
        if k != key:
            if cur:
                out.append(cur)
            cur, key = [], k
        cur.append(r)
    if cur:
        out.append(cur)
    return out


def lut_for(rows, ch, tclk_ps):
    cnt = defaultdict(int)
    for r in rows:
        if r["ch"] == ch and r["valid"]:
            cnt[r["fine"]] += 1
    n = sum(cnt.values())
    lut, acc = {}, 0
    for c in sorted(cnt):
        lut[c] = (acc + cnt[c] / 2.0) / n * tclk_ps
        acc += cnt[c]
    return lut, n


def stats(v):
    if len(v) < 2:
        return float("nan"), float("nan")
    m = sum(v) / len(v)
    return m, math.sqrt(sum((x - m) ** 2 for x in v) / (len(v) - 1))


def median(v):
    s = sorted(v)
    return s[len(s) // 2] if s else float("nan")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("csv")
    ap.add_argument("--tclk", type=float, default=5.0, help="clock period, ns (clk200 = 5.0)")
    ap.add_argument("--out", help="also write the report here")
    ap.add_argument("--sigma-tol", type=float, default=0.5,
                    help="ps: CLEAN needs sigma(later) <= sigma(first) + this (default 0.5)")
    a = ap.parse_args()
    T = a.tclk * 1000.0
    lines = []

    def say(s=""):
        print(s)
        lines.append(s)

    rows = load(a.csv)
    if not rows:
        sys.exit("no records")
    np_ = max(r["npulse"] for r in rows)
    lut = {}
    for ch in (0, 1):
        lut[ch], n = lut_for(rows, ch, T)
        say(f"chain {'AB'[ch]}: {n} valid records, {len(lut[ch])} distinct codes (code-density LUT over {a.tclk:g} ns)")
    nval0 = sum(1 for r in rows if not r["valid"])
    novf = sum(1 for r in rows if r["ovf"])
    say(f"{len(rows)} records, npulse {np_}, invalid {nval0}, FIFO-overflow flags {novf}")

    per = defaultdict(lambda: dict(bursts=0, cap=[0, 0], ivals=[[], []], allint=[], first=[], later=[], dd=[]))
    for b in bursts_of(rows):
        sel = b[0]["sel"]
        s = per[sel]
        s["bursts"] += 1
        t = {0: [], 1: []}
        for r in b:
            if r["valid"] and r["fine"] in lut[r["ch"]]:
                t[r["ch"]].append((r["idx"], r["coarse"] * T - lut[r["ch"]][r["fine"]]))
        for ch in (0, 1):
            t[ch].sort()
            ts = [x[1] for x in t[ch]]
            # unwrap the 14-bit coarse inside a burst (bursts are << 81.9 us)
            for i in range(1, len(ts)):
                while ts[i] < ts[i - 1] - 8192 * T:
                    ts[i] += 16384 * T
            t[ch] = ts
            s["cap"][ch] += len(ts)
            s["allint"].extend(ts[i + 1] - ts[i] for i in range(len(ts) - 1))
            if len(ts) == np_:
                s["ivals"][ch].extend(ts[i + 1] - ts[i] for i in range(len(ts) - 1))
        # A-B pairs: same hit = |tA - tB| < T/2
        used = set()
        pairs = []
        for i, ta in enumerate(t[0]):
            for j, tb in enumerate(t[1]):
                if j not in used and abs(ta - tb) < T / 2:
                    used.add(j)
                    pairs.append((i, ta - tb))
                    break
        for i, d in pairs:
            if i == 0:
                s["first"].append(d)
            else:
                s["later"].append(d)
        # interval jitter: same two hits on both chains
        if len(pairs) >= 2:
            for k in range(len(pairs) - 1):
                if pairs[k + 1][0] == pairs[k][0] + 1:
                    s["dd"].append(pairs[k + 1][1] - pairs[k][1])

    say("")
    say(" sel |  T (ns) | bursts | capture A | capture B | sigma/ch first | sigma/ch later | outl | interval std | clean")
    clean = {}
    tset = {}
    for sel in sorted(per):
        s = per[sel]
        nexp = s["bursts"] * np_
        ia = s["ivals"][0] + s["ivals"][1]
        Test = median(ia) / 1000.0 if ia else float("nan")
        # settings that never capture fully: median of the smallest-interval cluster
        if not ia and s["allint"]:
            mn = min(s["allint"])
            Test = median([x for x in s["allint"] if x <= 1.5 * mn]) / 1000.0
        tset[sel] = Test
        fa = 100.0 * s["cap"][0] / nexp if nexp else 0.0
        fb = 100.0 * s["cap"][1] / nexp if nexp else 0.0
        mf, sf = stats([d for d in s["first"] if abs(d) <= 200])
        ml, sl = stats([d for d in s["later"] if abs(d) <= 200])
        of = sum(1 for d in s["first"] if abs(d) > 200)
        ol = sum(1 for d in s["later"] if abs(d) > 200)
        _, sdd = stats(s["dd"])
        need = 99.99 if nexp > 10000 else 100.0
        ok = (fa >= need - 1e-9 and fb >= need - 1e-9 and of + ol == 0
              and not math.isnan(sl) and not math.isnan(sf) and sl / math.sqrt(2) <= sf / math.sqrt(2) + a.sigma_tol)
        clean[sel] = ok
        say(f" {sel:3d} | {Test:7.3f} | {s['bursts']:6d} | {fa:8.3f}% | {fb:8.3f}% | "
            f"{sf / math.sqrt(2):9.2f} ps   | {sl / math.sqrt(2):9.2f} ps   | {of + ol:4d} | "
            f"{sdd:9.2f} ps | {'CLEAN' if ok else '-'}")

    say("  T column: median interval between consecutive captures of fully captured bursts. Where no burst")
    say("  is fully captured it is the most common capture interval, i.e. a MULTIPLE of the real period.")
    # T_dead: smallest T with every longer-T setting clean
    # The ring gets longer with sel (2 more stages per step), so the period rises with sel by
    # construction; order by sel, not by the measured T (a partly captured setting reports a
    # multiple of its period and would sort in the wrong place).
    order = [(tset[sel], sel) for sel in sorted(tset)]
    tdead = None
    for t, sel in reversed(order):
        if clean[sel] and not math.isnan(t):
            tdead = t
        else:
            break
    say("")
    if tdead is None:
        say("T_DEAD: not found (the longest-period setting is not clean) -- look at the table")
    else:
        unclean_below = [f"sel {sel}" for t, sel in order if not clean[sel]]
        say(f"T_DEAD (measured) = {tdead:.2f} ns = {tdead / a.tclk:.2f} clk cycles: every setting with T >= {tdead:.2f} ns "
            f"is clean (both chains 100 % captured, no outliers, sigma after a hit within {a.sigma_tol:g} ps of sigma on an idle line)")
        say(f"  shorter settings not clean: {', '.join(unclean_below) if unclean_below else 'none measured'}")
        say(f"  pulse shape: ring oscillator, high ~ low ~ T/2 -> min high/low widths ~ {tdead / 2:.2f} ns each")
    if a.out:
        open(a.out, "w").write("\n".join(lines) + "\n")


if __name__ == "__main__":
    main()
