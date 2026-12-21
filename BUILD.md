# Build Amiga 500 and Amiga 1200

## On your machine

Linux on x86-64, docker, and your own `vivado-env:2024.1` image (Vivado 2024.1 is not redistributable:
[docs/upstream/runner-local.md](docs/upstream/runner-local.md#the-vivado-env-image)).

```
tools/build_local.sh amiga
tools/build_local.sh amiga1200
```

build the bitstream, the app and `build/<id>/<id>.cor` (`amiga.cor`, `amiga1200.cor`), and print WNS, the size and the SHA-256 of the `.cor`.
`--publish` (with `GITHUB_TOKEN`) also publishes the bitstream under its key, so the pipeline finds it. Details:
[docs/upstream/build-local.md](docs/upstream/build-local.md).

On macOS (arm64) without docker run only the lint (`ci/lint.sh tree`, `ci/lint.sh core:amiga`, `ci/lint.sh core:amiga1200`) and `tools/sdk_pin.py --fetch`; the app link
needs a RISC-V GCC with newlib or docker, Vivado needs Linux x86-64 ([docs/upstream/build-local.md](docs/upstream/build-local.md#what-runs-on-which-machine)).

## In the pipeline

Every push runs lint, the app, the `.cor` and the emulator round ([docs/upstream/pipeline.md](docs/upstream/pipeline.md)). Where
Vivado runs is `trx64.toml` `[vivado] host`: `none`, `local`, `ephemeral`, or `builder` (the maintainer's builder, for a repository it has a row for).

The pipeline runs on GitHub only ([docs/upstream/fork.md](https://github.com/trx64-mc/core-example/blob/main/docs/upstream/fork.md)).

## Without Vivado

`tools/pack_core.sh <id> --app-only` links the app. `ci/lint.sh core:<id>` checks the ports, the stage and the app against
the pinned SDK and runs the app's test units with the foundation's harness (`tools/harness.py`).

## Gateware notes

Every Verilog file of both cores is read as SystemVerilog (`sv = true` in `core.toml`). The files of `rtl` are listed in `core.toml` in the order MultiCore
read them; `cores/<id>/stage.toml` maps the shared host files to their place in the stage; the glue (`rtl/trx/`, `layer2_<id>.v`) is in the core's folder.
`tools/build_core.sh <id> --stage-only` writes the stage `build/<id>/stage` (MultiCore's tree shape) without Vivado.

## Benches

`cores/<id>/sim/` holds MultiCore's benches (iverilog, Verilator, GHDL), rewritten to read the stage. [cores/amiga/sim/README.md](cores/amiga/sim/README.md),
[cores/amiga1200/sim/README.md](cores/amiga1200/sim/README.md) say how to run one. They are not part of this repository's pipeline.
