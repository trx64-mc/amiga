#!/bin/sh
# av_rgb's fetch requests and raster (tb_avrgb_rq.v) with a core's register set, for the core's av_rgb.v (the stage's host/av_rgb.v). iverilog, niced.
# Taken from MultiCore's host/sim/avrgb/ (PROVENANCE.md), the paths adapted to the stage of tools/build_core.sh.
#   STAGE=<stage root> AVRGB=<av_rgb.v> ARGS="+w=720 +h=540 +stride=1440 +fmt=1 +front=01D00000 +bstride=100000 +nbuf=3 +mhz=49920" CASES="1:0" CORE=amiga sh run_rq.sh
# STAGE the core's stage (build/<id>/stage); OUT the work folder (default build/ here; two runs at once need two); AVRGB the file under test (default $STAGE/host/av_rgb.v);
# PORT, AW, FMT2 the parameters the core's hdmi_out.v gives it (default 1, 7 and 0: the A1200 AW=8 FMT2=1);
# ARGS the plusargs of the bench (+w +h +stride +fmt +front +bstride +nbuf +mhz +menu); CASES = "std:vmode[:col]" (std 0 follow pix_y / 1 = 50 Hz / 2 = 60 Hz;
# vmode 0 PAL, 1 NTSC, 2 PAL-60, 3 NTSC-50; col 0 Auto (default) / 1 NTSC / 2 PAL, av_port's standard is checked on every line); CORE = the core's id: its
# core.toml and its folder in the stage must then name none of av_retime / av_xclk / av_guard, and have no *_avout.v (the machine's raster path is gone, not left unused).
set -e
here=$(cd "$(dirname "$0")" && pwd)
D=${STAGE:?STAGE=<stage root>}/host
out=${OUT:-$here/build}
mkdir -p "$out"
dut=${AVRGB:-$D/av_rgb.v}
case "$dut" in /*) ;; *) dut=$STAGE/$dut ;; esac
nice -n 15 iverilog -g2012 -Ptb.PORT=${PORT:-1} -Ptb.AW=${AW:-7} -Ptb.FMT2=${FMT2:-0} -o "$out/tb_avrgb_rq.vvp" -s tb "$here/tb_avrgb_rq.v" "$dut" "$STAGE/cores/common/av_port.v"
rc=0
for c in ${CASES:-1:0 2:0 0:0 2:1 0:3 1:0:1 1:0:2 2:1:1 2:1:2 0:3:2}; do
  std=${c%%:*}; rest=${c#*:}; vm=${rest%%:*}; col=0; case "$rest" in *:*) col=${rest#*:};; esac; {
    nice -n 15 vvp -n "$out/tb_avrgb_rq.vvp" +std=$std +vm=$vm +col=$col ${ARGS:-} | grep -v finish | tee "$out/rq_$std$vm$col.log"
    grep -q '^PASS' "$out/rq_$std$vm$col.log" || rc=1
  }
done
if [ -n "${CORE:-}" ]; then
  c=$here/../../../../$CORE
  if ls "$STAGE/cores/$CORE"/rtl/*_avout.v >/dev/null 2>&1 || grep -nE 'av_retime|av_xclk|av_guard|_avout' "$c/core.toml" | grep -v '^[0-9]*: *#'; then
    echo "FAIL $CORE: the machine's raster path is still there"; rc=1
  fi
fi
[ $rc = 0 ] && echo "PASS run_rq" || { echo "FAIL run_rq"; exit 1; }
