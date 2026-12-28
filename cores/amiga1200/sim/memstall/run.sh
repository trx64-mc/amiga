#!/bin/sh
# How long the A1200's amiga_mem holds the machine under the load of a 256 colour AGA screen with blits and fast RAM accesses (tb_memstall.sv), and what the CPU's
# fast RAM port still gets. Must print PASS. Measured: held 17.3 percent (19.0 before T381), 85 fast RAM accesses per 1000 clocks (82), longest wait 67 clocks (73).
# With two lines that throw each other out of the cache in every cycle (SAME=1) only the longest wait is checked: 77 clocks (82), 19 accesses per 1000 clocks (17).
# The CPU's accesses start at random clocks here; where the 68020 starts them, and with the real controller, is cores/amiga/sim/stall.
set -e
here=$(cd "$(dirname "$0")" && pwd)
root=$(sh "$here/../stage.sh" amiga1200)
src=$root/cores/amiga1200/rtl/amiga_mem.v
for same in 0 1; do
  out=$here/build/same$same; mkdir -p "$out"; cd "$out"
  nice -n 15 verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style -Wno-WIDTH -Wno-BLKANDNBLK -O3 -CFLAGS -O2 -DINFER_DPRAM -GSAME=$same -j 2 --top-module tb_memstall -o tb_memstall \
    "$here/tb_memstall.sv" $here/../models/mig_ui_model.v $root/cores/amiga1200/rtl/trx/amiga_trx_afifo.v $root/cores/amiga1200/rtl/trx/amiga_ce.v "$src" > build.log 2>&1 || { tail -30 build.log; exit 1; }
  ./obj_dir/tb_memstall > run.log
  grep "^held" run.log
  awk -v same=$same '/^held/ { n = 1; for (i = 1; i < NF; i++) { if ($i == "RAM") ram = $(i + 1); if ($i == "wait") wait = $(i + 1) }
    if (!same && $2 + 0 > 18.0) bad = bad " held"; if (!same && ram + 0 < 75) bad = bad " fast-RAM-rate"; if (wait + 0 > 150) bad = bad " fast-RAM-wait" }
    END { if (!n || bad != "") { print "FAIL amiga1200_memstall same=" same ":" bad; exit 1 } }' run.log
done
echo "PASS amiga1200_memstall"
