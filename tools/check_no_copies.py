#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Lint (T334 S5, T341 S3): no tracked file of this repository is a byte copy of a file of the pinned foundation's blocks, or of its test harness
and the base the harness compiles.

    python3 -I tools/check_no_copies.py

The files of the foundation commit named by blocks.pin (tools/blocks_pin.py fetch; blocks/<group>/<block>/..., without block.toml, DEVIATIONS.md,
INDEX.md and provenance/) are compared by sha256 with every file `git ls-files` lists. Red (exit 1, every pair named) for a tracked file that equals
one: a block belongs to the foundation, a core reads it through its blocks.lock, a core that must differ puts its own version in
cores/<id>/override/. The same for the files of the foundation commit named by sdk.pin's source_commit (tools/harness.py fetch) under HARNESS:
the harness and the base come from the foundation (T336 D6), a core's repository carries only its own tests. Skipped, so that they are not red:
  - files named LICENSE*, COPYING* or NOTICE*: a repository carries the licence text of what it uses, the same text the block carries;
  - files under 64 bytes: an empty file or a one-line stub has the bytes of half the world;
  - build/ (the fetched foundation tree itself lies in build/foundation/ and is untracked anyway).
"""
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
import blocks_pin  # noqa: E402
import harness  # noqa: E402

MIN_SIZE = 64
SKIP_PREFIX = ("LICENSE", "COPYING", "NOTICE")
HARNESS = ("tests/coreapp/", "tests/ctlcache", "tests/parallel.sh", "tests/hostgen.sh", "coreapp/", "uicore/", "host/app/lib/")
# the emulator round of a core lane (tests/coreapp/emu/core_round.sh) is this repository's own copy, kept by tools/sync_from_multicore.py (FROM) and
# run with this repository's ci/lib.sh: not part of the harness tools/harness.py stages
NOT_HARNESS = ("tests/coreapp/emu/",)


def harness_files(htree):
    """{path in the foundation: sha256} of the files of the harness tree under HARNESS."""
    res = {}
    for d, _, fs in os.walk(htree):
        for n in fs:
            p = os.path.join(d, n)
            rel = os.path.relpath(p, htree).replace(os.sep, "/")
            if rel.startswith(HARNESS) and not rel.startswith(NOT_HARNESS) and os.path.isfile(p) and not os.path.islink(p):
                res[rel] = blocks_pin.sha(p)
    return res


def tracked(root):
    r = subprocess.run(["git", "-C", root, "ls-files", "-z"], capture_output=True)
    if r.returncode:
        raise SystemExit("check_no_copies: git ls-files failed: %s" % r.stderr.decode(errors="replace").strip())
    return [p for p in r.stdout.decode("utf-8", "surrogateescape").split("\0") if p]


def copies(root, tree, htree=None):
    """[(tracked file, foundation file)] of the tracked files of git checkout root that equal a foundation file of tree (blocks/<file>) or of
    the harness tree htree (<path> under HARNESS)."""
    by_sha = {}
    for ff, h in blocks_pin.foundation_files(tree).items():
        by_sha.setdefault(h, []).append("blocks/" + ff)
    for ff, h in (harness_files(htree) if htree else {}).items():
        by_sha.setdefault(h, []).append(ff)
    res = []
    for rel in tracked(root):
        base = os.path.basename(rel)
        p = os.path.join(root, rel)
        if rel.startswith("build/") or base.startswith(SKIP_PREFIX) or not os.path.isfile(p) or os.path.islink(p) or os.path.getsize(p) < MIN_SIZE:
            continue
        h = blocks_pin.sha(p)
        if h in by_sha:
            res.append((rel, sorted(by_sha[h])[0]))
    return res


def main(argv):
    if argv:
        raise SystemExit(__doc__)
    tree = blocks_pin.fetch()
    htree = harness.fetch()
    bad = copies(ROOT, tree, htree)
    for rel, ff in bad:
        if ff.startswith("blocks/"):
            print("RED %s is a byte copy of the foundation's %s (use the block through cores/<id>/blocks.lock; a changed version is an override)" % (rel, ff))
        else:
            print("RED %s is a byte copy of the foundation's %s (the harness and the base come from the foundation at sdk.pin's source_commit, "
                  "tools/harness.py; a core's tests/ keeps only its own files)" % (rel, ff))
    print("check_no_copies: %s" % ("%d copies" % len(bad) if bad else "green, no tracked file is a copy of the foundation at %s" % os.path.basename(tree)[:12]))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
