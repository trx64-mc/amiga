#!/bin/sh
# T259 D30 S15 / discussion 172: amiga_fb weaves an interlaced screen's two fields into one buffer (tb_fbweave.sv). PASS when errors=0.
set -e
here=$(cd "$(dirname "$0")" && pwd)
root=$(sh "$here/stage.sh" amiga)
out=$here/build/fbweave
mkdir -p "$out"
cd "$out"
iverilog -g2012 -o tb_fbweave.vvp "$here/tb_fbweave.sv" "$root/cores/amiga/rtl/trx/amiga_fb.v" > build.log 2>&1 || { head -30 build.log; echo FAIL build; exit 1; }
vvp -n tb_fbweave.vvp | tee run.log
grep -q 'PASS tb_fbweave errors=0' run.log
