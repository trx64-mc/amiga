#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# T370: the core's own gateware (cores/amiga/sim/run_l2.sh: 68000, chipset, Gayle, IDE engine, sector service, DDR2) boots a real Kickstart from hard disk images, with lide.rom at $F00000: run.sh WORK [case ...]
#   WORK/kick13.rom, kick204.rom, kick205.rom   a person's own files, in no repository
#   WORK/hdf/                                   what test_newhdf.cc writes with NEWHDF_OUT
#   k13-h32: HD0 with 32 heads (made with rdbtool; the files lie behind head 16); none: 1.3 with no disk at all, with and without the driver: the same screen, and how much later
#   cases: k13, k204 (HD0, HD1, HD2; 2.04 boots from the fast file system), k13-gap (no HD1), k205 (its own scsi.device, zeros instead of lide.rom: HD0 and HD1)
# hdtest writes a file on every volume and reads it back, the host reads the files out of the images. hd_trace.txt says what the CPU did at the IDE ports. Needs docker and the image share-emu (tests/share/emu/build.sh) for its amitools. About 7 simulated seconds an hour.
# shellcheck source=/dev/null disable=SC2015
set -e
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../.." && pwd)
W=$(cd "$1" && pwd); shift; [ $# -gt 0 ] || set -- k13 k204 k13-gap k205 k13-h32 none
. "$root/ci/images.env"; bad=0; N=${N:-20480}; U="--user $(id -u):$(id -g)"; mkdir -p "$W/home"
gcc=$(sed -n 's/^IMAGE = "\(.*\)"/\1/p' "$root/tools/lide_rom.py")
# shellcheck disable=SC2086
tools() { docker run --rm $U -v "$W:/w" -w "/w/$1" -e HOME=/w/home "${AMITOOLS_IMAGE:-share-emu}" sh -c "$2"; }
cp "$here/hdtest.c" "$W/"; cp "$root/vendor/lide/bin/lide.rom" "$W/"; echo hdtest > "$W/startup"
# shellcheck disable=SC2086
docker run --rm $U -v "$W:/w" -w /w "$gcc" m68k-amigaos-gcc -m68000 -Os -DN=$N -fomit-frame-pointer -fno-toplevel-reorder -nostdlib -s -o hdtest hdtest.c
one() {   # case, Kickstart, the volumes expected, the drives behind HD0 (D: the driver), the image HD0
  local c=$1 k=$2 want=$3 d=$4 r="+HDF_RW +HDF=/k/$1/h0.hdf" v i ok=1
  rm -rf "${W:?}/$c"; mkdir -p "$W/$c"; cp --sparse=always "$W/hdf/$5.hdf" "$W/$c/h0.hdf"; 
  case $d in *1*) cp --sparse=always "$W/hdf/k34-99.hdf" "$W/$c/h1.hdf"; tools "$c" "xdftool h1.hdf open part=0 + relabel one && xdftool h1.hdf open part=1 + relabel one-2" > /dev/null;; esac
  case $d in *2*) cp --sparse=always "$W/hdf/k33-9.hdf" "$W/$c/h2.hdf"; tools "$c" "xdftool h2.hdf open part=0 + relabel two" > /dev/null;; esac
  tools "$c" "xdftool h0.hdf open part=0 + relabel boot + makedir s + write ../startup s/startup-sequence + write ../hdtest hdtest" > /dev/null
  case $d in *1*) r="$r +HDF1=/k/$c/h1.hdf";; esac; case $d in *2*) r="$r +HDF2=/k/$c/h2.hdf";; esac; case $d in *D*) r="$r +HDROM=/k/lide.rom";; *) r="$r +HDROM=/dev/null";; esac
  # shellcheck disable=SC2086
  docker run --rm $U --cpus 3 -e HOME=/tmp -v "$root:/s" -v "$W:/k" -w /s -e BOOT=1 -e IDE=1 -e OUT_SUFFIX="$c" -e KICK="/k/$k" -e DUMPUS=500000 -e VOPT="-O3 -CFLAGS -O3 -CFLAGS -march=native" -e STOPUS="${STOPUS:-60000000}" -e RUNARGS="$r" "$SIM_IMAGE" \
    sh cores/amiga/sim/run_l2.sh > "$W/$c/run.log" 2>&1 || true
  cp "$root/cores/amiga/sim/build/l2boot$c/hd_trace.txt" "$W/$c/" || true
  tools "$c" "xdftool h0.hdf open part=0 + read result result; xdftool h0.hdf open part=0 + read t.bin boot.bin; xdftool h1.hdf open part=0 + read t.bin one.bin; xdftool h1.hdf open part=1 + read t.bin one-2.bin; xdftool h2.hdf open part=0 + read t.bin two.bin" > /dev/null 2>&1 || true
  echo "== $c"; cat "$W/$c/result" 2>/dev/null || { echo "FAIL $c: no result: the machine did not boot from HD0"; bad=1; return; }
  for v in boot one one-2 two; do
    i=$v; [ $v = boot ] && i=SYS
    case " $want " in *" $v "*) grep -q "^PASS $i:" "$W/$c/result" && python3 -I -c 'import sys; n = int(sys.argv[2]); sys.exit(open(sys.argv[1], "rb").read() != bytes((i * 7 + (i >> 8)) & 255 for i in range(n)))' "$W/$c/$v.bin" "$N" || ok=0;;
      *) grep -q "^FAIL $i:" "$W/$c/result" || ok=0;; esac
  done
  if [ $ok = 1 ]; then echo "PASS $c: $want: written and read back, the host reads the same"; else echo "FAIL $c"; bad=1; fi
}
# no drive at all: the driver's machine and the one with zeros at $F00000 have to end at the same picture
none() {
  local v r
  for v in driver zeros; do
    r=/k/lide.rom; [ $v = driver ] || r=/dev/null
    mkdir -p "$W/none-$v"; rm -f "$root/cores/amiga/sim/build/l2bootnone-$v"/img_*.ppm
    # shellcheck disable=SC2086
    docker run --rm $U --cpus 3 -e HOME=/tmp -v "$root:/s" -v "$W:/k" -w /s -e BOOT=1 -e IDE=1 -e OUT_SUFFIX="none-$v" -e KICK=/k/kick13.rom -e DUMPUS=200000 -e VOPT="-O3 -CFLAGS -O3 -CFLAGS -march=native" -e STOPUS="${NONEUS:-9000000}" \
      -e RUNARGS="+NODISK +HDROM=$r" "$SIM_IMAGE" sh cores/amiga/sim/run_l2.sh > "$W/none-$v/run.log" 2>&1 &
  done
  wait
  python3 -I - "$root/cores/amiga/sim/build/l2bootnone-driver" "$root/cores/amiga/sim/build/l2bootnone-zeros" <<'P' || bad=1
import glob, sys
pics = [[open(f, "rb").read() for f in sorted(glob.glob(d + "/img_*.ppm"))] for d in sys.argv[1:3]]
if not all(pics) or len(set(pics[0][-1])) < 6: sys.exit("FAIL none: no picture")
if pics[0][-1] != pics[1][-1]: sys.exit("FAIL none: the machines end at different pictures")
first = [next(i for i in range(len(p)) if all(q == p[-1] for q in p[i:])) for p in pics]
print("PASS none: the same screen, with the driver at %.1f s, without at %.1f s (pictures every 0.2 s)" % tuple((i + 1) * 0.2 for i in first))
P
}
for t; do case $t in
  k13-h32) tools hdf "rm -f h32.hdf; rdbtool h32.hdf create chs=51,32,63 + init rdb_cyls=2 + add size=100% name=DH0 dostype=DOS0 bootable=True && xdftool h32.hdf open part=0 + format boot ofs"; one k13-h32 kick13.rom boot D h32;;
  none)    none;;
  k13)     one k13 kick13.rom "boot one one-2 two" 12D k34-49;;
  k204)    one k204 kick204.rom "boot one one-2 two" 12D k37-499;;
  k13-gap) one k13-gap kick13.rom "boot two" 2D k34-49;;
  k205)    one k205 kick205.rom "boot one one-2" 1 k34-49;;
  *) echo "no case $t"; bad=1;;
esac; done
exit $bad
