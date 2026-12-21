# Provenance

Where the files of TRX64U-MC-CoreExample come from. Each copied folder has a `FROM` with its source, commit, files and edits.

| Path | Source |
|---|---|
| the gateware blocks (not in this repository: `blocks.pin`, `cores/<id>/blocks.lock`) | [trx64-mc/sdk-foundation](https://github.com/trx64-mc/sdk-foundation) at the commit of `blocks.pin`, each file checked by its sha256 in the lock; each block's `block.toml` there names its origin. Staged at `vendor/gideon/`: Gideon Zweijtzer's [1541ultimate](https://github.com/GideonZ/1541ultimate); at `vendor/icepi/` and `host/hdmi_enc/`: [hdl-util/hdmi](https://github.com/hdl-util/hdmi) |
| `ci/code_hash.py`, `ci/codehash-requirements.txt`, `ci/install_codehash.sh`, `ci/emu_kit.sh`, `ci/ue2emu.sh`, `tools/ue2emu_core.py`, `tests/coreapp/emu/`, `docs/upstream/multicore/`, `.claude/skills/c64u-gateware/` | TRX64U MultiCore, by the same sync (`ci/FROM`, `tools/FROM`, ...) |
| `ci/ephemeral/` | the Kawari core (Jondalar/TRX64-Ultimate-Kawari) and TRX64-Ultimate (`snapshot.sh`): `ci/ephemeral/FROM` |
| `vivado/` | the Kawari core's recipe of the `vivado-env` image: `vivado/FROM` |
| `cores/example/` | written here after MultiCore's `ddt_novic` (frame writer) and its large cores (`vc20`, `pet`) |
| the pipeline (`.github/workflows/`, `ci/*.py`, `ci/lane.sh`, `ci/lint.sh`) | written here in the form of the Kawari core's pipeline (D4) |
| the SDK | not in git: `sdk.pin` names the release of TRX64U MultiCore and its SHA-256 |
| the build, simulation and emulator images | not in git: `ci/images.env` names `ghcr.io/jondalar/trx64u-build`, `-sim`, `-emu` by digest |
| the emulator's ROM folder | not in git: `ci/emu_kit.sh` fetches `roms/` of GideonZ/1541ultimate at a pinned commit in the run |

No ROM image file, disk image, Kickstart or firmware image is in this repository or in a `.cor` it publishes. One exception in
content: the host overlay's 8x8 font `host/mem/ovl_font8.mem` (staged from the foundation's block `host-platform/large-core-host`) is made from Gideon's GPL-3 `char_generator_rom_pkg.vhd` and holds
the glyphs of the C64 character set as hex text (MultiCore's `PROVENANCE.md` has the same row; licence in `LICENSING.md`).
