#!/bin/sh
# The cache fuzz (T85, cores/amiga/sim/run_fuzz_suite.sh) for the A1200's own amiga_mem (cores/amiga1200/rtl), over several DDR2 timings and loads. Must print PASS.
set -e
here=$(cd "$(dirname "$0")" && pwd)
root=$(sh "$here/../stage.sh" amiga1200)
out=$here/build
mkdir -p "$out"
src=$root/cores/amiga1200/rtl/amiga_mem.v
# MIGLAT MIGMISS MIGSTALL SEED IDLEP P2P WRP POOL
one() {
  o=$out/$1_$2_$3_$4; mkdir -p "$o"; cd "$o"
  nice -n 15 verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style -Wno-WIDTH -Wno-BLKANDNBLK -O3 -CFLAGS -O2 -DINFER_DPRAM \
    -GMIGLAT=$1 -GMIGMISS=$2 -GMIGSTALL=$3 -GSEED=$4 -GIDLEP=$5 -GP2P=$6 -GWRP=$7 -GPOOL=$8 -GNCYC=${NCYC:-1000000} -j 2 --top-module tb_memfuzz -o tb_memfuzz \
    "$here/tb_memfuzz.sv" $here/../models/mig_ui_model.v $root/cores/amiga1200/rtl/trx/amiga_trx_afifo.v $root/cores/amiga1200/rtl/trx/amiga_ce.v "$src" > build.log 2>&1 || { tail -30 build.log; return 1; }
  ./obj_dir/tb_memfuzz > run.log
  grep -E "^fuzz:|^held" run.log || true          # a stuck run prints neither
  grep -q "^PASS tb_fuzz" run.log && ! grep -qE "MISMATCH|STUCK" run.log || { grep -E "MISMATCH|STUCK" run.log | head -5; echo "FAIL amiga1200_memfuzz $*"; return 1; }
}
pids=
for cfg in "8 0 0 11 30 3 25 16384" "4 0 0 12 10 40 40 16384" "12 4 3 13 0 20 25 12288" "40 20 30 15 5 60 50 65536"; do
  one $cfg & pids="$pids $!"
done
rc=0; for p in $pids; do wait $p || rc=1; done
[ $rc = 0 ] || exit 1
echo "PASS amiga1200_memfuzz"
