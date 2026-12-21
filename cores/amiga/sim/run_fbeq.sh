#!/bin/sh
# T270 S13: the frame writers (A500 and A1200 copy) write the same (address, data) stream for a non-interlaced screen as before D6-D10 (tb_fbeq.sv): the file as it was at the base
# (fbeq_base/<core>_amiga_fb.v: MultiCore's files at 3cf10b2d7, the commit before the motion-adaptive weave, kept here as plain files) is built beside the file of this core,
# module renamed amiga_fb_old, one stimulus into both. PASS when both copies print PASS tb_fbeq.
set -e
here=$(cd "$(dirname "$0")" && pwd)
out=$here/build/fbeq
mkdir -p "$out"
cd "$out"
for c in a500 a1200; do
    if [ $c = a1200 ]; then def=-DA1200; f=$here/../../amiga1200/rtl/amiga_fb.v; else def=; f=$here/../rtl/trx/amiga_fb.v; fi
    sed 's/^module amiga_fb /module amiga_fb_old /' "$here/fbeq_base/${c}_amiga_fb.v" > $c.old.v
    iverilog -g2012 $def -o $c.vvp "$here/tb_fbeq.sv" "$f" $c.old.v > $c.build 2>&1 || { head -20 $c.build; echo FAIL build $c; exit 1; }
    vvp -n $c.vvp | grep -v finish | tee $c.run
    grep -q '^PASS tb_fbeq' $c.run || { echo FAIL tb_fbeq $c; exit 1; }
done
echo "PASS tb_fbeq errors=0 (a500 and a1200)"
