#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# T362: the image "share-emu": FS-UAE with the shared folder's window (needs the SDK: tools/sdk_pin.py --fetch, and docker). build.sh [image name]
set -e
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
b=$root/.sdk/trx64-sdk-$(sed -n "s/^sdk_version=//p" "$root/sdk.pin")
c=$(mktemp -d); trap 'rm -rf "$c"' EXIT
mkdir -p "$c/lib" "$c/sdk/src" "$c/sdk/tests"
cp "$here"/Dockerfile "$here"/patch.py "$here"/uae_hook.cpp "$here"/share_window.h "$here"/share_window.cc "$c/"
cp "$here/share_window.h" "$root"/cores/amiga/app/lib/amiga_share.cc "$root"/cores/amiga/app/lib/amiga_share.h "$c/lib/"
cp -r "$b/base/inc" "$c/sdk/inc"
cp "$b"/menusim/tests/coreapp/fakes.h "$c/sdk/tests/"
cp "$b"/base/src/coreapp/src/folderhd.cc "$b"/base/src/coreapp/src/folderhd_fold.cc "$b"/base/src/coreapp/src/amiga_ffs.cc "$c/sdk/src/"
docker build -t "${1:-share-emu}" "$c"
