# Upkeep: how upstream follows TRX64U MultiCore (D13, D15)

This page is for the maintainers of `trx64-mc/core-example` itself. A fork does not need it.

## What comes from MultiCore

`tools/sync_manifest.toml` names every file upstream takes from `Jondalar/TRX64U-MultiCore`:

- the copies: the code normaliser of the keys and the emulator scripts (`ci/`), `tools/ue2emu_core.py`, the emulator
  round (`tests/coreapp/emu/`), MultiCore's guides (`docs/upstream/multicore/`), the C64U gateware skill;
- the edits those copies get, each with the exact text it replaces.

## The sync

```
python3 tools/sync_from_multicore.py <MultiCore commit> [--multicore <checkout>]
```

copies the files at that commit, applies the edits and writes each folder's `FROM` (commit, files, edits). An edit whose text is not
there exactly once stops the sync: the source moved, renew the edit. `--check` writes nothing and exits 1 when a file would change.

The sync runs by hand. It copies no gateware: the blocks come from the foundation by `blocks.pin` and the per-core locks (below).

## The blocks pin

`blocks.pin` names the foundation commit; `cores/<id>/blocks.lock` names, per staged file, the foundation file and its sha256 ([layout.md](layout.md), "Blocks").
To follow the foundation:

```
python3 -I tools/blocks_pin.py move <foundation commit>
```

It downloads that commit's `blocks/` (cached by commit), rewrites the sha256 values of every core's lock and the commit of `blocks.pin`, and prints each changed
line; a lock line whose file is gone at that commit stops it and writes nothing. Commit the pin and the locks together; the pipeline then builds a new bitstream only
for a core whose locked file changed (its key hashes the lock). `tools/check_no_copies.py` (lint) refuses a tracked file that is a byte copy of a pinned block.

## The SDK pin

The SDK comes from [trx64-mc/sdk-foundation](https://github.com/trx64-mc/sdk-foundation). A tag `sdk-<version>` there publishes the release,
and its job `pin-push` commits `python3 tools/sdk_pin.py sdk-<version> --repository trx64-mc/sdk-foundation` to this repository's `main`
(the organization's GitHub App, `ci/sdk_pin_push.py` there; scenario S11). Without the App's key that job warns, and a maintainer runs the
same command and opens the pull request. Forks take the pin with their next merge of upstream.

## What is not synced

`ci/ephemeral/` and `vivado/` come from the Kawari core (their `FROM`); a fix goes there first and is copied by hand. Upstream's own
scripts (`ci/*.py`, `ci/lane.sh`, `ci/lint.sh`, `tools/*`, the workflows) are written here.

## Contributions from forks

Forks send what they learn about upstream's paths back by pull request (D13): Kawari first, then the TRX64U firmware, then new cores. A
change of a synced file goes to MultiCore, then comes here by the sync.

## Rules for upstream

- Never change a fork path (`ci/upstream.toml`; `tools/check_ownership.py` is red for it). A new key of `trx64.toml` gets a default in
  `tools/trx64cfg.py`.
- Never commit a ROM, a disk image, a Kickstart or a private file. Never copy Gideon's UltiSID, Copper, low-pass filter or sampler
  sources (the sync refuses their paths).
