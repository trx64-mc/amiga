#!/bin/sh
# T259 D30 S15 (discussion 172): the A1200's amiga_fb weaves the two interlace fields into one buffer (tb_fbweave.v: the real rtl/amiga_fb.v on a synthetic stream).
set -e
here=$(cd "$(dirname "$0")" && pwd)
root=$(sh "$here/../stage.sh" amiga1200)
out=$here/build; mkdir -p "$out"
iverilog -g2012 -o "$out/tb_fbweave" -s tb "$here/tb_fbweave.v" "$root/cores/amiga1200/rtl/amiga_fb.v"
vvp -n "$out/tb_fbweave" | grep -v finish | tee "$out/fbweave.log"
grep -q '^PASS tb_fbweave' "$out/fbweave.log"
echo "PASS amiga1200_fbweave (interlace fields woven into one buffer, a doubled frame unchanged)"
