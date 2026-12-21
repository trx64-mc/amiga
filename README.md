# TRX64U-MC-CoreExample

The repository you fork to build a core of your own for TRX64U MultiCore on the C64 Ultimate and the Ultimate 64 Elite II (XC7A50T).

It holds one working core, `cores/example`: a test picture on HDMI and on the A/V port, its own menu app with one page that picks the
picture, network and file access on the USB stick and the SD card, and the way back to the host menu. Around it: the MultiCore host
files a core is built from (the foundation's blocks by `blocks.pin` and each core's `blocks.lock`), the SDK by pin (`sdk.pin`), the pipeline (`.github/workflows/`, `ci/`), the local build, the
templates of a self-hosted and of a rented Vivado runner, the release of the `.cor` into your own GitHub releases, the registry
step (the registry's checks on every build of `main`, publishing once you register), and two skills for Claude Code (`.claude/skills/`).

Every core of TRX64U MultiCore from 0.4.x is a large core: one full bitstream of the FPGA with the host's top and your machine,
started by the host menu and returning to it ([ADR-0065 of MultiCore](https://github.com/Jondalar/TRX64U-MultiCore/blob/main/docs/adr/0065-large-cores-only-from-0-4.md)).

## Fork it and make it your core

1. Fork this repository on GitHub (keep the name or not).
2. `python3 tools/new_core.py mycore --name "My Core"`: copies `cores/example` to `cores/mycore`, renames it, writes `trx64.toml`
   (`cores = ["mycore"]`) and renders `README.md`, `BUILD.md`, `CONTRIBUTING.md`, `PROVENANCE.md` and `LICENSING.md` for your core.
3. Commit and push. The pipeline lints, builds the app, and packs `mycore.cor` with the bitstream of the key of your gateware.
   A new fork has no Vivado (`trx64.toml` `[vivado] host = "none"`), so the first run is red with the message that the bitstream of
   your key is missing: build it once on your machine and publish it (`tools/build_local.sh mycore --publish`,
   [docs/upstream/build-local.md](docs/upstream/build-local.md)),
   or give the pipeline a Vivado ([docs/upstream/runner-local.md](docs/upstream/runner-local.md),
   [docs/upstream/runner-ephemeral.md](docs/upstream/runner-ephemeral.md)).
4. A push to `main` publishes the pre-release `mycore-<sha8>` with `mycore.cor`, `manifest.json`, `registry-entry.json` and
   `SHA256SUMS` in your releases.

The settings of the fork on GitHub (Actions, the environment `vivado`): [docs/upstream/fork.md](docs/upstream/fork.md).

## Build

On a Linux x86-64 machine with your own `vivado-env` image (Vivado 2024.1 is not redistributable:
[docs/upstream/runner-local.md](docs/upstream/runner-local.md#the-vivado-env-image)):

```
tools/build_local.sh mycore
```

builds the bitstream, the app and `mycore.cor`, and prints WNS, the `.cor`'s size and SHA-256. Details:
[docs/upstream/build-local.md](docs/upstream/build-local.md).

## Take upstream's updates

```
git remote add upstream https://github.com/Jondalar/TRX64U-MC-CoreExample.git
git fetch upstream --tags
git merge v<x.y.z>
```

Upstream changes only its own paths, your fork only its own ([ci/upstream.toml](ci/upstream.toml)), so the merge has no conflict: it
moves `sdk.pin`, `blocks.pin`, `ci/`, `tools/`, `.github/workflows/`, `docs/upstream/`, the skills and `cores/example/`, and none of
`trx64.toml`, `cores/<your core>/` or your documents. `python3 tools/check_ownership.py` lists what your fork changed of upstream's
paths and every override whose upstream file moved. Details: [docs/upstream/updates.md](docs/upstream/updates.md).

## Publish

The pipeline's pre-release is your core's delivery ([docs/upstream/releases.md](docs/upstream/releases.md)).

The board's F5 Download list comes from the registry [`trx64-mc/registry`](https://github.com/trx64-mc/registry): one entry per core, which
names a `.cor` of a full GitHub release by its SHA-256. Every build of `main` already runs the registry's checks on your `.cor`, as a dry run
that opens nothing. To publish, register once with `python3 tools/register.py`; it turns `[registry] publish` on in `trx64.toml`. From then
on every `v<x.y.z>` tag publishes your entry by itself ([docs/upstream/registry.md](docs/upstream/registry.md)). A core built without this
pipeline gets in by a pull request to the registry (the registry's README, "Publish a core").

## The guides

| Guide | What it covers |
|---|---|
| [docs/upstream/fork.md](docs/upstream/fork.md) | start a fork: `new_core.py`, the GitHub settings, the first run |
| [docs/upstream/layout.md](docs/upstream/layout.md) | the tree, who owns which path, `trx64.toml`, blocks and overrides |
| [docs/upstream/build-local.md](docs/upstream/build-local.md) | bitstream, app and `.cor` on your machine |
| [docs/upstream/pipeline.md](docs/upstream/pipeline.md) | the pipeline's lanes and steps, what each Vivado host does |
| [docs/upstream/runner-local.md](docs/upstream/runner-local.md) | Vivado host `local`: a self-hosted runner with your `vivado-env` image |
| [docs/upstream/runner-ephemeral.md](docs/upstream/runner-ephemeral.md) | Vivado host `ephemeral`: a rented server per run |
| [docs/upstream/updates.md](docs/upstream/updates.md) | taking upstream's releases; the SDK pin |
| [docs/upstream/releases.md](docs/upstream/releases.md) | the pre-release, its manifest, the cleanup |
| [docs/upstream/registry.md](docs/upstream/registry.md) | the registry: register once, the check of every build, publishing on a tag |
| [docs/upstream/example-core.md](docs/upstream/example-core.md) | how the example core works, gateware and app |
| [docs/upstream/upkeep.md](docs/upstream/upkeep.md) | how upstream itself follows TRX64U MultiCore |

## Claude Code

`.claude/skills/multicore-core/` is the skill for building a core with this repository: the large core, the blocks and overrides, the
app on the SDK, the pipeline, the releases. `.claude/skills/c64u-gateware/` is the C64U gateware skill of TRX64U MultiCore (Artix-7,
the board, proven RTL and Vivado practice). A fork inherits both with every merge.

## Licence

GPL-3.0 ([LICENSE](LICENSE)). Files copied from elsewhere keep their own notices ([LICENSING.md](LICENSING.md),
[PROVENANCE.md](PROVENANCE.md)).
