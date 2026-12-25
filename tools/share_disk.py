#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""T362: the driver disk of the shared folder, "Shared folder.adf": an 880 KB Amiga disk (FFS, not bootable) with Install, Remove, a ReadMe and the three files Install copies.

    tools/share_disk.py disk OUT.adf    the disk, from cores/common/share_disk and vendor/misterfs; needs nothing but Python
    tools/share_disk.py build           the 68000 programs, cores/common/share_disk/bin (needs m68k-linux-gnu-gcc, Debian's gcc-m68k-linux-gnu; M68K names another prefix)
    tools/share_disk.py check           the programs are the sources': the SHA-256 of the sources always, the bytes where the same compiler is installed; and the disk's structure

The file system is MiSTer's binary (vendor/misterfs/L/MiSTerFileSystem) with the six letters of the volume's name changed: MiSTer -> Shared (vendor/misterfs/shared-name.patch is the
same change in its source).
"""
import hashlib
import os
import shutil
import struct
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "cores/common/share_disk")
BIN = os.path.join(SRC, "bin")
DRIVER = os.path.join(ROOT, "vendor/misterfs/L/MiSTerFileSystem")
DRIVER_SHA = "51af6ecaff488c996b946fec9f239f8832a1c5fcc3d4dfd1f79de2a13d16e71e"
PROGRAMS = (("handler", "handler.c", ()), ("Install", "install.c", ()), ("Remove", "install.c", ("-DREMOVE",)))
SOURCES = ("amiga.h", "handler.c", "install.c", "link.ld")
FLAGS = "-m68000 -mpcrel -Os -std=gnu11 -ffreestanding -nostdlib -fomit-frame-pointer -fno-common -fno-builtin -fno-tree-loop-distribute-patterns -fno-stack-protector -fno-pie -no-pie -fno-asynchronous-unwind-tables --param=min-pagesize=0 -Wall -Werror".split()
PREFIX = os.environ.get("M68K", "m68k-linux-gnu-")
DATE = (17890, 0, 0)                                    # 2026-12-25, so that the same sources make the same disk


def die(why):
    sys.exit("share_disk: " + why)


def rd(path):
    with open(path, "rb") as f:
        return f.read()


# ---- the programs -------------------------------------------------------------------------------------------------------------------------------------------
def compiler():
    return subprocess.check_output([PREFIX + "gcc", "-dumpfullversion"], text=True).strip() if shutil.which(PREFIX + "gcc") else ""


def compile_all():
    out = {}
    t = tempfile.mkdtemp()
    try:
        for name, src, extra in PROGRAMS:
            e, b = os.path.join(t, name + ".elf"), os.path.join(t, name + ".bin")
            subprocess.check_call([PREFIX + "gcc"] + FLAGS + list(extra) + ["-Wl,--build-id=none,--no-warn-rwx-segments", "-Wl,-T," + os.path.join(SRC, "link.ld"), "-Wl,--emit-relocs", "-o", e, os.path.join(SRC, src)])
            rel = subprocess.check_output([PREFIX + "readelf", "-rW", e], text=True)
            if "R_68K_32 " in rel or "R_68K_16 " in rel:
                die("%s has absolute addresses:\n%s" % (name, rel))
            if any(l.split()[1:2] == [".bad"] and int(l.split()[5], 16) for l in subprocess.check_output([PREFIX + "readelf", "-SW", e], text=True).replace("[ ", "[").splitlines()):
                die("%s has data that is written" % name)
            subprocess.check_call([PREFIX + "objcopy", "-O", "binary", "-j", ".text", e, b])
            out[name] = rd(b)
    finally:
        shutil.rmtree(t)
    return out


def stamp(gcc):
    return "gcc %s\n" % gcc + "".join("%s  %s\n" % (hashlib.sha256(rd(os.path.join(SRC, s))).hexdigest(), s) for s in SOURCES)


def hunk(code, rel=()):
    """An AmigaDOS load file of one code hunk."""
    code += bytes(-len(code) % 4)
    n = len(code) // 4
    r = struct.pack(">3I%dI2I" % len(rel), 0x3EC, len(rel), 0, *(list(rel) + [0, 0x3F2])) if rel else struct.pack(">I", 0x3F2)
    return struct.pack(">8I", 0x3F3, 0, 1, 0, 0, n, 0x3E9, n) + code + r


def driver():
    """MiSTer's file system: the code of its one hunk with the volume's name changed, and the offsets of its relocations."""
    d = rd(DRIVER)
    if hashlib.sha256(d).hexdigest() != DRIVER_SHA:
        die("vendor/misterfs/L/MiSTerFileSystem is not the file NOTICE names")
    size = struct.unpack_from(">I", d, 20)[0] * 4
    code, p, rel = d[32:32 + size], 32 + size, []
    if d[:20] != struct.pack(">5I", 0x3F3, 0, 1, 0, 0) or struct.unpack_from(">I", d, p)[0] != 0x3F7:      # HUNK_DREL32, read by dos.library as RELOC32SHORT
        die("the driver is not a load file of one hunk with short relocations")
    p += 4
    while True:
        n, to = struct.unpack_from(">2H", d, p)
        if n == 0:
            break
        if to:
            die("a relocation to another hunk")
        rel += struct.unpack_from(">%dH" % n, d, p + 4)
        p += 4 + 2 * n
    if struct.unpack(">I", d[-4:])[0] != 0x3F2 or (p + 2 + 3) // 4 * 4 + 4 != len(d):
        die("the driver's relocations are not as expected")
    if code.count(b"\x06MiSTer\0") != 1:
        die("the volume's name is not there once")
    return code.replace(b"\x06MiSTer\0", b"\x06Shared\0"), rel


def files(programs):
    stub, (code, rel) = programs["handler"], driver()
    if len(stub) % 4:
        die("the handler does not end on a longword")
    return hunk(stub + code, [r + len(stub) for r in rel]), hunk(programs["Install"]), hunk(programs["Remove"])


# ---- the icons (drawn here; four colours of the Workbench 2.0 and later: 0 grey, 1 black, 2 white, 3 blue) ------------------------------------------------------
class Pic:
    def __init__(self, w, h):
        self.w, self.h, self.p = w, h, [[0] * w for _ in range(h)]

    def box(self, x0, y0, x1, y1, c):
        for y in range(y0, y1 + 1):
            for x in range(x0, x1 + 1):
                self.p[y][x] = c

    def raised(self, x0, y0, x1, y1, c):
        self.box(x0, y0, x1, y1, c)
        self.box(x0, y0, x1, y0, 2)
        self.box(x0, y0, x0, y1, 2)
        self.box(x0, y1, x1, y1, 1)
        self.box(x1, y0, x1, y1, 1)

    def folder(self, x, y):
        self.raised(x, y, x + 12, y + 4, 3)
        self.raised(x, y + 3, x + 33, y + 14, 3)

    def planes(self):
        o = b""
        for bit in (0, 1):
            for row in self.p:
                bits = "".join(str(v >> bit & 1) for v in row).ljust((self.w + 15) // 16 * 16, "0")
                o += int(bits, 2).to_bytes(len(bits) // 8, "big")
        return o


def icon(kind, pic, x, y, tool=None, window=None, stack=8192):
    nil = 0x80000000                                    # CurrentX/Y: no position
    o = struct.pack(">HH", 0xE310, 1) + struct.pack(">I4h3H5IHI", 0, 0, 0, pic.w, pic.h + 1, 4, 3, 1, 1, 0, 0, 0, 0, 0, 1)
    o += struct.pack(">BB2I2I2II", kind, 0, 1 if tool else 0, 0, nil if x is None else x, nil if y is None else y, 1 if window else 0, 0, stack)
    if window:
        o += struct.pack(">4hBB7I4hH2I", *window, 255, 255, 0, 0x0240027F, 0, 0, 0, 0, 0, 90, 40, -1, -1, 1, 0, 0)
    o += struct.pack(">5hIBBI", 0, 0, pic.w, pic.h, 2, 1, 3, 0, 0) + pic.planes()
    if tool:
        o += struct.pack(">I", len(tool) + 1) + tool.encode() + b"\0"
    if window:
        o += struct.pack(">IH", 1, 1)                   # show the icons only, by icon
    return o


def icons():
    disk = Pic(40, 24)
    disk.raised(2, 0, 37, 23, 3)
    disk.raised(10, 1, 29, 8, 2)
    disk.box(22, 2, 25, 6, 1)
    disk.box(6, 11, 33, 21, 2)
    for y in (13, 16, 19):
        disk.box(9, y, 30, y, 1)
    inst = Pic(44, 26)
    inst.folder(5, 11)
    inst.box(20, 0, 24, 6, 1)
    for i in range(5):
        inst.box(18 + i, 7 + i, 26 - i, 7 + i, 1)
    rem = Pic(44, 26)
    rem.folder(5, 11)
    for i in range(9):
        rem.box(17 + i, i, 18 + i, i, 1)
        rem.box(25 - i, i, 26 - i, i, 1)
    page = Pic(32, 26)
    page.raised(4, 0, 27, 25, 2)
    for y in range(4, 22, 3):
        page.box(8, y, 23 if y < 19 else 16, y, 1)
    drv = Pic(44, 16)
    drv.folder(5, 0)
    return {"Disk.info": icon(1, disk, None, None, window=(40, 30, 330, 110)), "Install.info": icon(3, inst, 24, 8), "Remove.info": icon(3, rem, 124, 8),
            "ReadMe.info": icon(4, page, 224, 8, "SYS:Utilities/More"), "SHARE.info": icon(4, drv, None, None, "C:Mount")}


# ---- the disk -------------------------------------------------------------------------------------------------------------------------------------------------
class Adf:
    BLOCKS, ROOT, BM = 1760, 880, 881

    def __init__(self, name):
        self.b = bytearray(self.BLOCKS * 512)
        self.b[0:4] = b"DOS\1"
        self.used = {0, 1, self.ROOT, self.BM}
        self.next = 882
        self.put(self.ROOT, 0, 2, 0, 0, 72)
        self.put(self.ROOT, 78, 0xFFFFFFFF, self.BM)
        for at in (105, 118, 121):
            self.put(self.ROOT, at, *DATE)
        self.name(self.ROOT, name)
        self.put(self.ROOT, 127, 1)

    def put(self, blk, at, *v):
        struct.pack_into(">%dI" % len(v), self.b, blk * 512 + at * 4, *v)

    def get(self, blk, at):
        return struct.unpack_from(">I", self.b, blk * 512 + at * 4)[0]

    def name(self, blk, n):
        n = n.encode("latin-1")
        if len(n) > 30:
            die("a name is longer than 30 characters")
        self.b[blk * 512 + 432:blk * 512 + 433 + len(n)] = bytes([len(n)]) + n

    def alloc(self):
        for n in list(range(self.next, self.BLOCKS)) + list(range(2, self.ROOT)):
            if n not in self.used:
                self.used.add(n)
                self.next = n + 1
                return n
        die("the disk is full")

    def enter(self, parent, blk, name):
        h = len(name)
        for c in name.upper().encode("latin-1"):
            h = (h * 13 + c) & 0x7FF
        at = 6 + h % 72
        self.put(blk, 124, self.get(parent, at))
        self.put(blk, 125, parent)
        self.put(parent, at, blk)
        self.name(blk, name)
        self.put(blk, 105, *DATE)

    def dir(self, parent, name):
        d = self.alloc()
        self.put(d, 0, 2, d)
        self.put(d, 127, 2)
        self.enter(parent, d, name)
        return d

    def file(self, parent, name, data):
        f, n = self.alloc(), (len(data) + 511) // 512
        if n > 72:
            die("%s is longer than one header holds" % name)
        self.put(f, 0, 2, f, n)
        for i in range(n):
            d = self.alloc()
            part = data[i * 512:i * 512 + 512]
            self.b[d * 512:d * 512 + len(part)] = part
            self.put(f, 77 - i, d)
        self.put(f, 4, self.get(f, 77))
        self.put(f, 81, len(data))
        self.put(f, 127, 0xFFFFFFFD)
        self.enter(parent, f, name)

    def done(self):
        for n in range(2, self.BLOCKS):
            if n not in self.used:
                w = 1 + (n - 2) // 32
                self.put(self.BM, w, self.get(self.BM, w) | 1 << (n - 2) % 32)
        for n in sorted(self.used - {0, 1}):
            at = 0 if n == self.BM else 5
            if n == self.BM or (self.get(n, 0) == 2 and self.get(n, 127) in (1, 2, 0xFFFFFFFD) and (n == self.ROOT or self.get(n, 1) == n)):
                self.put(n, at, 0)
                self.put(n, at, -sum(struct.unpack_from(">128I", self.b, n * 512)) & 0xFFFFFFFF)
        return bytes(self.b)


def disk(programs):
    hand, inst, rem = files(programs)
    ic = icons()
    a = Adf("Shared folder")
    a.file(a.ROOT, "Disk.info", ic["Disk.info"])
    for n, d in (("Install", inst), ("Remove", rem), ("ReadMe", rd(os.path.join(SRC, "ReadMe")))):
        a.file(a.ROOT, n, d)
        a.file(a.ROOT, n + ".info", ic[n + ".info"])
    f = a.dir(a.ROOT, "Files")
    a.file(f, "trxshare-handler", hand)
    a.file(f, "SHARE", rd(os.path.join(SRC, "SHARE")))
    a.file(f, "SHARE.info", ic["SHARE.info"])
    return a.done()


def built():
    return {n: rd(os.path.join(BIN, n)) for n, _, _ in PROGRAMS}


def main(a):
    if a == ["build"]:
        os.makedirs(BIN, exist_ok=True)
        for n, d in compile_all().items():
            with open(os.path.join(BIN, n), "wb") as f:
                f.write(d)
            print("share_disk: %s %d bytes" % (n, len(d)))
        with open(os.path.join(BIN, "SOURCE"), "w") as f:
            f.write(stamp(compiler()))
    elif len(a) == 2 and a[0] == "disk":
        os.makedirs(os.path.dirname(os.path.abspath(a[1])), exist_ok=True)
        with open(a[1], "wb") as f:
            f.write(disk(built()))
    elif a == ["check"]:
        have = rd(os.path.join(BIN, "SOURCE")).decode()
        gcc = have.split()[1]
        if have != stamp(gcc):
            die("cores/common/share_disk/bin is not made from these sources: run tools/share_disk.py build")
        same = compiler() == gcc
        if same and compile_all() != built():
            die("cores/common/share_disk/bin is not what the compiler makes: run tools/share_disk.py build")
        d = disk(built())
        if len(d) != 901120:
            die("the disk has the wrong size")
        print("share_disk: PASS (%s, disk sha256 %s)" % ("compiled again and compared" if same else "the sources' SHA-256", hashlib.sha256(d).hexdigest()[:16]))
    else:
        die("usage: tools/share_disk.py disk OUT.adf | build | check")


main(sys.argv[1:])
