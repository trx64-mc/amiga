#!/bin/sh
# T270 S10-S12, S17 (D6-D8, D11: motion-adaptive weave, motion = the sprite): tb_madi.sv drives the real amiga_fb of the A500 and of the A1200 with an interlaced stream of known pixels (a still background; a sprite
# (the input spr) of 16 x 8 pixels at a new x in every field, standing still, gone; one-pixel text in one field only; a moving drag outline) and compares the buffer after every pair of fields with a model written from the spec.
# Each copy runs twice: lines longer than the window, and lines that end 3 pixels inside it (-DSHORT, the board's Minimig case).
# PASS when both copies print PASS tb_madi errors=0. No negative control (CLAUDE.md: mutants only for flash and persistence operations).
set -e
here=$(cd "$(dirname "$0")" && pwd)
root=$(sh "$here/stage.sh" amiga)
out=$here/build/madi
mkdir -p "$out"
cd "$out"
for v in long short; do
for c in a1200 a500; do
    if [ $c = a1200 ]; then def=-DA1200; src=$here/../../amiga1200/rtl/amiga_fb.v; else def=; src=$root/cores/amiga/rtl/trx/amiga_fb.v; fi
    [ $v = short ] && def="$def -DSHORT"
    c=${c}_$v
    iverilog -g2012 $def -o $c.vvp "$here/tb_madi.sv" "$src" > $c.build 2>&1 || { head -20 $c.build; echo FAIL build $c; exit 1; }
    vvp -n $c.vvp | grep -v finish | tee $c.run
    grep -q 'PASS tb_madi errors=0' $c.run || { echo FAIL tb_madi $c; exit 1; }
done
done
echo "PASS tb_madi errors=0 (a1200 and a500, line longer than the window and line 3 pixels short)"
