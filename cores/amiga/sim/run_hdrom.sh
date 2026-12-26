#!/bin/sh
# T370: the decoder of the hard disk driver's ROM at $F00000, both cores. The cache behind it: run_fuzz_suite.sh and the A1200's memfuzz (address bit 23).
set -e
here=$(cd "$(dirname "$0")" && pwd)
out=$here/build/hdrom; mkdir -p "$out"
for id in amiga amiga1200; do
  m=$here/../../$id/rtl/src/minimig-aga
  iverilog -g2012 -s tb_hdrom -o "$out/$id" "$here/tb_hdrom.v" "$m/gary.v" "$m/minimig_sram_bridge.v" > "$out/$id.log" 2>&1 || { cat "$out/$id.log"; exit 1; }
  vvp -n "$out/$id" | tee "$out/$id.run"; grep -q "^PASS" "$out/$id.run"
done
