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
Reference = FIRST captures of the --ref-n longest-period settings (idle line, widest
pulse): its outlier fraction p_ref and sigma_ref are the baseline the build gives an
isolated hit. It is NOT zero on every build, so the criterion is relative to it.
A setting is CLEAN when both channels capture 100.00 % (>= 99.99 % if > 10 000
hits), LATER captures have an outlier fraction <= p_ref + 3 binomial sd (+0.05 %),
and sigma(later) <= sigma_ref + --sigma-tol.
T_dead (measured) = the smallest T such that its setting and every setting with a
longer T are CLEAN.
A setting whose FIRST captures already fail the same test is marked WIDTH: an
isolated hit is lost or mis-measured, so the limit there is the minimum high
width of the input pulse (one sampled high = one clk200 period), not recovery
after the previous hit. With high ~ low ~ T/2 the two limits meet near 2 cycles;
the report gives both.

STREAM ACCOUNTING (the bursts that are counted). The UART link sometimes breaks (bytes
lost on the host side); dt_read then loses >= 3 frames in a row and re-locks. A burst cut
by a break would count as missed hits, so only bursts complete IN THE STREAM are counted.
A received burst instance is dropped when
  edge      it is the first or the last instance of the file (cut by start / stop);
  structure a channel's idx run has a hole, does not start at 0, or B comes before A
            (idx counts the channel's captures, so a TDC miss only shortens the run);
            the instance before it is dropped too ("structure-prev"): a break loses
            >= 3 frames in a row, so it may have started in that instance's tail;
  segment   (CSV with a seg column, dt_read.py >= this version) it is the last instance
            before or the first after a stream segment boundary (a re-lock);
  gap       it borders a jump in the 8-bit burst counter (whole bursts missing) at a
            setting whose RAW capture is >= --gap-min % on both chains. Below that, a
            missing burst id can be a real burst with no capture on either chain (both
            chains missed every pulse), so its neighbours are kept.
Every drop is listed with its reason; the raw (all-instance) capture is printed next to
the counted one. Incomplete bursts that are NOT dropped are real misses and are counted.
--no-stream-clean gives the old accounting (every received instance counted).
ASCII output only.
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


def stream_clean(insts, np_, gap_min, say):
    """Mark burst instances that are incomplete because of the stream, not the TDC."""
    n = len(insts)
    # raw capture per setting (all received instances): decides where burst-id gaps are breaks
    raw = defaultdict(lambda: [0, 0, 0])
    for b in insts:
        s = raw[b[0]["sel"]]
        s[0] += 1
        for r in b:
            s[1 + r["ch"]] += 1
    rawpct = {k: (100.0 * v[1] / (v[0] * np_), 100.0 * v[2] / (v[0] * np_)) for k, v in raw.items()}
    hi = {k for k, (fa, fb) in rawpct.items() if min(fa, fb) >= gap_min}
    reason = [None] * n

    def mark(i, why):
        if 0 <= i < n and reason[i] is None:
            reason[i] = why

    if n:
        mark(0, "edge")
        mark(n - 1, "edge")
    for i, b in enumerate(insts):
        fa = [r["idx"] for r in b if r["ch"] == 0]
        fb = [r["idx"] for r in b if r["ch"] == 1]
        chs = [r["ch"] for r in b]
        if chs != sorted(chs) or fa != list(range(len(fa))) or fb != list(range(len(fb))):
            mark(i, "structure")
            mark(i - 1, "structure-prev")
    has_seg = "seg" in insts[0][0] if n else False
    nseg = 0
    if has_seg:
        for i in range(n):
            # an instance may itself straddle a boundary (frames of two segments)
            if insts[i][0]["seg"] != insts[i][-1]["seg"]:
                mark(i, "segment")
            if i and insts[i][0]["seg"] != insts[i - 1][-1]["seg"]:
                nseg += 1
                mark(i - 1, "segment")
                mark(i, "segment")
    gaps = []
    for i in range(1, n):
        d = (insts[i][0]["burst"] - insts[i - 1][0]["burst"]) % 256 - 1
        if d > 0:
            s0, s1 = insts[i - 1][0]["sel"], insts[i][0]["sel"]
            brk = s0 in hi and s1 in hi
            gaps.append((i, d, s0, s1, brk))
            if brk:
                mark(i - 1, "gap")
                mark(i, "gap")

    say(f"stream accounting: {n} received burst instances; settings with raw capture >= {gap_min:g} % "
        f"on both chains (burst-id gaps there = stream breaks): sel {', '.join(str(k) for k in sorted(hi)) or 'none'}")
    if has_seg:
        say(f"  seg column present: {nseg} segment boundaries (re-locks) inside the file")
    else:
        say("  no seg column (dt_read.py before the seg version): breaks found from idx structure and burst-id gaps only")
    brk = [g for g in gaps if g[4]]
    say(f"  burst-id gaps: {len(gaps)} in all, {len(brk)} at high-capture settings (= whole bursts lost in the stream:"
        f" {sum(g[1] for g in brk)} burst ids)")
    for i, d, s0, s1, _ in brk:
        say(f"    break before instance {i}: sel {s0} -> {s1}, {d} burst id(s) missing")
    bysel = defaultdict(lambda: defaultdict(lambda: [0, 0, 0]))
    for i, why in enumerate(reason):
        if why:
            b = insts[i]
            c = bysel[b[0]["sel"]][why]
            c[0] += 1
            c[1] += np_ - sum(1 for r in b if r["ch"] == 0)
            c[2] += np_ - sum(1 for r in b if r["ch"] == 1)
    ndrop = sum(1 for x in reason if x)
    say(f"  dropped {ndrop} instances (reason: count, hits missing in them A/B):")
    for sel in sorted(bysel):
        parts = [f"{w} {v[0]} ({v[1]}/{v[2]})" for w, v in sorted(bysel[sel].items())]
        say(f"    sel {sel:2d}: " + ", ".join(parts))
    say("  dropped instances in detail (sel >= 6 or structure/segment):")
    for i, why in enumerate(reason):
        if why and (insts[i][0]["sel"] >= 6 or why in ("structure", "structure-prev", "segment", "edge")):
            b = insts[i]
            fr = " ".join(f"{'AB'[r['ch']]}{r['idx']}" for r in b)
            say(f"    instance {i:6d} burst {b[0]['burst']:3d} sel {b[0]['sel']:2d} [{why}]: {fr}")
    return ([b for i, b in enumerate(insts) if not reason[i]], rawpct,
            {insts[i][0]["sel"] for i in range(n) if reason[i]})


def lut_for(rows, ch, tclk_ps, min_sel=0):
    # Code density needs hits uniform in phase. A setting that loses or mis-codes hits
    # depending on their phase is NOT uniform, so only settings >= min_sel are used.
    cnt = defaultdict(int)
    for r in rows:
        if r["ch"] == ch and r["valid"] and r["sel"] >= min_sel:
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


def robust(v):
    """median, MAD-sigma (1.4826 x MAD), and the values within 200 ps of the median."""
    if len(v) < 2:
        return float("nan"), float("nan"), []
    m = median(v)
    mad = median([abs(x - m) for x in v]) * 1.4826
    return m, mad, [x for x in v if abs(x - m) <= 200.0]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("csv")
    ap.add_argument("--tclk", type=float, default=5.0, help="clock period, ns (clk200 = 5.0)")
    ap.add_argument("--out", help="also write the report here")
    ap.add_argument("--sigma-tol", type=float, default=0.5,
                    help="ps: CLEAN needs sigma/ch(later) <= sigma/ch(reference) + this (default 0.5)")
    ap.add_argument("--lut-sel", type=int, default=8,
                    help="build the code-density LUT from settings sel >= this only (default 8 = longest half);"
                         " short settings lose hits phase-dependently and bias the LUT")
    ap.add_argument("--gap-min", type=float, default=99.0,
                    help="%%: a burst-id gap counts as a stream break only at settings whose raw capture is >= this on"
                         " both chains (default 99); below it a missing id can be a burst with no capture at all")
    ap.add_argument("--no-stream-clean", action="store_true",
                    help="old accounting: count every received burst instance, cut or not")
    ap.add_argument("--ref-n", type=int, default=4,
                    help="reference = first captures of this many longest-period settings (default 4)")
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
        lut[ch], n = lut_for(rows, ch, T, a.lut_sel)
        say(f"chain {'AB'[ch]}: LUT from {n} valid records of sel >= {a.lut_sel}, {len(lut[ch])} distinct codes "
            f"(code density over {a.tclk:g} ns)")
    nval0 = sum(1 for r in rows if not r["valid"])
    novf = sum(1 for r in rows if r["ovf"])
    say(f"{len(rows)} records, npulse {np_}, invalid {nval0}, FIFO-overflow flags {novf}")

    insts = bursts_of(rows)
    rawpct = None
    if a.no_stream_clean:
        say("stream accounting: OFF (--no-stream-clean): every received burst instance is counted")
    else:
        insts, rawpct, dropped_sel = stream_clean(insts, np_, a.gap_min, say)

    per = defaultdict(lambda: dict(bursts=0, cap=[0, 0], ivals=[[], []], allint=[], first=[], later=[], dd=[]))
    for b in insts:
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
    say("  A-B differences are taken about their MEDIAN per setting (the fixed A-B launch offset of this source");
    say("  is removed, as calib_report does). sigma/ch = rms/sqrt2 of pairs within 200 ps of the median; outl =")
    say("  pairs further away; mad = 1.4826 x median abs deviation / sqrt2 (robust cross-check).")
    r2 = math.sqrt(2)
    res = {}
    for sel in sorted(per):
        s = per[sel]
        nexp = s["bursts"] * np_
        ia = s["ivals"][0] + s["ivals"][1]
        Test = median(ia) / 1000.0 if ia else float("nan")
        # settings that never capture fully: median of the smallest-interval cluster
        if not ia and s["allint"]:
            mn = min(s["allint"])
            Test = median([x for x in s["allint"] if x <= 1.5 * mn]) / 1000.0
        fa = 100.0 * s["cap"][0] / nexp if nexp else 0.0
        fb = 100.0 * s["cap"][1] / nexp if nexp else 0.0
        off, _, _ = robust(s["first"] + s["later"])
        if math.isnan(off):
            off = 0.0
        sh_f = [d - off for d in s["first"]]
        sh_l = [d - off for d in s["later"]]
        _, sf = stats([d for d in sh_f if abs(d) <= 200])
        _, sl = stats([d for d in sh_l if abs(d) <= 200])
        _, madf, _ = robust(sh_f)
        _, madl, _ = robust(sh_l)
        of = sum(1 for d in sh_f if abs(d) > 200)
        ol = sum(1 for d in sh_l if abs(d) > 200)
        _, _, ddin = robust(s["dd"])
        _, sdd = stats(ddin)
        res[sel] = dict(T=Test, nexp=nexp, fa=fa, fb=fb, off=off, sf=sf, sl=sl, madf=madf, madl=madl,
                        of=of, ol=ol, nf=len(sh_f), nl=len(sh_l), sdd=sdd, sh_f=sh_f)
    tset = {sel: res[sel]["T"] for sel in res}

    # reference: first captures of the longest-period settings (period rises with sel)
    refsel = sorted(res)[-max(1, a.ref_n):]
    ref_d = [d for sel in refsel for d in res[sel]["sh_f"]]
    ref_in = [d for d in ref_d if abs(d) <= 200]
    _, sref = stats(ref_in)
    sref /= r2
    p_ref = (len(ref_d) - len(ref_in)) / len(ref_d) if ref_d else float("nan")
    say(f"  reference (first captures of sel {refsel[0]}..{refsel[-1]}): {len(ref_d)} pairs, "
        f"outliers {100 * p_ref:.3f} %, sigma/ch {sref:.2f} ps")

    def passes(n, nout, sig):
        if n == 0 or math.isnan(sig) or math.isnan(p_ref):
            return False
        lim = p_ref + 3.0 * math.sqrt(max(p_ref * (1 - p_ref), 1e-12) / n) + 0.0005
        return nout / n <= lim and sig / r2 <= sref + a.sigma_tol

    say(" sel |  T (ns) | bursts | capture A | capture B | A-B off | sig/ch 1st (mad) | sig/ch later (mad) | outl% 1st/later | ivl std | verdict")
    clean = {}
    for sel in sorted(res):
        q = res[sel]
        need = 99.99 if q["nexp"] > 10000 else 100.0
        capok = q["fa"] >= need - 1e-9 and q["fb"] >= need - 1e-9
        first_ok = passes(q["nf"], q["of"], q["sf"])
        later_ok = passes(q["nl"], q["ol"], q["sl"])
        ok = capok and later_ok
        clean[sel] = ok
        verdict = "CLEAN" if ok else ("WIDTH" if not first_ok else "-")
        pf = 100.0 * q["of"] / q["nf"] if q["nf"] else float("nan")
        pl = 100.0 * q["ol"] / q["nl"] if q["nl"] else float("nan")
        say(f" {sel:3d} | {q['T']:7.3f} | {per[sel]['bursts']:6d} | {q['fa']:8.3f}% | {q['fb']:8.3f}% | {q['off']:+7.1f} | "
            f"{q['sf'] / r2:6.2f} ({q['madf'] / r2:5.2f})   | {q['sl'] / r2:6.2f} ({q['madl'] / r2:5.2f})     | "
            f"{pf:6.3f} / {pl:<6.3f} | {q['sdd']:6.1f} | {verdict}")
    near = [sel for sel in sorted(res) if min(res[sel]["fa"], res[sel]["fb"]) >= 99.0]
    miss = [(sel, res[sel]["nexp"] - per[sel]["cap"][0], res[sel]["nexp"] - per[sel]["cap"][1]) for sel in near]
    miss = [m for m in miss if m[1] or m[2]]
    say("  hits missed in counted bursts (A/B) at settings >= 99 % captured: " +
        (", ".join(f"sel {m[0]} {m[1]}/{m[2]}" for m in miss) if miss else "none") +
        ("" if a.no_stream_clean else
         "  (cut bursts removed using seg: these are real misses)" if "seg" in rows[0] else
         "  (no seg column: real misses, or cuts this CSV cannot show, e.g. a whole idx run lost)"))
    if rawpct:
        rs = [k for k in sorted(rawpct) if k in dropped_sel]
        say("  capture before the stream accounting (every received instance, cut ones included), A/B: " +
            (", ".join(f"sel {k} {rawpct[k][0]:.3f}/{rawpct[k][1]:.3f}" for k in rs) or "no instance dropped"))
        say("  (counted from the frames received; the table counts a hit only if its code is in the LUT,"
            " so short settings can differ by a few hits)")
    say("  verdict: CLEAN = 100 % captured and later hits as good as the reference; WIDTH = even the first")
    say("  (isolated) hit of a burst fails -> pulse too narrow, not a recovery problem; '-' = recovery problem.")

    say("")
    say("  A-B difference percentiles about the median, ps (p0.1 / p1 / p50 / p99 / p99.9), first | later:")
    for sel in sorted(per):
        s = per[sel]
        off, _, _ = robust(s["first"] + s["later"])
        def pc(v):
            v = sorted(x - off for x in v)
            if len(v) < 20:
                return "      (n < 20)       "
            q = lambda p: v[min(len(v) - 1, int(p * len(v)))]
            return f"{q(0.001):+7.1f} {q(0.01):+6.1f} {q(0.5):+5.1f} {q(0.99):+6.1f} {q(0.999):+7.1f}"
        say(f"  sel {sel:2d}: {pc(s['first'])} | {pc(s['later'])}")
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
            f"is clean (both chains 100 % captured; later hits within the reference outlier rate and {a.sigma_tol:g} ps of its sigma)")
        say(f"  shorter settings not clean: {', '.join(unclean_below) if unclean_below else 'none measured'}")
        say(f"  pulse shape: ring oscillator, high ~ low ~ T/2 -> min high/low widths ~ {tdead / 2:.2f} ns each")
        wid = [sel for t, sel in order if not clean[sel] and not passes(res[sel]["nf"], res[sel]["of"], res[sel]["sf"])]
        if wid:
            # the period rises with sel, so the longest WIDTH setting is the highest sel (its T may be nan)
            wl = max(wid)
            tw = tset[wl]
            tws = f"T = {tw:.2f} ns -> high ~ {tw / 2:.2f} ns is too narrow" if not math.isnan(tw) else "T not measured"
            say(f"  WIDTH-limited settings (isolated hits fail too): sel {', '.join(str(x) for x in wid)}; "
                f"longest of them sel {wl}: {tws}")
    if a.out:
        open(a.out, "w").write("\n".join(lines) + "\n")


if __name__ == "__main__":
    main()
