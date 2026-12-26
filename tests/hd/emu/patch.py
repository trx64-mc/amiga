#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""T370: FS-UAE 3.1.66 with the cores' hard disk hardware (the environment HD_CORE=1): Gayle's two IDE ports in every model, drives without LBA (nanomig.v's IDENTIFY), the extended ROM file at $F00000.
patch.py <source folder>, after tests/share/emu/patch.py"""
import sys


def sub(path, pairs):
    path = sys.argv[1] + "/src/" + path
    t = open(path, encoding="latin-1").read()
    for a, b in pairs:
        if t.count(a) != 1:
            sys.exit("patch.py: %s: %d times: %s" % (path, t.count(a), a[:70]))
        t = t.replace(a, b)
    open(path, "w", encoding="latin-1").write(t)


sub("main.cpp", [("\tif (p->parallel_postscript_emulation)\n", "\tif (getenv(\"HD_CORE\")) p->cs_ide = IDE_A600A1200;\n\tif (p->parallel_postscript_emulation)\n"),
                 ("\t\tp->cs_ide = 0;\n", "\t\tp->cs_ide = getenv(\"HD_CORE\") ? IDE_A600A1200 : 0;\n")])
sub("ide.cpp", [("\tpw (ide, 49, (1 << 9) | (1 << 8));", "\tpw (ide, 49, getenv(\"HD_CORE\") ? 0 : (1 << 9) | (1 << 8));")])
# where the machine is, every 5 s of its own time: a boot that stands still says where
sub("custom.cpp", [("    share_hook_vsync();\n", "    share_hook_vsync();\n    if (getenv(\"HD_CORE\")) { static int n; if (++n % 250 == 0) write_log(\"[hd] %d s, pc %08x\\n\", n / 50, (unsigned)m68k_getpc()); }\n")])
sub("memory.cpp", [("\t\tif (currprefs.cs_cd32cd) {\n\t\t\textendedkickmem_type = EXTENDED_ROM_CD32;\n\t\t} else if (currprefs.cs_cdtvcd",
                    "\t\tif (getenv(\"HD_CORE\")) {\n\t\t\textendedkickmem_type = EXTENDED_ROM_CDTV;\n\t\t} else if (currprefs.cs_cd32cd) {\n\t\t\textendedkickmem_type = EXTENDED_ROM_CD32;\n\t\t} else if (currprefs.cs_cdtvcd")])
