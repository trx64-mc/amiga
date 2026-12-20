# Contributing to TRX64U-MC-CoreExample

This repository is the blueprint that core repositories fork. Contributions from those forks are welcome (D13): what a fork learns
about the pipeline, the tools, the guides or the example comes back here by pull request.

- Open an issue first for anything larger than a fix, then a pull request against `main`.
- Change only upstream paths (`ci/upstream.toml`). A pull request that changes a fork path (`trx64.toml`, the five documents after
  their creation, `cores/<id>/` other than `example`) is red in lint: a fork that changed the same file would conflict at its next merge.
- Files that come from TRX64U MultiCore (`blocks/`, the copies that `tools/sync_manifest.toml` names; each folder's `FROM`) are changed
  in [Jondalar/TRX64U-MultiCore](https://github.com/Jondalar/TRX64U-MultiCore) and come here by `tools/sync_from_multicore.py`
  ([docs/upstream/upkeep.md](docs/upstream/upkeep.md)); `blocks/host/` and `blocks/contract/` are kept as of MultiCore 2fa7d7f0 since its
  T284 ([docs/upstream/layout.md](docs/upstream/layout.md), "Blocks"). `ci/ephemeral/` and `vivado/` come from the Kawari core; their `FROM` says so.
- A pull request runs on GitHub's runners only: lint, the app, the `.cor` with a published bitstream, the emulator round.
- Never commit a ROM, a disk image, a Kickstart, firmware or any file you may not distribute.
- Commits in English, small, one change each.

By sending a pull request you license your contribution under the GPL-3.0 ([LICENSING.md](LICENSING.md)).
