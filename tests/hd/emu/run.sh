#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# T370: a real Kickstart 1.3 and 2.04 with lide.rom at $F00000 and three images of "Create blank HDF" on the cores' two IDE ports, by themselves in an emulator (the image hd-emu): run.sh WORK
#   WORK/kick13.rom, WORK/kick204.rom   a person's own files, in no repository
#   WORK/hdf/                           what test_newhdf.cc writes with NEWHDF_OUT (k34-*.hdf the old file system, 500MB.hdf the fast one)
# Each start: HD0 boots, hdtest writes a file on every volume and reads it back; the host then reads the files out of the images.
set -e
here=$(cd "$(dirname "$0")" && pwd); root=$(cd "$here/../../.." && pwd)
W=$(cd "$1" && pwd); mkdir -p "$W/home"; bad=0
gcc=$(sed -n 's/^IMAGE = "\(.*\)"/\1/p' "$root/tools/lide_rom.py")
cp "$here/hdtest.c" "$W/"; python3 -I -c 'import sys; b = open(sys.argv[1], "rb").read(); open(sys.argv[2], "wb").write(b + bytes(524288 - len(b)))' "$root/vendor/lide/bin/lide.rom" "$W/f0.rom"
truncate -s $((1015 * 516096)) "$W/hdf/500MB.hdf"      # the test writes the blocks only
U="--user $(id -u):$(id -g)"
# shellcheck disable=SC2086
docker run --rm $U -v "$W:/w" -w /w "$gcc" m68k-amigaos-gcc -m68000 -Os -fomit-frame-pointer -fno-toplevel-reorder -nostdlib -o hdtest hdtest.c
echo hdtest > "$W/startup"
tools() { docker run --rm $U -v "$W:/w" -w /w -e HOME=/w/home hd-emu sh -c "$1"; }      # shellcheck disable=SC2086
one() {   # name, Kickstart, the image that boots, model
  echo "== $1"
  cp --sparse=always "$W/$3" "$W/h0.hdf"; cp --sparse=always "$W/hdf/k34-99.hdf" "$W/h1.hdf"; cp --sparse=always "$W/hdf/k33-9.hdf" "$W/h2.hdf"
  tools "xdftool h0.hdf open part=0 + relabel boot + makedir s + write startup s/startup-sequence + write hdtest hdtest && xdftool h1.hdf open part=0 + relabel one && xdftool h1.hdf open part=1 + relabel one-2 && xdftool h2.hdf open part=0 + relabel two"
  c=hd$$; docker run -d --rm --init --name $c $U -v "$W:/w" -e HOME=/w/home -e HD_CORE=1 -e SDL_AUDIODRIVER=dummy -e DISPLAY=:1 -e XDG_RUNTIME_DIR=/tmp hd-emu sh -c "Xvfb :1 -screen 0 960x720x24 >/dev/null 2>&1 & sleep 1; exec nice -n 10 ./fs-uae --fullscreen=0 \
    --window-width=960 --window-height=720 --amiga_model=$4 --kickstart_file=/w/$2 --kickstart_ext_file=/w/f0.rom --slow_memory=512 --base_dir=/w/home --floppy_drive_volume=0 --hard_drive_0=/w/h0.hdf --hard_drive_0_controller=ide0 \
    --hard_drive_1=/w/h1.hdf --hard_drive_1_controller=ide1 --hard_drive_2=/w/h2.hdf --hard_drive_2_controller=ide2 --hard_drive_0_type=rdb --hard_drive_1_type=rdb --hard_drive_2_type=rdb --stdout > /w/$1.log 2>&1" > /dev/null
  sleep "${WAIT:-100}"; docker exec $c import -display :1 -window root "/w/$1.png" || true; docker stop -t 5 $c > /dev/null 2>&1 || true; sleep 2
  rm -f "$W/result" "$W"/t?.bin
  tools "xdftool h0.hdf open part=0 + read result result; xdftool h0.hdf open part=0 + read t.bin t0.bin; xdftool h1.hdf open part=0 + read t.bin t1.bin; xdftool h1.hdf open part=1 + read t.bin t2.bin; xdftool h2.hdf open part=0 + read t.bin t3.bin" || true
  cat "$W/result" 2>/dev/null || { echo "FAIL $1: no result: the machine did not boot from HD0"; bad=1; return; }
  [ "$(grep -c PASS "$W/result")" = 4 ] && grep -q '^end' "$W/result" || { echo "FAIL $1"; bad=1; }
  python3 -I -c 'import sys; w = bytes((i * 7 + (i >> 8)) & 255 for i in range(60000)); sys.exit(any(open(f, "rb").read() != w for f in sys.argv[1:]))' "$W"/t0.bin "$W"/t1.bin "$W"/t2.bin "$W"/t3.bin && echo "PASS $1: the host reads the four files" || { echo "FAIL $1: the files in the images"; bad=1; }
}
one k13-old kick13.rom hdf/k34-49.hdf A500
one k204-old kick204.rom hdf/k34-49.hdf A500+
one k204-new kick204.rom hdf/500MB.hdf A500+
exit $bad
