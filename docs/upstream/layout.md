# Layout, path ownership, the blocks pin and overrides

## The tree

| Path | Owner | What it holds |
|---|---|---|
| `.github/workflows/` | upstream | `pipeline.yml`, `matrix.yml`, `vivado-sweep.yml` ([pipeline.md](pipeline.md)) |
| `ci/` | upstream | the lane scripts, the dispatcher, the keys, the releases, `ci/ephemeral/` |
| `runners/local/`, `vivado/` | upstream | the self-hosted runner and the recipe of the `vivado-env` image |
| `blocks.pin` | upstream | the foundation commit the cores' locks name their files from, and the override folder names ([Blocks](#blocks)) |
| `sdk.pin` | upstream | the SDK release, with every hash ([updates.md](updates.md)) |
| `tools/` | upstream | `new_core.py`, the build, `blocks_pin.py`, `check_no_copies.py`, `sdk_pin.py`, `register.py`, `check_ownership.py`, the sync |
| `tests/` | upstream | the emulator round of a core lane |
| `cores/example/` | upstream | the example core with its own RTL (`rtl/`) and layer2 bench (`sim/l2/`): the files a new core copies ([example-core.md](example-core.md)) |
| `docs/upstream/` | upstream | these guides and the templates of the five documents |
| `.claude/skills/` | upstream | the MultiCore framework skill and the C64U gateware skill |
| `trx64.toml` | fork | the one configuration file |
| `cores/<id>/` | fork | your core: `core.toml`, `blocks.lock`, `layer2_<id>.v`, `rtl/` (your copies of the example's RTL), `sim/l2/`, `app/`, `override/` |
| `README.md`, `BUILD.md`, `CONTRIBUTING.md`, `PROVENANCE.md`, `LICENSING.md`, `docs/` outside `upstream/` | fork | your documents |

`ci/upstream.toml` is the table. The first pattern that matches a path decides; a path that no pattern matches is the fork's.
Upstream changes only upstream paths, and a fork changes only fork paths. Then a merge of an upstream tag has no conflict (D5).

`python3 tools/check_ownership.py` checks it:

- In upstream it is red for a commit that changes a fork path. Upstream creates the seeds once and never changes them.
- In a fork it lists every upstream path the fork changed since its merge-base with upstream's `main`, and every override whose upstream
  file moved. Those are the files that can conflict at the next merge. `--strict` makes such a change red; `ci/lint.sh tree` runs it without,
  so the list is a warning (on GitHub an annotation of the run, and the list in the run's summary), never a red lint. Upstream's `main` is the remote
  `upstream`, else a remote whose URL names upstream's repository (`ci/upstream.toml`), else it is fetched from GitHub (`[upstream] url` of `ci/upstream.toml`, default `https://github.com/<repository>.git`). Not a tag:
  a fork's own `v` tags share the namespace with upstream's (T321 S7).

## `trx64.toml`

Every value that differs between forks is in this file; no script holds one. A key you leave out takes its default
(`tools/trx64cfg.py`). `python3 tools/trx64cfg.py json` shows the whole configuration with the defaults. `check` finds an unknown key or a
wrong type.

| Section | Keys |
|---|---|
| `[fork]` | `name`, `cores` (the cores the pipeline builds) |
| `[releases]` | `repository` (empty: this repository), `tag_prefix`, `keep_prereleases`, `publish_refs` |
| `[vivado]` | `host` (`none`, `local`, `ephemeral`), `runner_label`, `image`, `approvers` (GitHub user ids), `timeout_minutes` |
| `[ephemeral]` | `types`, `locations`, `cap_minutes`, `snapshot_selector` |
| `[sdk]` | `release` (empty: `sdk.pin`; else an SDK release to try before you move the pin) |
| `[registry]` | `publish` (off until `tools/register.py`), `repository` (`trx64-mc/registry`), `maintainer`, `state`, `listed` (`hidden`, `test` or `stable`, default `stable`) |

## `core.toml`

One flat table per core: `id`, `name`, `short` (1 to 4 letters, digits, `+`, `/` or `.`: the `.cor`'s short name), `version`, `experimental`, `features`, `defs`, `rtl`, `icon`, and
`layer2_extra` when an override of the host top adds ports. The foundation files the gateware reads are not a key of this file: they are the lines of the
core's `blocks.lock` (below). A change in a foundation file the lock does not name does not move the core's bitstream key. An older `core.toml` may still
hold `blocks`; nothing reads it any more.

Four optional build keys, for a core that was built in MultiCore with these switches. All four are part of the bitstream key.

| Key | Default | Meaning |
|---|---|---|
| `vhdl2008` | `false` | `true`: every `.vhd` file of `rtl` is read with `read_vhdl -vhdl2008 -library work`. |
| `sv` | `false` | `true`: every `.v` file of `rtl` and the core's `layer2_<id>.v` are read with `read_verilog -sv` (a `.sv` file always is). |
| `include_dirs` | `[]` | Directories relative to `cores/<id>/`, passed to `synth_design -include_dirs` (as absolute paths of the stage). |
| `data_files` | `[]` | Files relative to `cores/<id>/`, copied into `host/` of the stage, which is Vivado's working directory (for a `$readmemh`). Two files may not share a name, and none may replace a host file. |

A path stays inside `cores/<id>/`, exists, has no `..`, uses only `A-Z a-z 0-9 . _ + / -`, and is not under `app/`, `sim/`, `override/` or `logo/` (not staged, or moves no key). `include_dirs = ["."]` is the core folder itself. A wrong value stops
the build with a message that names `core.toml` and the key.

Two optional install keys, for the files a core writes into its folder on the stick: record 8 of the `.cor` (what the base does with it:
[multicore/core-guide.md](multicore/core-guide.md), the `.cor`). A core sets one of the two, never both: the SDK's `cor_pack.py` packs one
folder, and the script owns the folder it writes.

| Key | Meaning |
|---|---|
| `install_dir` | A committed folder relative to `cores/<id>/` (MultiCore's key of the same name). Its files go into the `.cor` at their path below it. |
| `install_stage` | A script relative to `cores/<id>/`. `tools/pack_core.sh` empties `build/<id>/files`, runs `python3 -I cores/<id>/<script> <id> build/<id>/files` from the repository's root, and packs what the script wrote there. A script that ships committed files too copies them itself. |

The path follows the rule of the build keys (inside `cores/<id>/`, exists, no `..`, the same characters, not under `app/`, `sim/`, `override/`
or `logo/`). Record 8 is packaging, not gateware: the install folder and the script move no bitstream key (`ci/keys.py` leaves them out), so
`install_dir` is not the core folder itself and neither key may hold a file of `rtl`, `include_dirs` or `data_files`. A change in them reaches
the `.cor` of the next run, which packs every core anew (a push that changes only `.md` files starts no run). Without either key the `.cor`
has no record 8, as before. MultiCore's `install_old` (earlier shipped versions a file may replace) is not read here.

## Blocks

The gateware building blocks are the foundation's ([trx64-mc/sdk-foundation](https://github.com/trx64-mc/sdk-foundation), `blocks/<group>/<block>/`), not
copies in this repository (T334 D6). Two kinds of file name them:

- `blocks.pin` at the root: the foundation repository and the commit. `tools/blocks_pin.py fetch` downloads `blocks/` of that commit
  (`codeload.github.com/<repository>/tar.gz/<commit>`) once into `build/foundation/<commit>/`, or into `$TRX_FOUNDATION_CACHE`; a build needs the
  network the first time a commit is used, and not again.
- `cores/<id>/blocks.lock`: one line per staged file, `<stage path>  <foundation file>  <sha256>`, sorted by stage path. The place of a file is the
  core's, not the block's: the same foundation file lies at different paths in different cores. The sha256 is what the stage must hold: a fetched file
  that differs stops the build (`tools/build_core.sh` calls `tools/blocks_pin.py stage`, exit 1 naming the line).

The stage has MultiCore's tree shape, so the staged files keep their relative paths and need no edit (`host/`, `cores/common/`, `vendor/gideon/`,
`vendor/icepi/`, `tools/`, and `contract/` with the 247 ports of `layer2` and their version, which `tools/layer2_ports.py` reads through the lock).
A core's `rtl` list in `core.toml` names the core's own RTL files (paths relative to `cores/<id>/`), read after `layer2_<id>.v`; a core's `sim/` is not
staged and moves no key.

**Moving the pin.** `python3 -I tools/blocks_pin.py move <commit>` fetches that commit, re-hashes the file of every lock line of every core, rewrites
the sha256 values and the commit of `blocks.pin`, and prints each changed line. A file missing at that commit stops it and writes nothing. A core's key
hashes its lock, so it moves only for a core whose locked file changed. `tools/blocks_pin.py lock <id>` makes the first lock from a `blocks/` tree
(matching files by sha256); a new core takes the example's lock with the rest of `cores/example/` (`tools/new_core.py`).

**No copies.** `tools/check_no_copies.py` (in lint) is red for a tracked file that is a byte copy of a file of the pinned foundation's `blocks/`
(files named `LICENSE*`, `COPYING*`, `NOTICE*`, files under 64 bytes and `build/` are skipped). A file that must differ is an override.

The register block, the frame writer, the raster and the picture of the example are not blocks: they are the example's own files,
`cores/example/rtl/`, and a core of your own owns its copies ([example-core.md](example-core.md), [core-guide.md](core-guide.md)). Until v0.1.2
they were `blocks/ddt/`, and until the blocks pin all blocks were copies of MultiCore files in `blocks/` ([updates.md](updates.md)).

The folder names an override uses, and the stage path of each, are `blocks.pin` `[override_alias]`:

| Folder | Stage path | What it is |
|---|---|---|
| `host` | `host/` | the host top, HDMI, the A/V port, DDR2, the RISC-V system and its boot ROM (the core's), USB, network, buttons, the ICAP loader, the pins |
| `common` | `cores/common/` | the TRX register files, the IEC bus, the drive the host's system instantiates, the A/V port encoder |
| `gideon` | `vendor/gideon/` | the parts of Gideon's 1541ultimate tree the host reads |
| `icepi` | `vendor/icepi/` | the third-party files the host reads |
| `tools` | `tools/` | `vivado_lib.tcl` and the like |

**The boot ROM.** `host/bootrom_pkg.vhd` is the file the lock line names: today the foundation's `variants/vc20/bootrom_pkg.vhd`, the host ROM of MultiCore
0.3.5. A core that needs another ROM puts it in `cores/<id>/override/host/bootrom_pkg.vhd` (or has its lock line name another foundation file). The ROMs
are described in [the MultiCore guide](multicore/core-guide.md), section 5.

## Overrides (D6)

A core that must change a staged foundation file puts its version in `cores/<id>/override/<folder>/<path>` (`<folder>` is one of the table above). The build copies it
over the staged file and prints one line for it (a note when the lock has no file at that path: the override adds one). The override is part of the core's bitstream key.

When the foundation changes the file under your override (a `blocks_pin.py move` rewrites its lock line), your version stays in the build. `tools/check_ownership.py` in your fork names the
override, the foundation file it shadows and the lock line whose sha256 moved since the override was written. Compare the two and carry the change into your override, or keep yours.

An override of `host/top.v` that adds ports to `layer2` lists them in `core.toml` `layer2_extra`.
