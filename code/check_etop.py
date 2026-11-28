#!/usr/bin/env python3
"""check_etop.py tb_etop_out.txt -- every line 'din stream' (stream = pipe0, 2 clocks after din)."""
import sys
import fold_model_z as z
W = 176
bad = n = 0
for line in open(sys.argv[1]):
    a, b = line.split()
    din = [(int(a, 16) >> i) & 1 for i in range(W)]
    st = [(int(b, 16) >> i) & 1 for i in range(W)]
    n += 1
    if z.etop_fix(din) != st:
        bad += 1
print(f"tb_etop: {n} vectors, {bad} mismatches -> {'PASS' if bad == 0 and n > 3000 else 'FAIL'}")
