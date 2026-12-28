#!/bin/sh
# T370: Frame follow of host/hdmi_timing.v at full size (tb_follow.cpp; Verilator, minutes). Both cores read the same file.
# Arguments: how many runs, the first of them (from 0). OLD=<folder>: the hdmi_timing.v and hdmi_modes_amiga.vh of that folder instead, to compare.
set -e
here=$(cd "$(dirname "$0")" && pwd)
hd=${OLD:-$here/../../../../host}
out=$here/build/follow${OLD:+_old}
mkdir -p "$out"
nice -n 15 verilator --cc --exe --build -O3 --x-assign fast --x-initial fast --noassert -CFLAGS "-O3 -std=gnu++14" -GFOLLOW=1 -I"$hd" --top-module hdmi_timing -Wno-fatal -Wwarn-IMPLICIT --Mdir "$out" "$hd/hdmi_timing.v" "$here/tb_follow.cpp" -o follow > "$out/build.log" 2>&1 \
  || { tail -20 "$out/build.log"; echo "FAIL hdmi_timing follow: build"; exit 1; }
nice -n 15 "$out/follow" "$@"
