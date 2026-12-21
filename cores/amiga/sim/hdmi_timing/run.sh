#!/bin/sh
# T316 P4 / S5: the Amiga copies' hdmi_timing.v on their table hdmi_modes_amiga.vh (tb_hdmi_timing.v): rows 0..2, 5 (1280 x 1024 at 50 Hz) and 6..11 with
# FOLLOW 1 (the board's build) plus the refused rows 3, 4, 15; rows 12..14 (T188's Amiga rows) with FOLLOW 0 (the table's frame). Arguments: the cores to
# run, amiga and / or amiga1200 (default both). PASS when every run passes.
set -e
here=$(cd "$(dirname "$0")" && pwd)
cores=${*:-amiga amiga1200}
for c in $cores; do
  hd=$(sh "$here/../../../$c/sim/stage.sh" "$c")/host
  out=$here/build/$c
  mkdir -p "$out"
  for f in 1 0; do
    nice -n 15 iverilog -g2012 -I"$hd" -Ptb.FOLLOW=$f -o "$out/f$f.vvp" -s tb "$here/tb_hdmi_timing.v" "$hd/hdmi_timing.v" > "$out/f$f.build.log" 2>&1 \
      || { head -20 "$out/f$f.build.log"; echo "FAIL hdmi_timing amiga ($c): build"; exit 1; }
    timeout 1500 nice -n 15 vvp -n "$out/f$f.vvp" > "$out/f$f.log" 2>&1 || true
    grep "^mode " "$out/f$f.log" | sed "s/^/$c| /"
    if [ $f = 1 ]; then want="^PASS hdmi_timing amiga: 10 modes, 3 refused (FOLLOW 1)"; else want="^PASS hdmi_timing amiga: 3 modes, 0 refused (FOLLOW 0)"; fi
    grep -q "$want" "$out/f$f.log" || { grep "^FAIL" "$out/f$f.log" | head; grep -q "^FAIL" "$out/f$f.log" || echo "no verdict in $out/f$f.log: vvp ended on its 1500 s timeout or crashed"; echo "FAIL hdmi_timing amiga ($c, FOLLOW $f)"; exit 1; }
    grep "^PASS" "$out/f$f.log" | sed "s/^/$c| /"
  done
done
echo "PASS hdmi_timing amiga ($cores: rows 0..2, 5, 6..14 exact, align on the locked rows 2, 8, 14 only, rows 3, 4, 15 refused)"
