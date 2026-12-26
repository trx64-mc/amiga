#!/bin/sh
# T370: the IDE engine under the commands of lide.device (tb_ide.sv), both cores. OLD=<a nanomig.v> runs it with that file: the one before T370 fails at the first READ SECTORS (20) of two sectors, the one of f56bd5e at the image of 32 heads.
set -e
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
for id in amiga amiga1200; do
  out=$here/build/ide_$id; mkdir -p "$out"
  if [ $id = amiga ]; then n=$root/cores/amiga/rtl/src/nanomig.v; else n=$root/cores/amiga1200/rtl/nanomig.v; fi
  python3 -I - "${OLD:-$n}" "$out/ide_engine.vh" <<'P'
import sys
t = open(sys.argv[1]).read()
a = t.index("// In a real minimig much of the IDE specific stuff")
open(sys.argv[2], "w").write(t[a:t.index("`else // !`ifndef DISABLE_IDE", a)])
P
  m=$root/cores/$id/rtl/src/minimig-aga
  (cd "$out" && nice -n 15 verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style -Wno-WIDTH -Wno-CASEINCOMPLETE -Wno-BLKANDNBLK -DINFER_DPRAM -O3 -j 2 --top-module tb_ide -o tb_ide -I"$out" \
    "$here/tb_ide.sv" "$m/gayle.v" "$m/ide.v" "$root/cores/amiga/rtl/trx/trx_tdp16.v" > build.log 2>&1 || { grep -E "%Error" -A4 build.log | head -40; exit 1; })
  "$out/obj_dir/tb_ide" > "$out/run.log"; grep -E "FAIL|PASS|identify" "$out/run.log" | head -40; grep -q "^PASS" "$out/run.log"
done
