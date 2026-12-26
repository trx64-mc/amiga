#!/bin/sh
# PASS when errors=0
set -e
here=$(cd "$(dirname "$0")" && pwd)
root=$(sh "$here/stage.sh" amiga)
out=$here/build/rawkey
mkdir -p "$out"
cd "$out"
src=$root/cores/amiga/rtl/trx/amiga_input.v
iverilog -g2012 -o tb.vvp "$here/tb_rawkey.v" $src > build.log 2>&1 || { head -30 build.log; echo FAIL build; exit 1; }
vvp -n tb.vvp | tee run.log
grep -q 'PASS tb_rawkey errors=0' run.log
