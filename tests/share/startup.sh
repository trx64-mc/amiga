#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# T388: test_startup.c on startup.h as it is, and then on nine copies of it with one line changed for the worse: each has to be found. Needs a C compiler. startup.sh
set -e
here=$(cd "$(dirname "$0")" && pwd)
src=$here/../../cores/common/share_disk/startup.h
out=${TMPDIR:-/tmp}/share-startup; rm -rf "$out"; mkdir -p "$out"
build() { mkdir -p "$out/$1"; cp "${2:-$src}" "$out/$1/startup.h" 2>/dev/null || true; ${CC:-cc} -std=gnu11 -g -Wall -Wno-unused-function -I"$out/$1" "$here/test_startup.c" -o "$out/$1/t"; }
build good; "$out/good/t"
n=0
worse() {   # name, sed expression
    mkdir -p "$out/$1"; sed "$2" "$src" > "$out/$1.h"
    ! cmp -s "$out/$1.h" "$src" || { echo "FAIL control $1 changes nothing"; exit 1; }
    build "$1" "$out/$1.h"
    if "$out/$1/t" > "$out/$1.log" 2>&1; then echo "FAIL control $1 was not found"; exit 1; fi
    n=$((n + 1))
}
worse in-place      's/save(e, NEW_FILE, b, n, check)/save(e, s.name, b, n, check)/'
worse not-read-back 's/ || !same(b, check, n)//'
worse no-way-back   's/if (had) Rename(s.old, name);//'
worse no-heal       's/^        Rename(s.old, s.name);/        ;/'
worse line-too-many 's/put(to + from, b + end, n - end)/put(to + from, b + end + 1, n - end)/'
worse protected     's/if (prot & 5)/if (prot \& 0)/'
worse bits-lost     's/had && prot && !SetProtection(NEW_FILE, prot)/0/'
worse half-a-block  's/return from == NO_BLOCK ? NO_BLOCK : BROKEN_BLOCK;/return NO_BLOCK;/'
worse close-of-13   's/!err && !OLD_DOS && !closed/!err \&\& !closed/'
echo "PASS startup.sh: $n changes for the worse, all found"
