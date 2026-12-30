#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# T388: test_startup.c on startup.h as it is, and then on twelve copies of it with one line changed for the worse: each has to be found. Needs a C compiler. startup.sh
set -e
here=$(cd "$(dirname "$0")" && pwd)
src=$here/../../cores/common/share_disk/startup.h
out=${TMPDIR:-/tmp}/share-startup; rm -rf "$out"; mkdir -p "$out"
build() { mkdir -p "$out/$1"; cp "${2:-$src}" "$out/$1/startup.h" 2>/dev/null || true; ${CC:-cc} -std=gnu11 -g -Wall -Wno-unused-function -Wno-empty-body -I"$out/$1" "$here/test_startup.c" -o "$out/$1/t"; }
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
worse no-way-back   's/if (had \&\& !Rename(s.old, name)) err = AT_OLD;//'
worse no-heal       's/return Rename(s.old, s.name) ? HEALED : NOT_BACK;/return HEALED;/'
worse line-too-many 's/put(to + from, b + end, n - end)/put(to + from, b + end + 1, n - end)/'
worse protected     's/fib->prot & 1 ? 222 : fib->prot & 4 ? 223 : 0/0/'
worse bits-lost     's/had && prot && !SetProtection(NEW_FILE, prot)/0/'
worse half-a-block  's/return from == NO_BLOCK ? NO_BLOCK : BROKEN_BLOCK;/return NO_BLOCK;/'
worse close-of-13   's/!err && !OLD_DOS && !closed/!err \&\& !closed/'
worse own-file-lost  's/) return TWO_FILES;/) ;/'
worse a-link        's/ return IS_LINK;/ ;/'
worse not-said      's/!Rename(s.old, name)) err = AT_OLD;/Rename(s.old, name)) ;/'
echo "PASS startup.sh: $n changes for the worse, all found"
