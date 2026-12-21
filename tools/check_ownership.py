#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Path ownership (T279.1 P-1, P-2, D5): which commits touch whose paths. The table is ci/upstream.toml.

    python3 tools/check_ownership.py [--base <commit>] [--head <commit>] [--mode upstream|fork] [--strict]
    python3 tools/check_ownership.py owner <path>...          print upstream or fork for each path

upstream mode (this repository is ci/upstream.toml's `repository`): red when a commit of base..head changes, deletes or renames a fork path.
  Creating one is allowed (a seed or a new file of the example). Upstream must never change a fork path: a fork that changed it would
  conflict at the next merge.
fork mode (any other repository): lists every upstream path the fork changed since the merge-base of HEAD with upstream's main (or
  --base), with the overrides cores/<id>/override/<folder>/<path> and the foundation file each one shadows (the line of the core's blocks.lock
  that stages the same path), and the lock lines whose sha256 moved since the override was last written. Green unless --strict, which makes an upstream path changed by the fork red.
  Upstream's main is the remote `upstream` (docs/upstream/updates.md), else a remote whose URL names ci/upstream.toml's repository, else
  upstream's main fetched from [upstream] url (default https://github.com/<repository>.git) into FETCH_HEAD (a CI checkout has no such remote).
  Not a tag: a fork's own release tags v<x.y.z> share upstream's namespace, and a fork that takes the SDK by merging main has no new tag
  (T321 P5, S7).

