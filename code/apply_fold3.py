#!/usr/bin/env python3
"""apply_fold3.py -- folding step 3: small edits to existing files.
Run once from code\\ :   python apply_fold3.py
  tdc_dual_top.v / tdc_dual_board.v : RAW_W 175 -> 176 (32 + 136 + 8 counting taps)
  dump_tx.v                         : raw176 = raw (no zero-width pad at 176)
  dump_taps.py                      : use fold_model3 (step-3 geometry + decoder)
Each edit must match exactly once; nothing is written unless all match.
Line endings are preserved.
"""
import sys

EDITS = {
    "tdc_dual_top.v": [
        ("parameter integer RAW_W          = 175", "parameter integer RAW_W          = 176"),
    ],
    "tdc_dual_board.v": [
        ("localparam integer RAW_W       = 175;", "localparam integer RAW_W       = 176;"),
    ],
    "dump_tx.v": [
        ("{{(176-RAW_W){1'b0}}, raw}", "raw"),
    ],
    "dump_taps.py": [
        ("import fold_model as fm", "import fold_model3 as fm"),
    ],
}

out, ok = {}, True
for path, edits in EDITS.items():
    s = open(path, newline="").read()
    for a, b in edits:
        n = s.count(a)
        if n != 1:
            print(f"FAIL {path}: '{a}' found {n} times"); ok = False
        else:
            s = s.replace(a, b)
    out[path] = s
if not ok:
    print("nothing written"); sys.exit(1)
for path, s in out.items():
    open(path, "w", newline="").write(s)
    print(f"patched {path}")
