#!/bin/sh
# T362: the host test of the shared folder: the driver's own requests (driver_model.h, made from MiSTerFileSystem.c with messages.h) through every action and error path of
# cores/*/app/lib/amiga_share.cc, on the SDK's folder-name rule. run.sh; needs the SDK (tools/sdk_pin.py --fetch) and a C++ compiler.
set -e
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
sdk=$root/.sdk/trx64-sdk-$(sed -n "s/^sdk_version=//p" "$root/sdk.pin")
cmp "$root/cores/amiga/app/lib/amiga_share.cc" "$root/cores/amiga1200/app/lib/amiga_share.cc"
cmp "$root/cores/amiga/app/lib/amiga_share.h" "$root/cores/amiga1200/app/lib/amiga_share.h"
out=${TMPDIR:-/tmp}/share-test; mkdir -p "$out"
b=$sdk/base
${CXX:-c++} -std=gnu++11 -Wall -Wno-unused-function -Wno-inconsistent-missing-override -fno-exceptions -I"$b/inc/coreapp/src" -I"$b/inc/uicore" -I"$sdk/include" -I"$root/cores/amiga/app/lib" -I"$here" -I"$root/vendor/misterfs" -I"$sdk/menusim/tests/coreapp" \
  "$here/test_share.cc" "$root/cores/amiga/app/lib/amiga_share.cc" "$b/src/coreapp/src/folderhd.cc" "$b/src/coreapp/src/folderhd_fold.cc" "$b/src/coreapp/src/amiga_ffs.cc" -o "$out/test_share"
python3 -I "$root/tools/share_disk.py" disk "$out/disk.adf"
python3 -I "$root/tools/share_disk.py" pack "$out/disk.bin"
"$out/test_share" "$out/disk.adf" "$out/disk.bin"
