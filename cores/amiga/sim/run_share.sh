#!/bin/sh
# T362: the shared folder's window (amiga_share.v) of the A500 and of the A1200 against tb_share.v (iverilog). run_share.sh [a500|a1200|all]
set -e
which=${1:-all}
case "$which" in a500|a1200|all) ;; *) echo "usage: run_share.sh [a500|a1200|all]"; exit 2 ;; esac
here=$(cd "$(dirname "$0")" && pwd)
out=$here/build/share; mkdir -p "$out"
if [ "$which" != a1200 ]; then
  root=$(sh "$here/stage.sh" amiga)
  iverilog -g2012 -o "$out/a500" "$here/tb_share.v" "$root/cores/amiga/rtl/trx/amiga_share.v" && vvp -n "$out/a500" | tee "$out/a500.log"
  grep -q '^PASS tb_share' "$out/a500.log"
fi
if [ "$which" != a500 ]; then
  root12=$(sh "$here/../../amiga1200/sim/stage.sh" amiga1200)
  iverilog -g2012 -o "$out/a1200" "$here/tb_share.v" "$root12/cores/amiga1200/rtl/amiga_share.v" && vvp -n "$out/a1200" | tee "$out/a1200.log"
  grep -q '^PASS tb_share' "$out/a1200.log"
fi
echo "PASS amiga_share ($which)"
