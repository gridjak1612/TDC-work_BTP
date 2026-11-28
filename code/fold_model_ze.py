#!/usr/bin/env python3
"""fold_model_ze.py -- fold_model_z for ETOP_FIX = 1 builds: the top-of-fold bubble fix
(snapshot_fold.v, g_etop) is applied to the raw bits, then fold_decode_z as before.
A DUMP of an ETOP_FIX build already carries fixed bits (pipe1 comes after the fix), and
the fix is idempotent, so `dump_taps.py --model fold_model_ze` checks the board exactly.
"""
import fold_model_z as _z
from fold_model_z import *          # LAUNCH_W, FOLD_W, NCNT, CNT_STEP, SW, from_hex, ...


def decode_z(bits, m=_z.M):
    return _z.decode_z(_z.etop_fix(bits), m)


decode = decode_z
