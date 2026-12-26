#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""T370: the hard disk driver's ROM of the Amiga cores ($F00000), vendor/lide/bin/lide.rom: lide.device for the core's IDE ports, linked for its address.

    tools/lide_rom.py build    vendor/lide/bin (needs m68k-amigaos-gcc: run it in the image IMAGE below)
    tools/lide_rom.py check    the ROM is the one build made from these sources: bin/SOURCE holds the SHA-256 of the ROM and of every source, the compiler and its flags. Where that compiler is installed
                               the ROM is made again and compared
"""
import hashlib
import os
import shutil
import struct
import subprocess
import sys
import tempfile

SRC = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "vendor/lide")
BIN = os.path.join(SRC, "bin")
IMAGE = "liv2/amiga-gcc@sha256:570461426e8eabdde4f7507da62ed985a9c07147ecb12d0754d85678255eb34d"
BASE, HEAD, ROOM = 0xF00000, 16, 65536
CSRC = "device.c ata.c atapi.c scsi.c iotask.c lide_alib.c 3rdparty/mounter/mounter.c debug.c".split()
ASRC = "endskip.S bootblock.S".split()                  # endskip is the last of the link, after the C library
FLAGS = ("-mcpu=68000 -Wall -Wno-multichar -Wno-pointer-sign -Os -fomit-frame-pointer -DCDBOOT=0 -DNO_RDBLAST=1 -DMINIMIG_IDE=1 "
         "-DDEVICE_VERSION=40 -DDEVICE_REVISION=16 -DGIT_REF=TRX64 -DBUILD_DATE=26.12.2026").split()


def die(why):
    sys.exit("lide_rom: " + why)


def rd(p):
    with open(p, "rb") as f:
        return f.read()


def compiler():
    return subprocess.check_output(["m68k-amigaos-gcc", "--version"], text=True).splitlines()[0].strip() if shutil.which("m68k-amigaos-gcc") else ""


def sources():
    out = []
    for d, _, files in os.walk(SRC):
        out += [os.path.relpath(os.path.join(d, f), SRC) for f in files if f.endswith((".c", ".h", ".S", ".ld"))]
    return sorted(out)


def stamp(gcc, rom):
    return "%s\nflags: %s\n%s  bin/lide.rom\n" % (gcc, " ".join(FLAGS), hashlib.sha256(rom).hexdigest()) + "".join("%s  %s\n" % (hashlib.sha256(rd(os.path.join(SRC, s))).hexdigest(), s) for s in sources())


def place(h):
    """one CODE hunk of an Amiga load file, its absolute longs moved to BASE + HEAD"""
    v = lambda at: struct.unpack_from(">I", h, at)[0]
    if v(0) != 0x3F3 or v(4) or v(8) != 1:
        die("the link is not one hunk")
    if v(24) & 0x3FFFFFFF != 0x3E9:
        die("the hunk is not code")
    n = v(28) * 4
    code, at = bytearray(h[32:32 + n]), 32 + n
    while at < len(h) and v(at) != 0x3F2:
        kind, at = v(at) & 0x3FFFFFFF, at + 4
        if kind not in (0x3EC, 0x3F7, 0x3FC):
            die("hunk %x is not known" % kind)
        while True:
            if kind == 0x3EC:
                c, at = v(at), at + 4
                if not c:
                    break
                to, offs, at = v(at), struct.unpack_from(">%dI" % c, h, at + 4), at + 4 + 4 * c
            else:
                start = at
                c, at = struct.unpack_from(">H", h, at)[0], at + 2
                if not c:
                    at = start + ((at - start) + 3 & ~3) if (start & 3) == 0 else at + 3 & ~3
                    break
                to, offs, at = struct.unpack_from(">H", h, at)[0], struct.unpack_from(">%dH" % c, h, at + 2), at + 2 + 2 * c
            if to:
                die("a relocation to another hunk")
            for o in offs:
                struct.pack_into(">I", code, o, struct.unpack_from(">I", code, o)[0] + BASE + HEAD)
    return bytes(code)


def compile_rom():
    t = tempfile.mkdtemp()
    try:
        objs = []
        for s in CSRC + ASRC:
            o = os.path.join(t, os.path.basename(s) + ".o")
            subprocess.check_call(["m68k-amigaos-gcc", "-c", "-o", o] + (FLAGS if s.endswith(".c") else ["-mcpu=68000"]) + [s], cwd=SRC)
            objs.append(o)
        out = os.path.join(t, "lide")
        end = objs[len(CSRC)]
        subprocess.check_call(["m68k-amigaos-ld", "-s", "-o", out] + [o for o in objs if o != end] + ["-lc", "lide.ld", end], cwd=SRC)
        code = place(rd(out))
    finally:
        shutil.rmtree(t)
    # the first word must not be $1111: exec would jump to $F00002 before the machine is set up. exec looks for $4AFC from $F00000 on.
    rom = b"\0" * HEAD + code
    if len(rom) > ROOM:
        die("the ROM is larger than its place: %d bytes" % len(rom))
    tag = [i for i in range(0, len(rom) - 26, 2) if rom[i:i + 6] == struct.pack(">HI", 0x4AFC, BASE + i)]
    if len(tag) != 1:
        die("%d resident tags" % len(tag))
    end, = struct.unpack_from(">I", rom, tag[0] + 6)
    if not BASE + tag[0] < end <= BASE + len(rom):
        die("the resident tag's end is outside the ROM")
    return rom


def main(a):
    if a == ["build"]:
        os.makedirs(BIN, exist_ok=True)
        rom = compile_rom()
        with open(os.path.join(BIN, "lide.rom"), "wb") as f:
            f.write(rom)
        with open(os.path.join(BIN, "SOURCE"), "w") as f:
            f.write(stamp(compiler(), rom))
        print("lide_rom: %d bytes, sha256 %s" % (len(rom), hashlib.sha256(rom).hexdigest()))
    elif a == ["check"]:
        have = rd(os.path.join(BIN, "SOURCE")).decode()
        gcc = have.splitlines()[0]
        rom = rd(os.path.join(BIN, "lide.rom"))
        diff = sorted(set(have.splitlines()) ^ set(stamp(gcc, rom).splitlines()))
        if diff or have != stamp(gcc, rom):
            die("vendor/lide/bin is not made from these sources with these flags: run tools/lide_rom.py build\n  " + "\n  ".join(diff[:8]))
        same = compiler() == gcc
        if same and compile_rom() != rom:
            die("vendor/lide/bin/lide.rom is not what the compiler makes: run tools/lide_rom.py build")
        print("lide_rom: PASS (%s)" % ("compiled again and compared" if same else "the SHA-256 of the ROM and its sources, the flags"))
    else:
        die("usage: tools/lide_rom.py build | check")


main(sys.argv[1:])
