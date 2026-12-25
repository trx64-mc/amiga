#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""T362: record 8 of the .cor: the driver disk of the shared folder, share-disk/Shared folder.adf (tools/share_disk.py). Called by tools/pack_core.sh: core id, folder."""
import os
import subprocess
import sys

root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.exit(subprocess.call([sys.executable, "-I", os.path.join(root, "tools/share_disk.py"), "disk", os.path.join(root, sys.argv[2], "share-disk", "Shared folder.adf")]))
