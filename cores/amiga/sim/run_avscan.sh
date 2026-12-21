#!/bin/sh
# T259 D30 S15: the A/V scan-out of this core (the stage's host/av_rgb.v) with the core's own frame buffer values (amiga_fb: 720 x 540 RGB565, stride 1440 bytes, 3 buffers from 0x01D00000 step 0x100000, desc.toml) at the rate of the chipset (49.92 Hz PAL, 59.94 Hz NTSC): requests inside the shown buffer,
# line length, broad sync lines, standard. run_rq.sh CORE=amiga also fails while the core's own raster path (av_retime, av_xclk, av_guard, *_avout) is in its files.
set -e
here=$(cd "$(dirname "$0")" && pwd)
root=$(sh "$here/stage.sh" amiga)
b="+w=720 +h=540 +stride=1440 +fmt=1 +front=01D00000 +bstride=100000 +nbuf=3"
OUT=$here/build/avscan50 STAGE=$root AVRGB=$root/host/av_rgb.v CORE=amiga CASES="1:0" ARGS="$b +mhz=49920" sh "$here/models/avrgb/run_rq.sh"
OUT=$here/build/avscan60 STAGE=$root AVRGB=$root/host/av_rgb.v CORE=amiga CASES="2:1" ARGS="$b +mhz=59940" sh "$here/models/avrgb/run_rq.sh"
echo "PASS amiga_avscan"
