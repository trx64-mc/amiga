#!/bin/sh
# T316 Q2: the A500's frame writer on NTSC frames: the rows every NTSC frame writes (tb_fbntsc.sv). PASS when errors=0.
set -e
here=$(cd "$(dirname "$0")" && pwd)
root=$(sh "$here/stage.sh" amiga)
out=$here/build/fbntsc
mkdir -p "$out"
cd "$out"
iverilog -g2012 -o tb_fbntsc.vvp "$here/tb_fbntsc.sv" "$root/cores/amiga/rtl/trx/amiga_fb.v" > build.log 2>&1 || { head -30 build.log; echo FAIL build; exit 1; }
vvp -n tb_fbntsc.vvp | tee run.log
grep -q 'PASS tb_fbntsc errors=0' run.log
