#!/bin/sh
# The frame writer amiga_fb.v of both cores (T364): against the one of 0.8.0 in every mode (fb/tb_fbref.sv), and in its loop with the registers, the application's flip and a slow DDR2 (fb/tb_fb.sv).
# run_fb.sh [all | ref | loop]; JOBS runs at a time. PASS when every run passes.
set -e
here=$(cd "$(dirname "$0")" && pwd)
what=${1:-all}
out=$here/build/fb; mkdir -p "$out"; cd "$out"
c5=$here/../rtl/trx a12=$here/../../amiga1200/rtl
for f in amiga_fb.v amiga_eport.v; do cmp "$c5/$f" "$a12/$f" || { [ $f = amiga_eport.v ] || { echo "FAIL $f differs between the cores"; exit 1; }; }; done
build() { # name, bench, sources
    n=$1 tb=$2; shift 2
    verilator --binary --timing -O3 -CFLAGS -O2 -Wno-fatal -Wno-lint -Wno-style --top-module $tb --Mdir $n.obj -o tb "$here/fb/$tb.sv" "$@" > $n.build.log 2>&1 || { tail -30 $n.build.log; echo "FAIL build $n"; exit 1; }
}
rm -f ./*.run list
if [ "$what" != loop ]; then
    build ref5 tb_fbref "$c5/amiga_fb.v" "$here/fb/ref_a500_0.8.0.v" & build ref12 tb_fbref -DA1200 "$a12/amiga_fb.v" "$here/fb/ref_a1200_0.8.0.v" & wait
    for c in ref5 ref12; do
        for m in 0 1 4 5; do echo "$c +mode=$m" >> list; done
        for m in 2 3; do for f in 0 1; do for x in 0 1; do echo "$c +mode=$m +f1=$f +fix=$x" >> list; done; done; echo "$c +mode=$m +wv=0" >> list; done
    done
    for m in 0 1 3; do for k in 1 2; do echo "ref12 +mode=$m +crop=$k" >> list; done; done
fi
if [ "$what" != ref ]; then
    build loop5 tb_fb "$c5/amiga_fb.v" "$c5/amiga_eport.v" "$c5/amiga_regs.v" & build loop12 tb_fb -DA1200 "$a12/amiga_fb.v" "$a12/amiga_eport.v" "$a12/amiga_regs.v" & wait
    for c in loop5 loop12; do for p in 0 1 2 3; do for s in 1 2; do echo "$c +profile=$p +seed=$s +hz=$([ $s = 1 ] && echo 50 || echo 60) +segs=${SEGS:-60}" >> list; done; done; done
fi
sort -r list | xargs -P "${JOBS:-6}" -I{} sh -c 'set -- {}; n=$1; shift; s=$(echo "$*" | sed -n "s/.*seed=\([0-9]*\).*/\1/p"); k=$(echo "$n $*" | tr " +=" "___"); timeout 3000 ./$n.obj/tb +verilator+seed+$((${s:-1} + 10)) "$@" > "$k.run" 2>&1; echo "$?" >> "$k.run"'
grep -h '^PASS\|^FAIL' ./*.run | sort
bad=0; for f in ./*.run; do grep -q '^PASS tb_' "$f" || { echo "RED $f"; head -14 "$f"; bad=1; }; done
[ $bad = 0 ] && echo "PASS amiga_fb ($(wc -l < list) runs)"
