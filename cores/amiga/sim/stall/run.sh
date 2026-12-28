#!/bin/sh
# How long the DDR2 holds the machine under the load of a scrolling game (tb_stall.sv, gen_game.py), and by what cause.
#   run.sh amiga1200|amiga [key=value ...]   the keys of gen_game.py
# FASTCFG (2: 4 MB, 0: none), FRAMES, PIC, LIMIT (held per 1000 clocks; default 80), MEM = another amiga_mem.v
set -e
here=$(cd "$(dirname "$0")" && pwd)
core=${1:-amiga1200}; shift || true
root=$(sh "$here/../stage.sh" $core)
H=$root/host
m=$root/cores/amiga/rtl/src; t=$root/cores/amiga/rtl/trx
out=$here/build/$core${TAG:+_$TAG}
mkdir -p "$out"; cd "$out"
awk '/^module ddr2_(lean|rdlane)/ { p = 1 } p { print } /^endmodule/ { p = 0 }' $H/ddr2_lean.v > lean.v
if [ $core = amiga1200 ]; then
  a=$root/cores/amiga1200/rtl; m=$a/src; t=$a/trx
  python3 "$here/gen_game.py" rom.hex aga "$@"
  perl -pe 's/^module TG68KdotC_Kernel\b/module TG68KdotC_Kernel_core/' "$here/../../../amiga1200/sim/tg68k/TG68KdotC_Kernel.v" > tg68k_kernel.v
  src="-DENABLE_TG68K tg68k_kernel.v $(ls $a/*.v $t/*.v $m/minimig-aga/*.v | grep -v /amiga_mem.v)"
  mem=${MEM:-$a/amiga_mem.v}
else
  cp $H/microrom.mem $H/nanorom.mem .
  for f in fx68k fx68kAlu uaddrPla; do sed -e 's/unique case/case/g' $m/fx68k/$f.sv > $f.sv; done
  python3 "$here/gen_game.py" rom.hex ocs "$@"
  src="fx68k.sv fx68kAlu.sv uaddrPla.sv $m/nanomig.v $(ls $t/*.v $root/cores/amiga/rtl/a500/*.v $m/minimig-aga/*.v | grep -v -e /minimig-aga/paula_floppy -e /amiga_mem.v)"
  mem=${MEM:-$t/amiga_mem.v}
fi
nice -n 15 verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style -Wno-WIDTH -Wno-CASEINCOMPLETE -Wno-BLKANDNBLK -Wno-PROCASSINIT -Wno-MULTIDRIVEN -O3 -CFLAGS -O2 -DINFER_DPRAM \
  -GA1200=$([ $core = amiga1200 ] && echo 1 || echo 0) -GFASTCFG=${FASTCFG:-2} -GFRAMES=${FRAMES:-3} -GPIC=${PIC:-1} -GLIMIT=${LIMIT:-80} -j 2 --top-module tb_stall -o tb_stall \
  -I"$here" "$here/tb_stall.sv" "$here/ddr2_phy_ui.v" lean.v $H/ddr2_port.v $H/pix_layer.v $H/av_rgb.v $src "$mem" > build.log 2>&1 || { grep -E "%Error" -A4 build.log | head -40; exit 1; }
nice -n 15 ./obj_dir/tb_stall $RUNARGS | grep --line-buffered -v finish | tee run.log
grep -q '^PASS tb_stall' run.log
