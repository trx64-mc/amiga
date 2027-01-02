#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# #525: Format of an old Workbench on an image of `Create blank HDF` with 512 KB chip RAM, in FS-UAE: format.sh WORK. Format takes one cylinder of the disk as chip RAM in one piece
# (heads x sectors x 512, MEMF_CHIP), so an image with 16 heads (504 KB, versions before 0.12.0) fails with 512 KB chip RAM and passes with 1 MB; the one with 2 heads passes.
#   WORK/kick13.rom, wb.adf   a person's own files, only read, in no repository: Kickstart 1.3 and a Workbench disk 1.2 or 1.3 (old file system, its Startup-Sequence in one block)
#   WORK/new.hdf              k33-9.hdf of test_newhdf.cc (NEWHDF_OUT): 10 MB, old file system
#   UAE_IMAGE                 an image with fs-uae built in its working folder, Xvfb and imagemagick (tests/share/emu/Dockerfile up to `make`)
# The proof is the volume's name in the image; WORK/<case>/a.png is the screen.
set -e
W=$(cd "$1" && pwd)
python3 -I - "$W" <<'P'
import struct, sys
W = sys.argv[1]
def seal(b, o, n, c):
    struct.pack_into('>I', b, o + c * 4, 0)
    struct.pack_into('>I', b, o + c * 4, -sum(struct.unpack_from('>%dI' % n, b, o)) & 0xffffffff)
d = bytearray(open(W + '/wb.adf', 'rb').read())
L = lambda n, i: struct.unpack_from('>I', d, n * 512 + i * 4)[0]
def find(n, name):
    for i in range(6, 78):
        k = L(n, i)
        while k:
            if d[k * 512 + 433:k * 512 + 433 + d[k * 512 + 432]].lower() == name: return k
            k = L(k, 124)
    sys.exit('format.sh: wb.adf has no %s' % name.decode())
h = find(find(880, b's'), b'startup-sequence'); b = L(h, 4)
t = b'failat 30\nDir RAM:\necho >RAM:nl ""\nSYS:System/Format <RAM:nl DRIVE DH0: NAME done\necho "after"\n'
d[b * 512 + 24:b * 512 + 512] = t + bytes(488 - len(t))
struct.pack_into('>I', d, b * 512 + 12, len(t)); struct.pack_into('>I', d, b * 512 + 16, 0); seal(d, b * 512, 128, 5)
struct.pack_into('>I', d, h * 512 + 81 * 4, len(t)); seal(d, h * 512, 128, 5)
open(W + '/boot.adf', 'wb').write(d)
n = bytearray(open(W + '/new.hdf', 'rb').read())           # the layout before #525: the same blocks, 16 heads
R = lambda o, i: struct.unpack_from('>I', n, o + i * 4)[0]
S = lambda o, i, v: struct.pack_into('>I', n, o + i * 4, v)
if R(0, 18) != 2: sys.exit('format.sh: new.hdf has %d heads, not 2' % R(0, 18))
for i in (16, 20, 24, 25): S(0, i, R(0, i) // 8)
S(0, 18, 16); S(0, 34, 1); S(0, 35, R(0, 16) - 1); S(0, 36, 1008); seal(n, 0, 64, 2)
S(512, 35, 16); S(512, 41, R(512, 41) // 8); S(512, 42, (R(512, 42) + 1) // 8 - 1); seal(n, 512, 64, 2)
open(W + '/old.hdf', 'wb').write(n)
P
one() {   # case, image, chip RAM, the volume's name afterwards
  local c=$1 w=$W/$1 n
  rm -rf "$w"; mkdir -p "$w/home"; cp "$W/$2.hdf" "$w/t.hdf"; cp "$W/boot.adf" "$W/kick13.rom" "$w/"
  docker run -d --rm --init --name "format-$c-$$" --user "$(id -u):$(id -g)" -v "$w:/w" -e HOME=/w/home -e SDL_AUDIODRIVER=dummy -e DISPLAY=:1 -e XDG_RUNTIME_DIR=/tmp "${UAE_IMAGE:?an image with fs-uae}" sh -c \
    "Xvfb :1 -screen 0 960x720x24 >/dev/null 2>&1 & sleep 1; exec nice -n 10 ./fs-uae --fullscreen=0 --window-width=960 --window-height=720 --amiga_model=A500 --chip_memory=$3 --slow_memory=512 --kickstart_file=/w/kick13.rom --floppy_drive_0=/w/boot.adf --hard_drive_0=/w/t.hdf --floppy_drive_speed=0 --base_dir=/w/home --floppy_drive_volume=0 --video_sync=0 --warp_mode=1 --stdout > /w/uae.log 2>&1" > /dev/null
  sleep "${WAIT:-45}"; docker exec "format-$c-$$" import -display :1 -window root /w/a.png; docker kill "format-$c-$$" > /dev/null
  n=$(python3 -I -c 'import struct, sys; d = open(sys.argv[1], "rb").read(); p = lambda i: struct.unpack_from(">I", d, 512 + i * 4)[0]; c = p(35) * p(37); r = (p(41) * c + (p(42) - p(41) + 1) * c // 2) * 512; print(d[r + 433:r + 433 + d[r + 432]].decode())' "$w/t.hdf")
  if [ "$n" = "$4" ]; then echo "PASS $c: the volume is \"$n\""; else echo "FAIL $c: the volume is \"$n\", not \"$4\""; return 1; fi
}
one old512 old 512 a & a=$!; one new512 new 512 done & b=$!; one old1024 old 1024 done & c=$!
bad=0; for p in $a $b $c; do wait $p || bad=1; done; exit $bad
