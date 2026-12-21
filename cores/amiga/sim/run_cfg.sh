#!/bin/sh
# T102 S2: after the application's configuration commit the Amiga 1200 core is still AGA with 2 MB chip RAM.
# The core is built with the generics layer2_amiga1200.v passes (CHS_INIT=16 MEM_INIT=3 HDF_SECT=1) and the bench writes the register bytes the
# application writes. The bytes are the contract between the application and this gateware and are kept in cores/amiga1200/sim/app_regs.txt (MultiCore
# regenerated them from the application's code on the maintainer's Mac; no copy of that generator is here, so the file is the input and nothing
# checks it against the app's code).
# One run: the A1200 application's defaults must pass.
set -e
here=$(cd "$(dirname "$0")" && pwd)
d=${CFGDUMP_OUT:-$here/build/cfgdump}
contract=$here/../../amiga1200/sim/app_regs.txt
mkdir -p "$d" "$here/build"
cp "$contract" "$d.txt"
line() {   # the register line of the build named $1
    awk -v b="$1" '/^==/ {on = index($0, b)} on && /^MEM=/ {print; exit}' "$d.txt"
}
args() {   # MEM=03 FAST=00 ... -> +CFG_MEM=03 +CFG_FAST=00 ...
    echo "$1" | sed -e 's/\([A-Z]*\)=\([0-9a-f]*\)/+CFG_\1=\2/g'
}
a1200=$(line "A1200 build")
echo "A1200 application writes : $a1200"
export CFGCHK=1 CHS_INIT=16 MEM_INIT=3 HDF_SECT=1 OUT_SUFFIX=cfg
run() { RUNARGS="$(args "$1")" "$here/run_l2.sh"; }
echo "== 1: the A1200 application's defaults"
run "$a1200" | tee "$here/build/cfg_pass.log" | grep -E "CFGCHK|ok  :|FAIL|PASS"
grep -q 'PASS tb_l2 cfgchk errors=0' "$here/build/cfg_pass.log"
echo "PASS run_cfg (A1200 defaults keep AGA and 2 MB)"
