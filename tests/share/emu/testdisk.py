#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""T362: a floppy "TEST" with three scripts to double-click in the emulated Amiga (IconX of its Workbench runs them): Copies (files in both directions, an assign, the errors), AVision (AmigaVision's
S:mount-misterfs and two calls of its avs-vadjust), Show (assign, info, list).

    testdisk.py OUT.adf AMIGAVISION      AMIGAVISION: a checkout of github.com/amigavision/AmigaVision, from which mount-misterfs, avs-vadjust and avs-uname are read
"""
import os
import struct
import sys

R = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../../tools/share_disk.py")
src = open(R).read()
g = {"__file__": R, "__name__": "share_disk"}
exec(compile(src[:src.rindex("main(sys.argv[1:])")], R, "exec"), g)


def script_icon(x, y, name):
    p = g["Pic"](44, 26)
    p.raised(2, 2, 41, 23, 2)
    p.box(8, 8, 35, 9, 1)
    p.box(8, 13, 30, 14, 1)
    b = bytearray(g["icon"](4, p, x, y, "C:IconX"))
    struct.pack_into(">I", b, 54, 1)                         # do_ToolTypes
    t = b"WINDOW=CON:0/11/640/245/%s/WAIT/CLOSE\0" % name.encode()
    return bytes(b) + struct.pack(">2I", 8, len(t)) + t


S = {}
S['Copies'] = '''failat 30
echo "--- the host's file"
type Shared:hello.txt
echo "--- both directions"
copy Shared:big.bin RAM:big.bin
copy RAM:big.bin Shared:back.bin
copy C:Copy Shared:Copy.fromAmiga
makedir Shared:Drawer
assign WORK: Shared:Drawer
copy TEST:Copies WORK:one
copy WORK:one WORK:two
rename WORK:two WORK:three
delete WORK:one
list Shared: 
list WORK:
echo "more" >>WORK:three
type WORK:nothere
info SHARE:
assign WORK:
delete Shared:Drawer
echo "--- done"
'''
S['AVision'] = '''failat 21
path TEST: add
assign EXISTS MiSTer:
echo "assign EXISTS MiSTer: $RC"
execute TEST:mount-misterfs
if exists MiSTer:Disk.info
  echo "Disk.info is there"
else
  echo "Disk.info is not there"
endif
copy TEST:Copies.info MiSTer:Disk.info
echo "copied Disk.info: $RC"
TEST:avs-vadjust
echo "avs-vadjust: $RC"
if exists MiSTer:ags_boot
  echo "ags_boot is there"
else
  echo "ags_boot is not there"
endif
list MiSTer:
TEST:avs-vadjust S=5 V=4
echo "avs-vadjust S=5 V=4: $RC"
echo "--- done"
'''
S['Show'] = '''failat 30
assign
info
list Shared:
list SYS:L/trxshare-handler SYS:Devs/DOSDrivers/SHARE#?
echo "--- done"
'''

a = g["Adf"]("TEST")
p = g["Pic"](40, 24)
p.raised(2, 0, 37, 23, 2)
a.file(a.ROOT, "Disk.info", g["icon"](1, p, None, None, window=(40, 120, 330, 110)))
for i, (n, t) in enumerate(S.items()):
    a.file(a.ROOT, n, t.encode())
    a.file(a.ROOT, n + ".info", script_icon(24 + 100 * i, 8, n))
for n in ("S/mount-misterfs", "C/avs-vadjust", "C/avs-uname"):
    with open(os.path.join(sys.argv[2], "configs/Layers/Base/DH0", n), "rb") as f:
        a.file(a.ROOT, n[2:], f.read())
with open(sys.argv[1], "wb") as f:
    f.write(a.done())
