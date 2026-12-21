#!/bin/sh
# T85 / T317 P1 (#232): the A1200's sector service (its amiga_sdc, the two queues in block RAM) with its register block (amiga_regs: the hard disk
# mailbox the application answers) on the real mig_arb and a DDR2 model. tb_sdc.sv is the A1200's own copy of cores/amiga/sim/tb_sdc.sv; it adds the
# application's side through the registers and the cases of T317 H2 (a reset gives up a hard disk request, its late DONE). Both size units of the
# HDF size register (the A1200 builds sectors, HDF_SECT = 1). PASS when errors=0.
set -e
here=$(cd "$(dirname "$0")" && pwd)
root=$(sh "$here/../stage.sh" amiga1200)
a12=$root/cores/amiga1200
out=$here/build
mkdir -p "$out"
cd "$out"
src="$here/tb_sdc.sv $here/../models/mig_ui_model.v $root/host/ddr2_port.v $a12/rtl/trx_afifo_rr.v $a12/rtl/amiga_sdc.v $a12/rtl/amiga_regs.v $a12/rtl/amiga_eport.v"
run() {   # name, then iverilog -P options
    n=$1; shift
    iverilog -g2012 "$@" -o tb_sdc_$n.vvp $src > build_$n.log 2>&1 || { head -30 build_$n.log; echo FAIL build; exit 1; }
    vvp -n tb_sdc_$n.vvp > run_$n.log
    cat run_$n.log
    grep -q 'PASS tb_sdc errors=0' run_$n.log
}
echo "== bytes (HDF_SECT=0), 4 MiB image"
run bytes
echo "== sectors (HDF_SECT=1), MegaAGS.hdf 9,008,283,648 bytes, last sector 17,594,303"
run sect -Ptb_sdc.HDFSECT=1 -Ptb_sdc.HSIZE_REG=17594304 -Ptb_sdc.HSIZE_BYTES=9008283648 -Ptb_sdc.HLBA_LAST=17594303
echo "PASS amiga1200_sdc"
