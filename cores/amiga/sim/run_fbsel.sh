#!/bin/sh
# Frame-buffer hand-over (board 2026-12-03, lines of an older frame in the picture): tb_fbsel.sv sweeps the host's flip phase and the application's poll period
# against the real amiga_regs of the A500 and the A1200. PASS when no configuration has the shown buffer open for writing or commits it. No negative control
# (CLAUDE.md: mutants only for flash and persistence operations).
set -e
here=$(cd "$(dirname "$0")" && pwd)
root=$(sh "$here/stage.sh" amiga)
out=$here/build/fbsel
mkdir -p "$out"
cd "$out"
run() {   # name file
    iverilog -g2012 -o "$1.vvp" "$here/tb_fbsel.sv" "$2" > "$1.log" 2>&1 || { head -20 "$1.log"; echo FAIL build $1; exit 1; }
    : > "$1.run"
    for f in 50 100 400 700 1100 1500 1900; do for p in 400 600 1000 1500 2100 2500 3500; do vvp -n "$1.vvp" +flip=$f +per=$p | grep -E '^(flip|PASS|FAIL)' >> "$1.run"; done; done
    grep -c '^PASS' "$1.run" | tr -d '\n'; echo " of 49 configurations pass ($1)"
}
n=$(run a500 "$root/cores/amiga/rtl/trx/amiga_regs.v" | tee /dev/stderr | cut -d' ' -f1)
[ "$n" = 49 ] || { echo FAIL tb_fbsel a500; exit 1; }
n=$(run a1200 "$here/../../amiga1200/rtl/amiga_regs.v" | tee /dev/stderr | cut -d' ' -f1)
[ "$n" = 49 ] || { echo FAIL tb_fbsel a1200; exit 1; }
echo PASS tb_fbsel errors=0
