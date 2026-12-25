#!/bin/sh
# The hand-over at the end of a frame with the board's clocks (tb_fbedge.sv), both cores' frame writers. PASS when both print PASS tb_fbedge.
set -e
here=$(cd "$(dirname "$0")" && pwd)
out=$here/build/fbedge
mkdir -p "$out"
cd "$out"
rc=0
for c in a500 a1200; do
    if [ $c = a1200 ]; then def=-DA1200; src=$here/../../amiga1200/rtl/amiga_fb.v; else def=; src=$here/../rtl/trx/amiga_fb.v; fi
    iverilog -g2012 $def -o $c.vvp "$here/tb_fbedge.sv" "$src" > $c.build 2>&1 || { head -20 $c.build; echo FAIL build $c; exit 1; }
    vvp -n $c.vvp | grep -v finish | tee $c.run
    grep -q 'PASS tb_fbedge' $c.run || rc=1
done
exit $rc
