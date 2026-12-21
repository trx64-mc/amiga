#!/bin/sh
# The A1200 frame writer under the board's real DDR2 load (tb_fbload.sv): lost lines, HDMI underruns, A/V late lines, DDR2 command mix.
#   run.sh [LOAD 0..3] [AV 0|1] [LINES] [FAIL_ON_LOSS 0|1] [LACE 0|1] [MODE 2|5|11] [SCALE 1|0]
# MODE (T316): the HDMI row the raster and the pixel clock are (2 = 1080p50, 5 = 1280 x 1024 at 50 Hz, 11 = 1280 x 1024 at 60 Hz); SCALE: the layer at Fit (1) or Integer (0).
# LACE 1 (T270 S14): an interlaced stream with spr held high (every block holds a sprite pixel, D11): each second field writes its own row and the first field's row in full (the worst case of the
# motion-adaptive weave); about 600 lines cover the first field and the second field's window. FB defaults to the product file.
# FB / EPORT override the frame writer and the e_ port mux (an experiment's copy); the default is the product RTL the flat build reads.
set -e
here=$(cd "$(dirname "$0")" && pwd)
root=$(sh "$here/../stage.sh" amiga1200)
H=$root/host
T=$here/../models
FB=${FB:-$root/cores/amiga1200/rtl/amiga_fb.v}
EPORT=${EPORT:-$root/cores/amiga1200/rtl/amiga_eport.v}
L=${1:-2}; A=${2:-1}; N=${3:-313}; F=${4:-0}; LC=${5:-0}; M=${6:-2}; SC=${7:-1}
out=$here/build/l${L}_av${A}_${N}$([ "$LC" = 0 ] || echo _lace)$([ "$M" = 2 ] && [ "$SC" = 1 ] || echo _m${M}s${SC})${TAG:+_$TAG}
mkdir -p "$out"
cd "$out"
nice -n 15 iverilog -g2012 -Ptb_fbload.LOAD=$L -Ptb_fbload.AV=$A -Ptb_fbload.LINES=$N -Ptb_fbload.FAIL_ON_LOSS=$F -Ptb_fbload.LACE=$LC -Ptb_fbload.MODE=$M -Ptb_fbload.SCALE=$SC -o tb.vvp \
    "$here/tb_fbload.sv" $H/cal_seq.v $H/ddr2_lean.v $H/ddr2_port.v $H/pix_layer.v $H/av_rgb.v $T/xilinx_models.v $T/ddr2_model.v \
    $root/cores/amiga1200/rtl/trx/amiga_trx_afifo.v $root/cores/amiga1200/rtl/trx/amiga_ce.v $root/cores/amiga1200/rtl/amiga_mem.v "$EPORT" "$FB" \
    > build.log 2>&1 || { head -30 build.log; echo FAIL build; exit 1; }
nice -n 15 vvp -n tb.vvp | grep -v finish | tee run.log
grep -q '^PASS tb_fbload' run.log
