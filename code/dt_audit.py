#!/usr/bin/env python3
"""dt_audit.py -- where are the missing DT hits? (read-only audit of a dt_read.py CSV)

    python dt_audit.py ..\\data\\dt_<hash>.csv [--full-sel 6] [--out report.txt]

Stream facts this relies on (dt_measure.v / dt_read.py):
  * per burst the board sends channel A's results (idx 0, 1, ...) then B's, all with the
    same (burst, sel); burst is an 8-bit counter that advances once per burst, even when
    no frame is sent; idx counts the channel's captures inside the burst, so a TDC miss
    shortens the idx run, it never leaves a hole in it;
  * dt_read's framer loses AT LEAST 3 consecutive frames whenever the byte stream breaks
    (the broken frame + 2 good frames before it re-locks), and the first 2 frames of the
    file are lost the same way.
So, for settings where every pulse should be captured (sel >= --full-sel), each burst is
expected as A0 A1 A2 A3 B0 B1 B2 B3. Missing positions are grouped into runs over the
whole stream (a missing burst id = 8 missing positions):
  STREAM  run >= 3 positions, or touching the start/end of the file or a missing burst id
  ISOLATED run of 1-2 positions with received frames on both sides: a framer resync
           cannot do that -> a real per-channel miss (or a board-side loss)
Also prints every idx hole / order violation (impossible for a TDC miss).
ASCII output only.
"""
import argparse, csv
from collections import Counter, defaultdict


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("csv")
    ap.add_argument("--full-sel", type=int, default=6,
                    help="settings >= this are expected to capture every pulse (default 6)")
    ap.add_argument("--out")
    a = ap.parse_args()
    lines = []

    def say(s=""):
        print(s)
        lines.append(s)

    rows = []
    with open(a.csv, newline="") as fh:
        for r in csv.DictReader(fh):
            rows.append((int(r["ch"]), int(r["idx"]), int(r["burst"]), int(r["sel"]), int(r["npulse"])))
    np_ = max(r[4] for r in rows)

    # burst instances in stream order
    inst = []
    for ch, idx, b, s, _ in rows:
        if not inst or inst[-1]["key"] != (b, s):
            inst.append(dict(key=(b, s), fr=[]))
        inst[-1]["fr"].append((ch, idx))
    say(f"{len(rows)} records, {len(inst)} burst instances, npulse {np_}, full-capture settings sel >= {a.full_sel}")

    # burst-id gaps between consecutive instances
    gaps = []
    for i in range(1, len(inst)):
        b0, s0 = inst[i - 1]["key"]
        b1, s1 = inst[i]["key"]
        d = (b1 - b0) % 256
        inst[i]["gap_before"] = d - 1
        if d != 1:
            gaps.append((i, b0, s0, b1, s1, d - 1))
    inst[0]["gap_before"] = None
    say(f"burst-id gaps (missing burst ids between two received bursts): {len(gaps)}")
    for i, b0, s0, b1, s1, n in gaps[:60]:
        say(f"  at instance {i:6d}: burst {b0:3d} sel {s0:2d} -> burst {b1:3d} sel {s1:2d}: {n} burst id(s) missing")
    if len(gaps) > 60:
        say(f"  ... {len(gaps) - 60} more")

    # idx holes / order violations
    bad = 0
    for i, x in enumerate(inst):
        fa = [k for c, k in x["fr"] if c == 0]
        fb = [k for c, k in x["fr"] if c == 1]
        chs = [c for c, _ in x["fr"]]
        order_ok = chs == sorted(chs)
        holes = (fa and fa != list(range(fa[0], fa[0] + len(fa)))) or (fb and fb != list(range(fb[0], fb[0] + len(fb))))
        start_ok = (not fa or fa[0] == 0) and (not fb or fb[0] == 0)
        x["fa"], x["fb"] = fa, fb
        x["struct_ok"] = order_ok and not holes and start_ok
        if not x["struct_ok"]:
            bad += 1
            if bad <= 30:
                say(f"  structure: instance {i} key {x['key']} frames {x['fr']}")
    say(f"burst instances with an idx hole, idx not starting at 0, or B before A: {bad}")

    # missing-position runs over the full-capture settings
    exp = [(0, k) for k in range(np_)] + [(1, k) for k in range(np_)]
    seq = []          # list of (instance, position, present) ; None marks an unknown span
    for i, x in enumerate(inst):
        g = x["gap_before"]
        if g:
            seq.append(("GAP", g))
        if i == 0:
            seq.append(("EDGE", 0))
        if x["key"][1] < a.full_sel:
            seq.append(("SHORT", 0))      # a short-period setting: real misses expected, unknown pattern
            continue
        have = set(x["fr"])
        for p in exp:
            seq.append((i, p, p in have))
    seq.append(("EDGE", 0))

    runs = []         # (instances involved, n missing, kind)
    cur, curi, left = 0, [], None
    prev_tok = "EDGE"
    for t in seq:
        if isinstance(t[0], str):
            if cur:
                runs.append(dict(inst=sorted(set(curi)), n=cur, left=left, right=t[0]))
                cur, curi = 0, []
            prev_tok = t[0]
            continue
        i, p, present = t
        if present:
            if cur:
                runs.append(dict(inst=sorted(set(curi)), n=cur, left=left, right="FRAME"))
                cur, curi = 0, []
            prev_tok = "FRAME"
        else:
            if not cur:
                left = prev_tok
            cur += 1
            curi.append(i)
    for r in runs:
        if r["n"] >= 3 or r["left"] in ("EDGE", "GAP") or r["right"] in ("EDGE", "GAP"):
            r["kind"] = "STREAM"
        elif r["left"] == "FRAME" and r["right"] == "FRAME":
            r["kind"] = "ISOLATED"
        else:
            r["kind"] = "AMBIG"     # 1-2 missing next to a short-period setting
    say("")
    say(f"missing-frame runs in sel >= {a.full_sel} (expected {2 * np_} frames per burst):")
    kinds = Counter(r["kind"] for r in runs)
    say("  " + ", ".join(f"{k}: {v} runs" for k, v in sorted(kinds.items())) if runs else "  none")
    per = defaultdict(lambda: Counter())
    for r in runs:
        for i in r["inst"]:
            x = inst[i]
            have = set(x["fr"])
            per[x["key"][1]][(r["kind"], "A")] += sum(1 for k in range(np_) if (0, k) not in have)
            per[x["key"][1]][(r["kind"], "B")] += sum(1 for k in range(np_) if (1, k) not in have)
    for r in runs:
        x0 = inst[r["inst"][0]]
        say(f"  {r['kind']:8s} {r['n']:3d} missing, bounded by {r['left']}/{r['right']}, instances {r['inst'][0]}..{r['inst'][-1]}"
            f" first key (burst {x0['key'][0]}, sel {x0['key'][1]}), frames there {x0['fr']}")
    say("")
    say("  missing hits per setting by class (A / B), from incomplete received bursts only:")
    for s in sorted(per):
        c = per[s]
        say(f"   sel {s:2d}: STREAM {c[('STREAM','A')]}/{c[('STREAM','B')]}  ISOLATED {c[('ISOLATED','A')]}/{c[('ISOLATED','B')]}"
            f"  AMBIG {c[('AMBIG','A')]}/{c[('AMBIG','B')]}")
    if a.out:
        open(a.out, "w").write("\n".join(lines) + "\n")


if __name__ == "__main__":
    main()
