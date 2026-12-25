#!/bin/sh
# The size of the frame writer, and of the register block beside it, for a 7-series part: yosys synth_xilinx, this tree against 0.8.0. An estimate to compare the two with, not Vivado's numbers.
set -e
here=$(cd "$(dirname "$0")" && pwd)
r5=$here/../../rtl/trx r12=$here/../../../amiga1200/rtl
out=$here/../build/area; mkdir -p "$out"; cd "$out"
one() { # name, top, parameters, file
    yosys -q -p "read_verilog -sv $4; chparam $3 $2; synth_xilinx -family xc7 -flatten -top $2; tee -o $1.stat stat -tech xilinx" > "$1.log" 2>&1 || { tail -5 "$1.log"; echo "FAIL $1"; exit 1; }
    awk -v n="$1" '{ c = $1; v = $2; if ($1 ~ /^[0-9]+$/) { c = $2; v = $1 } } c ~ /^LUT[1-6]$/ { l += v } c ~ /^FD/ { f += v } c ~ /^(RAM32M|RAM64M)$/ { d += 4 * v } c ~ /^RAM(32|64|128)X1/ { d += 2 * v } c == "RAMB36E1" { b += 2 * v } c == "RAMB18E1" { b += v } c == "CARRY4" { k += v }
        END { printf "%-14s LUT %5d  LUT as RAM %4d  FF %5d  CARRY4 %4d  RAMB18 %3d\n", n, l, d, f, k, b }' "$1.stat"
}
one a500_0.8.0 amiga_fb_ref "-set FB_BASE_W 15204352" "$here/ref_a500_0.8.0.v"
one a500_new amiga_fb "-set PX32 0" "$r5/amiga_fb.v"
one a1200_0.8.0 amiga_fb_ref "-set FB_BASE_W 33554432 -set BUF_STRIDE_W 1048576" "$here/ref_a1200_0.8.0.v"
one a1200_new amiga_fb "-set PX32 1 -set FB_BASE_W 33554432 -set BUF_LOG2 20" "$r12/amiga_fb.v"
one vmode_new amiga_vmode "" "$r12/amiga_dbl.v" 2>/dev/null || true
one a500_regs amiga_regs "-set FB_BUFS 3" "$r5/amiga_regs.v"
one a1200_regs amiga_regs "-set FB_BUFS 3" "$r12/amiga_regs.v"
for c in a500 a1200; do [ ! -f "$c.regs_old.v" ] || one ${c}_regs_old amiga_regs "-set FB_BUFS 3" "$c.regs_old.v"; done
