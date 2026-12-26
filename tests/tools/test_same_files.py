#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""The files both Amiga cores have a copy of, and that are one source, are byte for byte the same.

    python3 -I tests/tools/test_same_files.py
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
A500, A1200 = "cores/amiga/rtl/trx/", "cores/amiga1200/rtl/"
SAME = ("amiga_fb.v", "amiga_dbl.v", "amiga_share.v")
APP500, APP1200 = "cores/amiga/app/lib/", "cores/amiga1200/app/lib/"
APP_SAME = ("amiga_share.cc", "amiga_share.h", "amiga_crop.cc", "amiga_crop.h", "amiga_hdrom.cc", "amiga_hdrom.h", "newhdf.cc", "newhdf.h")

red = 0
for name in SAME:
    a, b = (open(os.path.join(ROOT, d, name), "rb").read() for d in (A500, A1200))
    if a != b:
        print("RED: %s%s and %s%s differ: a change goes into both" % (A500, name, A1200, name))
        red = 1
for name in APP_SAME:
    a, b = (open(os.path.join(ROOT, d, name), "rb").read() for d in (APP500, APP1200))
    if a != b:
        print("RED: %s%s and %s%s differ: a change goes into both" % (APP500, name, APP1200, name))
        red = 1
print("test_same_files: %s" % ("RED" if red else "PASS (%s)" % ", ".join(SAME + APP_SAME)))
sys.exit(red)
