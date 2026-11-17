#!/usr/bin/env python3
"""fom_calc.py -- FoM row for the results doc from a utilization report and a
saved calib_report.py output.

    python fom_calc.py --util ..\\data\\util_fold_zc5p2_7039878.txt ^
                       --calib ..\\data\\calib_fold_zc5p2_7039878.txt ^
                       --label "7039878 v5 + pulse_fix_v2" [--tdead 30]

C      = Total LUTs + FFs of chan_a (routed report_utilization -hierarchical)
sigma  = per-channel rms printed by calib_report.py (sigma_pair / sqrt 2)
FoM    = sigma^2 * C * T_dead [ps^2 * cells * ns]; dB = -10 log10 (higher = better)
T_dead = 30 ns RTL estimate unless --tdead is given (NOT measured yet).

Precision verdict (thresholds are this script's, stated, not physics):
  PASS     outliers 0.000 % and sigma/ch <= 6.62 ps (v3 6.22 + 0.4; the
           build-to-build spread seen so far is ~0.2 ps)
  MARGINAL outliers 0.000 % and 6.62 < sigma/ch <= 7.0
  FAIL     anything else
Output is ASCII only (safe when PowerShell 5 pipes it).
"""
import argparse, math, re, sys

REF = [  # label, C, sigma/ch, FoM dB  (from claude/size-reduction-results.md)
    ("ea73937 reference", 2672, 6.88, -65.79),
    ("0457563 CAP2", 1835, 6.93, -64.22),
    ("0457563 FOLD_Z+CAP2 v3", 1218, 6.22, -61.50),
]
SIG_PASS, SIG_MARG = 6.62, 7.0


def read_text(path):
    b = open(path, "rb").read()
    if b[:2] in (b"\xff\xfe", b"\xfe\xff"):
        return b.decode("utf-16")
    if b[:3] == b"\xef\xbb\xbf":
        return b[3:].decode("utf-8")
    try:
        return b.decode("utf-8")
    except UnicodeDecodeError:
        return b.decode("latin-1")


def util_rows(text, names=("tdc_dual_board", "chan_a", "chan_b")):
    """Vivado hierarchical utilization table -> {name: (lut, ff)} (first match)."""
    il = iff = None
    out = {}
    for ln in text.splitlines():
        s = ln.strip()
        if not (s.startswith("|") and s.endswith("|")):
            continue
        cols = [c.strip() for c in s.strip("|").split("|")]
        if cols and cols[0] == "Instance":
            il, iff = cols.index("Total LUTs"), cols.index("FFs")
            continue
        if il is None:
            continue
        nm = cols[0].strip("()").split("/")[-1]       # tolerate core/chan_a, (chan_a)
        if nm in names and nm not in out:
            out[nm] = (int(cols[il]), int(cols[iff]))
    return out


def calib_values(text):
    v = {}
    m = re.search(r"sigma_pair = ([\d.]+) ps -> ([\d.]+) ps per channel.*?outliers >200 ps: ([\d.]+) %", text)
    if not m:
        sys.exit("calib file: precision line not found (is this calib_report.py output?)")
    v["sigma_pair"], v["sigma"], v["outl"] = float(m.group(1)), float(m.group(2)), float(m.group(3))
    m = re.search(r"quantisation floor \(ps rms\)\s+([\d.]+)\s+([\d.]+)", text)
    v["floor"] = (float(m.group(1)), float(m.group(2))) if m else None
    m = re.search(r"codes / zero-width\s+(\d+) / (\d+)\s+(\d+) / (\d+)", text)
    v["codes"] = tuple(int(x) for x in m.groups()) if m else None
    m = re.search(r"LSB \(ps\)\s+([\d.]+)\s+([\d.]+)", text)
    v["lsb"] = (float(m.group(1)), float(m.group(2))) if m else None
    m = re.search(r"A-B offset: cal run ([+-][\d.]+) ps; eval run differs by ([+-][\d.]+) ps", text)
    v["offset"] = (float(m.group(1)), float(m.group(2))) if m else None
    m = re.search(r"cal : .*\((\d+) frames\)", text)
    m2 = re.search(r"eval: .*\((\d+) frames\)", text)
    v["frames"] = (int(m.group(1)) if m else None, int(m2.group(1)) if m2 else None)
    return v


