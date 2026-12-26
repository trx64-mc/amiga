#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""T362: hooks in FS-UAE 3.1.66: $DD4000-$DD5FFF of the A600/A1200 is the shared folder's window (share_window.cc), and a frame's end runs the commands of a file (uae_hook.cpp).
patch.py <source folder>"""
import sys

root = sys.argv[1]


def sub(path, pairs):
    path = root + "/" + path
    t = open(path, encoding="latin-1").read()
    for a, b in pairs:
        if t.count(a) != 1:
            sys.exit("patch.py: %s: %d times: %s" % (path, t.count(a), a[:70]))
        t = t.replace(a, b)
    open(path, "w", encoding="latin-1").write(t)


IN = "((addr >> 16) & 0xff) == 0xdd && (addr & 0xffff) >= 0x4000 && (addr & 0xffff) < 0x6000 && share_window_on()"
sub("src/gayle.cpp", [
    ("static void gayle2_write (uaecptr addr, uae_u32 v)", "#include \"share_window.h\"\nextern unsigned long long share_hook_us(void);\nstatic void gayle2_write (uaecptr addr, uae_u32 v)"),
    ("\treturn gayle2_read (addr);", "\tif (%s) return share_window_rd(addr & 0x1fff, share_hook_us());\n\treturn gayle2_read (addr);" % IN),
    ("\tgayle2_write (addr, value);", "\tif (%s) { share_window_wr(addr & 0x1fff, value & 0xff, share_hook_us()); return; }\n\tgayle2_write (addr, value);" % IN),
    ("void gayle_reset (int hardreset)\n{\n", "void gayle_reset (int hardreset)\n{\n\tshare_window_reset(hardreset);\n"),
])
sub("src/custom.cpp", [
    ("static void vsync_handler_post (void)\n{\n", "extern void share_hook_vsync(void);\nstatic void vsync_handler_post (void)\n{\n    share_hook_vsync();\n"),
])
