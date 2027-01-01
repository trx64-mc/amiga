#!/bin/sh
# T409: the 68000 path's memory port of the Amiga 500 (tb_cpuport.sv, Verilator; no ROM image): one access per bus cycle.
#   run_cpuport.sh [s1|s2|s3|all]    s1: the shared folder's bell; s2: one request per cycle; s3: no wrong word in the fast RAM under DMA
#   CPU_WRAPPER=<file>   bench another cpu_wrapper.v (the one before the repair fails s1, s2 and s3:
#                        git show v0.11.0:cores/amiga/rtl/src/minimig-aga/cpu_wrapper.v > old.v ; CPU_WRAPPER=old.v sh run_cpuport.sh)
#   JOBS=<n>             how many runs (and compile jobs) at the same time (default 2)
# s3 is decided by f586 (random reads by a program in fast RAM beside 4 bitplanes, 2 and 4 MB): the old file gives wrong words there. The
# blitter pattern s3r4 is a second one, which the old file passes too.
set -e
here=$(cd "$(dirname "$0")" && pwd)
what=${1:-all}
case "$what" in s1|s2|s3|all) ;; *) echo "usage: run_cpuport.sh [s1|s2|s3|all]"; exit 2 ;; esac
jobs=${JOBS:-2}
cw=${CPU_WRAPPER:-$here/../rtl/src/minimig-aga/cpu_wrapper.v}
[ -f "$cw" ] || { echo "run_cpuport: no file $cw"; exit 2; }
cw=$(cd "$(dirname "$cw")" && pwd)/$(basename "$cw")
root=$(sh "$here/stage.sh" amiga)
m=$root/cores/amiga/rtl/src
t=$root/cores/amiga/rtl/trx
out=$here/build/cpuport${CPU_WRAPPER:+-other}
rm -rf "$out"; mkdir -p "$out"
cp "$root/host/microrom.mem" "$root/host/nanorom.mem" "$out/"
for f in fx68k fx68kAlu uaddrPla; do sed -e 's/unique case/case/g' "$m/fx68k/$f.sv" > "$out/$f.sv"; done
cp "$cw" "$out/cpu_wrapper.v"
start=$(date +%s)
cd "$out"
nice -n 15 verilator --binary --timing -O3 -CFLAGS -O2 -Wno-fatal -Wno-lint -Wno-style -Wno-WIDTH -Wno-CASEINCOMPLETE -Wno-BLKANDNBLK \
  -DINFER_DPRAM -j "$jobs" --top-module tb_cpuport -o tb_cpuport \
  "$here/tb_cpuport.sv" "$here/models/mig_ui_model.v" "$t/amiga_trx_afifo.v" "$t/trx_tdp16.v" "$t/amiga_ce.v" "$t/amiga_mem.v" "$t/amiga_share.v" "$t/amiga_rtc.v" \
  "$m/nanomig.v" cpu_wrapper.v $(ls "$m"/minimig-aga/*.v | grep -v -e /paula_floppy.v -e /paula_floppy_fifo.v -e /cpu_wrapper.v) \
  "$root/cores/amiga/rtl/a500/paula_floppy.v" "$root/cores/amiga/rtl/a500/paula_floppy_fifo.v" fx68k.sv fx68kAlu.sv uaddrPla.sv > build.log 2>&1 || { tail -40 build.log; echo "FAIL amiga_cpuport: build"; exit 1; }
echo "build: $(($(date +%s) - start)) s"

# one run: <name> <program of gen_testrom.py> <mode of the bench> <fast RAM config> <frames>
run() {
  mkdir -p "$out/$1"
  cp "$out/microrom.mem" "$out/nanorom.mem" "$out/$1/"
  python3 "$here/gen_testrom.py" "$out/$1/rom.hex" "$2" > /dev/null
  s=$(date +%s)
  (cd "$out/$1" && nice -n 15 "$out/obj_dir/tb_cpuport" +mode="$3" +fc="$4" +frames="$5" > run.log 2>&1) || true
  echo "$1: $(($(date +%s) - s)) s"
}
runs=""
case "$what" in s1|all) runs="$runs s1:share:share:1:30" ;; esac
case "$what" in s2|all) runs="$runs s2:onereq:onereq:1:30" ;; esac
case "$what" in s3|all) runs="$runs s3-f586-2MB:f586:words:1:40 s3-f586-4MB:f586:words:2:40 s3-blitter-4MB:s3r4:words:2:20" ;; esac
n=0; pids=""
for r in $runs; do
  IFS=:; set -- $r; unset IFS
  run "$@" & pids="$pids $!"
  n=$((n + 1))
  if [ "$n" -ge "$jobs" ]; then wait $pids; n=0; pids=""; fi
done
wait

fail=0
for r in $runs; do
  name=${r%%:*}
  grep -E "^(onereq|lost|bad) " "$out/$name/run.log" || true
  line=$(grep -E "^(PASS|FAIL) tb_cpuport" "$out/$name/run.log") || line="FAIL tb_cpuport: no verdict, see $out/$name/run.log"
  echo "$name: $line"
  case "$line" in PASS*) ;; *) fail=1 ;; esac
done
if [ "$fail" = 0 ]; then echo "PASS amiga_cpuport ($what)"; else echo "FAIL amiga_cpuport ($what)"; exit 1; fi
