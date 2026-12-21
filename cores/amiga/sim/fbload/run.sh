#!/bin/sh
# The A500 frame writer under the board's real DDR2 load (tb_fbload.sv): lost lines, HDMI underruns, A/V late lines, DDR2 command mix.
#   run.sh [LOAD 0..4] [AV 0|1] [LINES] [FAIL_ON_LOSS 0|1]
# FB / EPORT override the frame writer and the e_ port mux (an experiment's copy); the default is the product RTL the flat build reads.
set -e
here=$(cd "$(dirname "$0")" && pwd)
root=$(sh "$here/../stage.sh" amiga)
H=$root/host
T=$here/../models
FB=${FB:-$root/cores/amiga/rtl/trx/amiga_fb.v}
EPORT=${EPORT:-$root/cores/amiga/rtl/trx/amiga_eport.v}
L=${1:-2}; A=${2:-1}; N=${3:-313}; F=${4:-0}
out=$here/build/l${L}_av${A}_${N}${TAG:+_$TAG}
mkdir -p "$out"
cd "$out"
nice -n 15 iverilog -g2012 -Ptb_fbload.LOAD=$L -Ptb_fbload.AV=$A -Ptb_fbload.LINES=$N -Ptb_fbload.FAIL_ON_LOSS=$F -o tb.vvp \
    "$here/tb_fbload.sv" $H/cal_seq.v $H/ddr2_lean.v $H/ddr2_port.v $H/pix_layer.v $H/av_rgb.v $root/cores/common/av_port.v $T/xilinx_models.v $T/ddr2_model.v \
    $root/cores/amiga/rtl/trx/amiga_trx_afifo.v $root/cores/amiga/rtl/trx/amiga_ce.v $root/cores/amiga/rtl/trx/amiga_mem.v "$EPORT" "$FB" \
    > build.log 2>&1 || { head -30 build.log; echo FAIL build; exit 1; }
nice -n 15 vvp -n tb.vvp | grep -v finish | tee run.log
grep -q '^PASS tb_fbload' run.log
