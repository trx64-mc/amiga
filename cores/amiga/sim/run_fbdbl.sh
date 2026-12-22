#!/bin/sh
# T344: the doubled modes (DBLPAL, DBLNTSC) in the frame writers of both cores, behind the real beam counter (tb_fbdbl.sv). PASS when both print PASS tb_fbdbl.
set -e
here=$(cd "$(dirname "$0")" && pwd)
c5=$here/../rtl a12=$here/../../amiga1200/rtl
cmp "$c5/trx/amiga_dbl.v" "$a12/amiga_dbl.v" || { echo "FAIL amiga_dbl.v differs between the cores"; exit 1; }
mkdir -p "$here/build/fbdbl"
cd "$here/build/fbdbl"
for c in amiga a1200; do
    if [ $c = a1200 ]; then src="-DA1200 $a12/amiga_fb.v $a12/amiga_dbl.v $a12/src/minimig-aga/agnus_beamcounter.v"; else src="$c5/trx/amiga_fb.v $c5/trx/amiga_dbl.v $c5/src/minimig-aga/agnus_beamcounter.v"; fi
    verilator --binary --timing -O3 -Wno-fatal -Wno-lint --top-module tb_fbdbl --Mdir $c.obj -o tb $(printf '%s\n' $src | grep -v '^-DA1200') $( [ $c = a1200 ] && echo -DA1200 ) "$here/tb_fbdbl.sv" > $c.build.log 2>&1 || { tail -30 $c.build.log; echo "FAIL build $c"; exit 1; }
    ./$c.obj/tb > $c.log 2>&1 &
done
wait
for c in amiga a1200; do sed "s/^/$c| /" $c.log; grep -q 'PASS tb_fbdbl errors=0' $c.log || { echo "FAIL $c"; exit 1; }; done
echo "PASS amiga_fbdbl (both frame writers)"
