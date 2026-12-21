#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""The blocks pin (T334 D6): tools/blocks_pin.py, ci/keys.py and tools/check_no_copies.py over made-up foundation trees. No network, no real data:
the cache (TRX_FOUNDATION_CACHE) is seeded with small fake commits.

    python3 -I tests/tools/test_blocks_pin.py

  S4  `move` rewrites the sha256 of the lock line whose file changed and names it, blocks.pin follows; the lock of a core whose files did not
      change stays byte for byte, and the files its key hashes (keys.specs) too; the core with the changed file gets other ones; a missing file
      stops the move and writes nothing
  S5  tools/check_no_copies.py names a tracked byte copy of a foundation file; a licence text, a file under 64 bytes and a different file stay green
  S6  `stage` copies the locked files; one changed byte in a fetched file stops it (exit 1, the line named) before any file is copied
  L1  `lock` matches by sha256: the file's own name first, then the block.toml that lists it, then the sort order; a file the foundation lacks is an error
  F1  `fetch` reuses a tree in the cache without the network; a failed download says what failed and leaves no half tree
"""
import hashlib
import os
import subprocess
import sys
import tempfile
import urllib.error
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, "tools"))
sys.path.insert(0, os.path.join(ROOT, "ci"))
import blocks_pin  # noqa: E402
import check_no_copies  # noqa: E402
import keys  # noqa: E402

FAILS = []
C1, C2, C3 = "1" * 40, "2" * 40, "3" * 40
PIN = 'repository = "owner/found"\ncommit = "%s"\n\n[override_alias]\nhost = "host"\ncommon = "cores/common"\ncontract = "contract"\n'


def check(ok, msg):
    print(("PASS " if ok else "FAIL ") + msg)
    if not ok:
        FAILS.append(msg)


def put(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(data if isinstance(data, bytes) else data.encode())


def h(data):
    return hashlib.sha256(data if isinstance(data, bytes) else data.encode()).hexdigest()


def tree(cache, commit, files):
    """A fake foundation commit: {path under blocks/: text}."""
    for rel, data in files.items():
        put(os.path.join(cache, commit, "blocks", rel), data)


def raises(fn, *args):
    try:
        fn(*args)
    except SystemExit as e:
        return str(e)
    return None


A1, B1, B2 = "module a; // one\n" + "x" * 80 + "\n", "module b; // one\n" + "y" * 80 + "\n", "module b; // two\n" + "y" * 80 + "\n"
MIT = "MIT License\n" + "text " * 30 + "\n"


def lock_text(rows):
    return blocks_pin.LOCK_HEADER + "".join("%s  %s  %s\n" % r for r in sorted(rows))


def git(td, *a):
    return subprocess.run(["git", "-C", td, "-c", "user.name=t", "-c", "user.email=t@t"] + list(a), check=True, capture_output=True, text=True).stdout


def key_inputs(td, cid):
    """What the key of core cid hashes (ci/keys.py: the git index entries of its pathspecs) and its build values."""
    return git(td, "ls-files", "-s", "--", *keys.specs(cid, {})), keys.build_values({})


def unit_move_stage(td):
    cache = os.path.join(td, "cache")
    os.environ["TRX_FOUNDATION_CACHE"] = cache
    blocks_pin.ROOT = td
    base = {"grp/blkA/a.v": A1, "grp/blkB/b.v": B1, "grp/blkA/licence/LICENSE-MIT": MIT}
    tree(cache, C1, base)
    tree(cache, C2, dict(base, **{"grp/blkB/b.v": B2}))
    tree(cache, C3, {"grp/blkA/a.v": A1})                        # b.v is gone
    put(os.path.join(td, "blocks.pin"), PIN % C1)
    rows_a = [("cores/common/a.v", "grp/blkA/a.v", h(A1)), ("tools/b.v", "grp/blkB/b.v", h(B1))]
    rows_b = [("cores/common/a.v", "grp/blkA/a.v", h(A1))]
    put(os.path.join(td, "cores", "a", "blocks.lock"), lock_text(rows_a))
    put(os.path.join(td, "cores", "b", "blocks.lock"), lock_text(rows_b))
    for c in "ab":
        put(os.path.join(td, "cores", c, "layer2_%s.v" % c), "module layer2_%s;\n" % c)
    git(td, "init", "-q")
    git(td, "add", "-A")
    git(td, "commit", "-q", "-m", "t")
    lock_a, lock_b, pin0 = [open(os.path.join(td, x), "rb").read() for x in ("cores/a/blocks.lock", "cores/b/blocks.lock", "blocks.pin")]
    ka, kb = key_inputs(td, "a"), key_inputs(td, "b")

    # S6: the stage copies the files; one changed byte stops it before any file is copied
    out = os.path.join(td, "out1")
    blocks_pin.stage("a", out)
    check(open(os.path.join(out, "tools", "b.v")).read() == B1 and open(os.path.join(out, "cores", "common", "a.v")).read() == A1,
          "S6 stage copies every locked file to its stage path")
    victim = os.path.join(cache, C1, "blocks", "grp", "blkB", "b.v")
    put(victim, B1.replace("one", "onE"))
    out = os.path.join(td, "out2")
    msg = raises(blocks_pin.stage, "a", out)
    check(msg and "cores/a/blocks.lock:6" in msg and "tools/b.v" in msg and "grp/blkB/b.v" in msg and not os.path.exists(out),
          "S6 one changed byte stops the stage, names the line, copies nothing: %s" % (msg or "").splitlines()[:2])
    msg = raises(blocks_pin.read_file, "a", "contract/layer2_ports.txt")
    check(msg is not None, "S6 read_file of a file the lock does not stage stops")
    put(victim, B1)

    # S4: moving to C2 changes the one line of core a
    changed = blocks_pin.move(C2)
    check(len(changed) == 1 and "cores/a/blocks.lock:6" in changed[0] and "tools/b.v" in changed[0] and h(B1)[:12] in changed[0] and h(B2)[:12] in changed[0],
          "S4 move names the one changed line with the old and the new sha256: %s" % changed)
    new_a = open(os.path.join(td, "cores", "a", "blocks.lock")).read()
    check(h(B2) in new_a and h(B1) not in new_a and new_a.count("\n") == lock_a.decode().count("\n"), "S4 the changed line holds the new sha256, no line is added or lost")
    check(open(os.path.join(td, "cores", "b", "blocks.lock"), "rb").read() == lock_b, "S4 the lock of the core whose files did not change is untouched")
    check(open(os.path.join(td, "blocks.pin")).read() == (PIN % C2) and pin0 != open(os.path.join(td, "blocks.pin"), "rb").read(), "S4 blocks.pin names the new commit")
    git(td, "add", "-A")
    check(key_inputs(td, "b") == kb, "S4 the key of the core whose locked files did not change keeps its inputs")
    check(key_inputs(td, "a") != ka, "S4 the key of the core with a changed file gets other inputs")
    out = os.path.join(td, "out3")
    blocks_pin.stage("a", out)
    check(open(os.path.join(out, "tools", "b.v")).read() == B2, "S4 the stage after the move holds the new file")
    check(blocks_pin.move(C2) == [], "S4 moving to the commit the pin is at changes nothing")

    # S4: a missing file stops the move, nothing is written
    before = [open(os.path.join(td, x), "rb").read() for x in ("cores/a/blocks.lock", "cores/b/blocks.lock", "blocks.pin")]
    msg = raises(blocks_pin.move, C3)
    after = [open(os.path.join(td, x), "rb").read() for x in ("cores/a/blocks.lock", "cores/b/blocks.lock", "blocks.pin")]
    check(msg and "cores/a/blocks.lock:6" in msg and "grp/blkB/b.v" in msg and before == after,
          "S4 a file missing at the new commit stops the move, names the line, writes nothing: %s" % (msg or "").splitlines()[:2])

    # S5: the copy check over this git tree (the cache lies outside it)
    put(os.path.join(td, "cores", "a", "rtl", "copy_of_a.v"), A1)
    put(os.path.join(td, "cores", "a", "rtl", "short.v"), "x\n")
    put(os.path.join(td, "cores", "a", "rtl", "other.v"), A1 + "// mine\n")
    put(os.path.join(td, "LICENSE-MIT"), MIT)
    put(os.path.join(td, "cores", "a", "COPYING"), MIT)
    put(os.path.join(td, "cores", "a", "licence_of_blkA.txt"), MIT)       # a licence text under another name is a copy
    htree = os.path.join(td, "htree")                                      # a made-up harness tree (T341 S3), outside the git tree's files
    HCHK = "// the harness's check.h, more than sixty-four bytes of it, made up for this test\n#define CHECK(x) x\n"
    put(os.path.join(htree, "tests", "coreapp", "check.h"), HCHK)
    put(os.path.join(htree, "tools", "other.py"), HCHK + "# not under HARNESS\n")
    put(os.path.join(td, "cores", "a", "app", "tests", "check.h"), HCHK)
    put(os.path.join(td, "cores", "a", "app", "tests", "other.py"), HCHK + "# not under HARNESS\n")
    with open(os.path.join(td, ".git", "info", "exclude"), "a") as f:
        f.write("htree/\n")
    git(td, "add", "-A")
    bad = check_no_copies.copies(td, os.path.join(cache, C2), htree)
    names = sorted(r for r, _ in bad)
    check("cores/a/rtl/copy_of_a.v" in names and ("cores/a/rtl/copy_of_a.v", "blocks/grp/blkA/a.v") in bad, "S5 a planted copy is reported with the foundation file it equals")
    check(not any(n in names for n in ("LICENSE-MIT", "cores/a/COPYING", "cores/a/rtl/short.v", "cores/a/rtl/other.v")),
          "S5 a licence text under a LICENSE*/COPYING* name, a file under 64 bytes and a changed file are not reported")
    check("cores/a/licence_of_blkA.txt" in names, "S5 a licence text under another name is a copy")
    check(("cores/a/app/tests/check.h", "tests/coreapp/check.h") in bad, "T341 S3 a tracked copy of a harness file is reported with the harness file")
    check("cores/a/app/tests/other.py" not in names, "T341 S3 a copy of a foundation file outside the harness and the base is not reported")


def unit_lock(td):
    cache = os.path.join(td, "cache")
    os.environ["TRX_FOUNDATION_CACHE"] = cache
    blocks_pin.ROOT = td
    same = "module same;\n" + "z" * 80 + "\n"
    only = "module only;\n" + "q" * 80 + "\n"
    tree(cache, C1, {"g/blkA/a.v": same, "g/blkZ/a.v": same, "g/blkM/c.v": same, "g/blkA/block.toml": 'files = ["c.v"]\n', "g/blkZ/block.toml": 'files = ["a.v"]\n',
                     "g/blkM/block.toml": 'files = ["a.v"]\n', "g/blkB/only.v": only, "g/blkB/INDEX.md": "x" * 90, "g/blkB/provenance/p.v": "p" * 90,
                     "g/large/contract/layer2_ports.txt": "# ports\n"})
    put(os.path.join(td, "blocks.pin"), PIN % C1)
    put(os.path.join(td, "blocks", "common", "a.v"), same)
    put(os.path.join(td, "blocks", "common", "FROM"), "commit\n")
    put(os.path.join(td, "blocks", "host", "sub", "only.v"), only)
    put(os.path.join(td, "blocks", "contract", "layer2_ports.txt"), "# ports\n")
    put(os.path.join(td, "cores", "k", "core.toml"), 'id = "k"\nname = "K"\nversion = "0.1.0"\nblocks = ["host", "common"]\n')
    n = blocks_pin.make_lock("k")
    rows = {r[1]: r for r in blocks_pin.read_lock("k")}
    check(n == 3 and rows["cores/common/a.v"][2] == "g/blkZ/a.v", "L1 the file's own name first, then the block.toml that lists it (blkZ, not blkA or blkM): %s" % (rows.get("cores/common/a.v"),))
    check(rows["host/sub/only.v"][2] == "g/blkB/only.v" and rows["contract/layer2_ports.txt"][2] == "g/large/contract/layer2_ports.txt",
          "L1 a single match is taken; the contract is in the lock at contract/")
    check("FROM" not in "".join(rows), "L1 the FROM of a folder is not a lock line")
    put(os.path.join(td, "blocks", "common", "mine.v"), "module mine;\n" + "m" * 80 + "\n")
    msg = raises(blocks_pin.make_lock, "k")
    check(msg and "blocks/common/mine.v" in msg, "L1 a file the foundation lacks is an error naming it")


def unit_fetch(td):
    cache = os.path.join(td, "cache")
    os.environ["TRX_FOUNDATION_CACHE"] = cache
    blocks_pin.ROOT = td
    put(os.path.join(td, "blocks.pin"), PIN % C1)
    tree(cache, C1, {"g/b/a.v": A1})
    real = urllib.request.urlopen

    def no_net(*a, **k):
        raise urllib.error.URLError("no network here")
    urllib.request.urlopen = no_net
    try:
        check(blocks_pin.fetch() == os.path.join(cache, C1), "F1 a tree in the cache is reused without the network")
        msg = raises(blocks_pin.fetch, C2)
        check(msg and "download" in msg and "codeload.github.com/owner/found/tar.gz/" + C2 in msg and "no network here" in msg, "F1 a failed download says what failed: %s" % msg)
        check(not os.path.exists(os.path.join(cache, C2)) and not [d for d in os.listdir(cache) if d.startswith(".fetch-")], "F1 a failed download leaves no tree and no temporary folder")
        check(raises(blocks_pin.fetch, "abc") is not None, "F1 a commit that is no 40-digit hex stops")
    finally:
        urllib.request.urlopen = real


def main():
    for unit in (unit_move_stage, unit_lock, unit_fetch):
        with tempfile.TemporaryDirectory() as td:
            unit(td)
    if FAILS:
        sys.exit("%d check(s) failed" % len(FAILS))


main()
