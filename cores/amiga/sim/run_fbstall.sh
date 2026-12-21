#!/bin/sh
# Frame writer under a stalling DDR2 (tb_fbstall.sv): the A500's amiga_fb.v and the A1200's. PASS when no line is lost within the queue's depth and every real loss is counted.
# No negative control (CLAUDE.md: mutants only for flash and persistence operations).
set -e
here=$(cd "$(dirname "$0")" && pwd)
root=$(sh "$here/stage.sh" amiga)
out=$here/build/fbstall
mkdir -p "$out"
cd "$out"
for c in a500 a1200; do
    if [ $c = a1200 ]; then def=-DA1200; src=$here/../../amiga1200/rtl/amiga_fb.v; else def=; src=$root/cores/amiga/rtl/trx/amiga_fb.v; fi
    iverilog -g2012 $def -o $c.vvp "$here/tb_fbstall.sv" "$src" > $c.build 2>&1 || { head -20 $c.build; echo FAIL build $c; exit 1; }
    vvp -n $c.vvp | grep -v finish | tee $c.run
    grep -q 'PASS tb_fbstall errors=0' $c.run || { echo FAIL tb_fbstall $c; exit 1; }
done
echo "PASS tb_fbstall errors=0"
