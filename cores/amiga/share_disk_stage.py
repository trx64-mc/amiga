#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""T362: record 8 of the .cor: the driver disk of the shared folder, packed, share-disk/disk.bin (tools/share_disk.py; the application makes the ADF of it, amiga_share.cc share_disk_make). Called by tools/pack_core.sh: core id, folder."""
import os
import subprocess
import sys

root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.exit(subprocess.call([sys.executable, "-I", os.path.join(root, "tools/share_disk.py"), "pack", os.path.join(root, sys.argv[2], "share-disk", "disk.bin")]))
