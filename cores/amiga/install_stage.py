#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Record 8 of the .cor. Called by tools/pack_core.sh: core id, folder.

share-disk/disk.bin    T362: the driver disk of the shared folder, packed (tools/share_disk.py; the application reads it from the .cor and makes the ADF of it, amiga_share.cc share_disk_make)
hd-driver/             T370: the hard disk driver for a Kickstart without one (tools/lide_rom.py; amiga_hdrom.cc writes it to the Amiga's $F00000), with its licence
"""
import os
import shutil
import subprocess
import sys

root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
out = os.path.join(root, sys.argv[2])
subprocess.check_call([sys.executable, "-I", os.path.join(root, "tools/share_disk.py"), "pack", os.path.join(out, "share-disk", "disk.bin")])
lide, hd = os.path.join(root, "vendor/lide"), os.path.join(out, "hd-driver")
os.makedirs(hd, exist_ok=True)
shutil.copyfile(os.path.join(lide, "bin/lide.rom"), os.path.join(hd, "lide.rom"))
with open(os.path.join(hd, "LICENSE.txt"), "wb") as f:
    for name in ("NOTICE", "LICENSE"):
        with open(os.path.join(lide, name), "rb") as g:
            f.write(g.read() + b"\n")