The mode comes from --mode, else from the tree itself: a trx64.toml [fork] cores that names a core other than "example" is a clone that ran
tools/new_core.py, a fork whatever its origin says (a local clone of upstream has upstream's URL as origin); else from GITHUB_REPOSITORY, else
from the URL of the git remote origin. --base defaults to the push's
`before` (env BASE_SHA) in upstream mode (no `before`, as on a branch's first push: the merge-base with upstream's main; none either:
the root commit) and to the merge-base with upstream's main in fork mode (none: nothing is
compared, and the run says so).
"""
import fnmatch
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
import trx64cfg  # noqa: E402


def git(*a, check=True):
    r = subprocess.run(["git", "-C", ROOT] + list(a), capture_output=True, text=True)
    if check and r.returncode != 0:
        raise SystemExit("git %s: %s" % (" ".join(a), r.stderr.strip()))
    return r.stdout


def table():
    t = trx64cfg.toml_load(os.path.join(ROOT, "ci", "upstream.toml"))
    return t["upstream"]["repository"], t["owners"]["upstream"], t["owners"]["fork"], t["owners"]["seeds"]


def frozen():
    """{seed path: git blob id} from ci/upstream.toml [owners] frozen ("<path> <blob>"): the text a seed keeps in upstream mode."""
    t = trx64cfg.toml_load(os.path.join(ROOT, "ci", "upstream.toml"))
    return dict(x.split(" ", 1) for x in t["owners"].get("frozen", []))


def upstream_url():
    t = trx64cfg.toml_load(os.path.join(ROOT, "ci", "upstream.toml"))["upstream"]
    return t.get("url") or "https://github.com/%s.git" % t["repository"]


def owner(path, up, fk):
    for pats, who in ((up, "upstream"), (fk, "fork")):
        for p in pats:
            if fnmatch.fnmatchcase(path, p):
                return who
    return "fork"


def this_repo():
    r = os.environ.get("GITHUB_REPOSITORY", "")
    if r:
        return r
    url = git("remote", "get-url", "origin", check=False).strip()
    m = re.search(r"[:/]([^/:]+/[^/]+?)(\.git)?$", url)
    return m.group(1) if m else ""


def fork_cores():
    """The cores of trx64.toml [fork] other than the example: non-empty once tools/new_core.py ran (upstream's own list is ["example"])."""
    cfg, errs = trx64cfg.load()
    return [] if errs else [c for c in cfg["fork"]["cores"] if c != "example"]


def commit_ok(c):
    return bool(c) and set(c) != {"0"} and subprocess.run(["git", "-C", ROOT, "cat-file", "-e", c + "^{commit}"],
                                                         capture_output=True).returncode == 0


def changes(base, head):
    """[(status, path, old path)] of base..head; status A, M, D, R."""
    if base:
        mb = git("merge-base", base, head, check=False).strip()
        base = mb or base
    rng = [base, head] if base else [git("hash-object", "-t", "tree", "/dev/null").strip(), head]
    out = git("diff", "--name-status", "-M", *rng)
    res = []
    for line in out.splitlines():
        f = line.split("\t")
        st = f[0][0]
        if st == "R":
            res.append(("R", f[2], f[1]))
        else:
            res.append((st, f[1], f[1]))
    return res


def url_repo(url):
    """owner/name (lower case) of a remote URL: https://host/owner/name.git, git@host:owner/name.git, ssh://..., or a path; "" when it has no two parts."""
    u = url.strip().rstrip("/")
    if u.endswith(".git"):
        u = u[:-4]
    parts = [p for p in re.split(r"[/:]", u) if p]
    return "/".join(parts[-2:]).lower() if len(parts) >= 2 else ""


def upstream_main():
    """(commit, where) of upstream's main as this checkout sees it, ("", why not) when there is none. A remote is upstream's when it is called
    upstream or its URL names exactly upstream's owner/name (not a repository whose name only starts with it, such as core-example-foo)."""
    repo = table()[0].lower()
    remotes = [r for r in git("remote", check=False).split() if r]
    named = [r for r in remotes if r == "upstream"]
    for r in remotes:
        if r not in named and url_repo(git("remote", "get-url", r, check=False)) == repo:
            named.append(r)
    for r in named:
        c = git("rev-parse", "--verify", "--quiet", "refs/remotes/%s/main^{commit}" % r, check=False).strip()
        if c:
            return c, "%s/main" % r
    url = upstream_url()
    if subprocess.run(["git", "-C", ROOT, "fetch", "--quiet", "--no-tags", url, "refs/heads/main"], capture_output=True).returncode == 0:
        c = git("rev-parse", "--verify", "--quiet", "FETCH_HEAD^{commit}", check=False).strip()
        if c:
            return c, "main of %s" % url
    return "", "no remote upstream with a main, and %s could not be fetched" % url


def fork_base(head):
    """(the merge-base of head with upstream's main, what it was taken from); ("", why) when there is none."""
    up, where = upstream_main()
    if not up:
        return "", where
    mb = git("merge-base", head, up, check=False).strip()
    return (mb, "the merge-base with " + where) if mb else ("", where + " shares no commit with " + head)


def alias_table():
    """blocks.pin [override_alias]: the folder name an override uses -> the stage path of that folder."""
    p = os.path.join(ROOT, "blocks.pin")
    return trx64cfg.toml_load(p).get("override_alias", {}) if os.path.exists(p) else {}


def lock_lines(text):
    """{stage path: (foundation file, sha256)} of a blocks.lock text."""
    res = {}
    for line in text.splitlines():
        f = line.split()
        if len(f) == 3 and not line.startswith("#"):
            res[f[0]] = (f[1], f[2])
    return res


def overrides():
    """{override path: (core id, stage path it replaces)} for every cores/<id>/override/<folder>/<path>."""
    al = alias_table()
    res = {}
    for f in git("ls-files", "cores").splitlines():
        m = re.match(r"^cores/([^/]+)/override/([^/]+)/(.+)$", f)
        if m:
            res[f] = (m.group(1), al.get(m.group(2), m.group(2)) + "/" + m.group(3))
    return res


def main(argv):
    up, fk, seeds = table()[1:]
    if argv[:1] == ["owner"]:
        for p in argv[1:]:
            print("%s %s" % (owner(p, up, fk), p))
        return 0
    base = head = mode = None
    strict = False
    i = 0
    while i < len(argv):
        a = argv[i]
        if a in ("--base", "--head", "--mode"):
            if i + 1 >= len(argv):
                raise SystemExit(__doc__)
            if a == "--base":
                base = argv[i + 1]
            elif a == "--head":
                head = argv[i + 1]
            else:
                mode = argv[i + 1]
            i += 2
        elif a == "--strict":
            strict = True
            i += 1
        else:
            raise SystemExit(__doc__)
    repo = table()[0]
    if mode is None:
        mode = "upstream" if this_repo().lower() == repo.lower() and not fork_cores() else "fork"
    if mode not in ("upstream", "fork"):
        raise SystemExit("--mode is upstream or fork")
    head = head or "HEAD"
    why = "--base"
    if base is None:
        if mode == "upstream":
            base = os.environ.get("BASE_SHA", "")
            if not commit_ok(base):
                # the first push of a branch has no `before` (all zeros): compare with upstream's main, so a branch that changes a seed is red on
                # its own run and not first on main after the merge (T321, core-example main run 50054844160)
                base, why = fork_base(head)
        else:
            base, why = fork_base(head)
    if not commit_ok(base):
        base = ""
    nobase = mode == "fork" and not base
    rows = [] if nobase else changes(base, head)
    if nobase:
        print("ownership: no base to compare %s against (%s), so the changed upstream paths are not listed (pass --base <rev> to compare "
              "with a revision)" % (head, why))
    elif mode == "fork":
        print("ownership: fork base %s, %s" % (base[:12], why))
    if not nobase:
        print("ownership: %s mode (this repository %s, upstream %s), %s..%s, %d paths changed"
              % (mode, this_repo() or "?", repo, (base or "root")[:12], head, len(rows)))
    if mode == "upstream":
        bad = []
        fz = frozen()
        for st, p, old in rows:
            for q in {p, old}:
                if owner(q, up, fk) == "fork" and st != "A" and q not in fz:   # a frozen seed is checked by its state below
                    bad.append("%s %s" % (st, q))
        for q, blob in sorted(fz.items()):
            now = git("rev-parse", "--verify", "--quiet", "%s:%s" % (head, q), check=False).strip()
            if now != blob:
                bad.append("%s %s" % ("D" if not now else "M", q))
        for b in sorted(set(bad)):
            print("RED upstream changed the fork path %s (a fork that changed it conflicts at the next merge; %s)"
                  % (b, "a seed keeps its frozen text, ci/upstream.toml frozen" if b.split(" ", 1)[1] in seeds else "ci/upstream.toml"))
        if bad:
            return 1
        print("ownership: green - no fork path changed (created: %d)" % sum(1 for st, p, _ in rows if st == "A" and owner(p, up, fk) == "fork"))
        return 0
    mine = sorted({p for st, p, old in rows for p in {p, old} if owner(p, up, fk) == "upstream"})
    for p in mine:
        print("upstream path changed by this fork: %s (the next upstream merge may conflict here)" % p)
    ov = overrides()
    for o, (cid, stage) in sorted(ov.items()):
        lock = "cores/%s/blocks.lock" % cid
        now = lock_lines(git("show", "%s:%s" % (head, lock), check=False)).get(stage)
        # the locked sha256 against its state when the override was last written: a change since then is the foundation's (a moved pin)
        moved = ""
        at = git("log", "-1", "--format=%H", head, "--", o, check=False).strip()
        was = lock_lines(git("show", "%s:%s" % (at, lock), check=False)).get(stage) if at else None
        if now and was and now[1] != was[1]:
            moved = " - THE FOUNDATION MOVED it since the override was written (%s; %s: %s -> %s): compare and update your override" % (
                at[:12], now[0], was[1][:12], now[1][:12])
        exists = "" if now else " - no such line in %s (it adds a file, or the file moved or left the lock)" % lock
        print("override %s shadows %s%s%s" % (o, stage if not now else "%s (%s)" % (stage, now[0]), exists, moved))
    if strict and mine:
        return 1
    print("ownership: %s, %d overrides" % ("upstream paths not compared" if nobase else "%d upstream paths changed" % len(mine), len(ov)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
