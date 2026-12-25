#!/bin/sh
# The bottom fill of the frame writers (tb_fbblack.sv): a screen with fewer lines than the one before leaves no old line below, in the normal 15 kHz modes (no interlace, woven
# pairs, empty frames, back to back), in the A500's amiga_fb.v and the A1200's. PASS when both print PASS tb_fbblack.
set -e
here=$(cd "$(dirname "$0")" && pwd)
out=$here/build/fbblack
mkdir -p "$out"
cd "$out"
for c in a500 a1200; do
    if [ $c = a1200 ]; then def=-DA1200; src=$here/../../amiga1200/rtl/amiga_fb.v; else def=; src=$here/../rtl/trx/amiga_fb.v; fi
    iverilog -g2012 $def -o $c.vvp "$here/tb_fbblack.sv" "$src" > $c.build 2>&1 || { head -20 $c.build; echo FAIL build $c; exit 1; }
    vvp -n $c.vvp | grep -v finish | tee $c.run
    grep -q 'PASS tb_fbblack errors=0' $c.run || { echo FAIL tb_fbblack $c; exit 1; }
done
echo "PASS tb_fbblack errors=0 (a500 and a1200)"