def fom_db(sigma, c, tdead):
    return -10 * math.log10(sigma * sigma * c * tdead)


def verdict(v):
    if v["outl"] == 0.0 and v["sigma"] <= SIG_PASS:
        return "PASS"
    if v["outl"] == 0.0 and v["sigma"] <= SIG_MARG:
        return "MARGINAL"
    return "FAIL"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--util", required=True)
    ap.add_argument("--calib", required=True)
    ap.add_argument("--label", default="this build")
    ap.add_argument("--tdead", type=float, default=30.0, help="ns (default 30 = RTL estimate, unmeasured)")
    ap.add_argument("--wns", default="?", help="for the table row only")
    a = ap.parse_args()

    u = util_rows(read_text(a.util))
    if "chan_a" not in u:
        sys.exit(f"{a.util}: no chan_a row found")
    la, fa = u["chan_a"]
    c = la + fa
    v = calib_values(read_text(a.calib))
    s = v["sigma"]
    s2c = s * s * c
    db = fom_db(s, c, a.tdead)
    vd = verdict(v)

    print(f"== FoM for {a.label}  (T_dead {a.tdead:g} ns {'= RTL estimate, NOT measured' if a.tdead == 30 else 'given'})")
    print(f"chan_a LUT {la}  FF {fa}  C = {c}")
    if "chan_b" in u:
        lb, fb = u["chan_b"]
        print(f"chan_b LUT {lb}  FF {fb}  C = {lb + fb}")
    if "tdc_dual_board" in u:
        lt, ft = u["tdc_dual_board"]
        print(f"whole design LUT {lt}  FF {ft}")
    print(f"frames cal/eval {v['frames'][0]} / {v['frames'][1]}")
    print(f"sigma/ch {s:.2f} ps  (sigma_pair {v['sigma_pair']:.2f})   outliers {v['outl']:.3f} %")
    if v["floor"]:
        print(f"quantisation floor A/B {v['floor'][0]:.2f} / {v['floor'][1]:.2f} ps")
    if v["codes"]:
        print(f"codes / zero-width A {v['codes'][0]} / {v['codes'][1]}   B {v['codes'][2]} / {v['codes'][3]}")
    if v["lsb"]:
        print(f"LSB A/B {v['lsb'][0]:.2f} / {v['lsb'][1]:.2f} ps")
    if v["offset"]:
        print(f"A-B offset cal {v['offset'][0]:+.1f} ps, eval shift {v['offset'][1]:+.1f} ps")
    print(f"sigma^2 * C = {s2c:,.0f}   FoM = {db:.2f} dB")
    print("vs reference rows (same T_dead):")
    for lab, rc, rs, rdb in REF:
        print(f"  {lab:26s} C {rc:5d}  sigma {rs:.2f}  FoM {rdb:.2f} dB  -> delta {db - rdb:+.2f} dB")
    print(f"PRECISION VERDICT: {vd}  (PASS = 0.000 % outliers and sigma/ch <= {SIG_PASS}; MARGINAL <= {SIG_MARG})")
    fl = f"{v['floor'][0]:.2f} / {v['floor'][1]:.2f}" if v["floor"] else "?"
    print("\nresults-doc row (FoM delta in brackets vs the ea73937 reference, as in the doc):")
    s2c_txt = f"{s2c:,.0f}".replace(",", " ")
    print(f"| {a.label} | default impl | {la} / {fa} | {c} | {a.wns} | {s:.2f} ({v['sigma_pair']:.2f}) | "
          f"{v['outl']:.3f} % | {fl} | {s2c_txt} | {db:.2f} ({db - REF[0][3]:+.2f}) |")


if __name__ == "__main__":
    main()
