# Provenance of Amiga 500 and Amiga 1200

Where the files of [trx64-mc/amiga](https://github.com/trx64-mc/amiga) come from.

| Path | Source |
|---|---|
| `cores/amiga/`, `cores/amiga1200/` | [Jondalar/TRX64U-MultiCore](https://github.com/Jondalar/TRX64U-MultiCore) at commit `e533da14072614975b01322ec6ce07dbc3b478c9` (T336 D7: a plain copy; the history stays in MultiCore). Details below |
| everything `ci/upstream.toml` gives to upstream | [trx64-mc/core-example](https://github.com/trx64-mc/core-example); a folder with a `FROM` names its own source, commit and edits |
| `host/`, `cores/common/`, `vendor/`, `contract/`, `tools/vivado_lib.tcl`, `cores/<id>/host/`, `cores/<id>/rtl/src/` and the other files `trx64.sources.toml` and `cores/<id>/trx64.sources.toml` list | copies from [trx64-mc/sdk-foundation](https://github.com/trx64-mc/sdk-foundation) (kit-0.1.0, commit `082106aa`; the files of the LEDs, the S/PDIF output and the SD port from kit-0.3.0). Those two files record block, original path and SHA-256 of every file; the files are this repository's and may be changed. The blocks are listed below |
| the SDK | not in git: `sdk.pin` names the release of TRX64U MultiCore and its SHA-256 |
| the build, simulation and emulator images | not in git: `ci/images.env` names them by digest |

## Files of the cores from MultiCore

Copies, not links. Each core's files are its own (T336 D11): a file both cores have is two copies, and no fork record is kept between them. MultiCore's
fork records (the A1200's `.diff` files next to the files it forked, its `tools/check_wrapper_fork.sh`, `tools/vendor_tg68k.sh`) are not carried; they stay in
MultiCore's history. The Minimig, NanoMig, fx68k and TG68K sources are copies of the blocks below.

| Path | Origin in MultiCore | Edits |
|---|---|---|
| `cores/amiga/layer2_amiga.v`, `rtl/trx/`, `rtl/tools/`, `rtl/src/fx68k/LICENSE`, `rtl/NOTICE`, `app/`, `logo/`, `sim/` | `cores/amiga/` (same paths; `rtl/trx/`, `rtl/tools/`, `rtl/NOTICE` as in `cores/amiga/rtl/`) | `trx_afifo` is `amiga_trx_afifo` (module, file and every use: the foundation's `cores/common/trx_engine.v` defines a module of the old name). The `NOTICE` is rewritten: it names the blocks, no longer says "partial bitstream", and no longer says `denise_colortable_ram_mf.v` is left out (the build reads it). Comments with MultiCore paths are corrected. `sim/`: see below |
| `cores/amiga1200/layer2_amiga1200.v` | MultiCore's `cores/amiga/layer2_amiga.v` with the A1200 defaults (`CHS_INIT` 16, `MEM_INIT` 3, `HDF_SECT` 1), which MultiCore's `core_sources.tcl` passed as generics | module and port list as the A500's; the defaults are in the file |
| `cores/amiga1200/rtl/*.v`, `rtl/trx/`, `rtl/NOTICE`, `app/`, `logo/`, `sim/` | `cores/amiga1200/` | as above. `amiga_input.v` and `amiga_eport.v` are the A1200's own copies |
| `cores/amiga1200/host/ultimate_sys.vhd`, `sd/sd_spi.vhd`, `sd_timing.xdc` | `cores/amiga1200/mono/host/ultimate_sys.vhd`, `cores/amiga1200/sd/` | the SD interface with IOB flops at 25 MHz (T149): it stands in for the foundation's `ultimate_sys.vhd`, `sd_spi.vhd` is read as part of the core. Comments name this repository's mechanism instead of MultiCore's `sd_mono.tcl` |
| `cores/<id>/core.toml`, `stage.toml` | written here from MultiCore's `mono/core.toml` and the files its build read | `sv = true` (every Verilog file of the Amiga is read as SystemVerilog, as MultiCore's build did), `layer2_extra = ["av_hs", "av_vs"]`, `rtl` in the order MultiCore's build read the files. `stage.toml` names, for the host files, `gideon_vhdl.tcl` and `overlay.v` of `variants/core-example` (they differ from MultiCore's only in the `$hd/` and `../cores/amiga/mono/host/` paths) |
| `cores/amiga1200/sim/app_regs.txt` | MultiCore `cores/amiga1200/app_regs.txt` | none; the bytes the application writes for the A1200, read by `cores/amiga/sim/run_cfg.sh` |
| `cores/<id>/rtl/trx/amiga_share.v` (A1200: `rtl/amiga_share.v`), `cores/<id>/app/lib/amiga_share.{cc,h}`, `tests/share/` | ours (T362). `amiga_share.cc` is a port of Main_MiSTer's `support/minimig/minimig_share.cpp` (GPL-3.0) onto the SDK's file services; the protocol is the driver's (`vendor/misterfs/`) |
| `vendor/misterfs/` | MiSTer-devel/Minimig-AGA_MiSTer `extra/` at commit `6488549b9d416e9ad18f5b485455cb59d1c94319`: `MiSTerFileSystem.c` and `messages.h`, unchanged, as the description of the driver's requests. [vendor/misterfs/NOTICE](vendor/misterfs/NOTICE) |
| `cores/common/share_disk/`, `tools/share_disk.py`, `cores/<id>/install_stage.py`, `tests/share/emu/` | ours (T362, T388). `handler.c` is MiSTer's driver written again (above). `bin/` holds the 68000 programs, built from the sources beside them by `tools/share_disk.py build`; record 8 of each `.cor` is the driver disk made of them |
| `vendor/lide/`, `tools/lide_rom.py` | [LIV2/lide.device](https://github.com/LIV2/lide.device) at commit `e0f840817f5d3ab1eb0d76f25ae4ca8c5d352941` (GPL-2.0-only; its mounter BSD-2-Clause), the files the driver is built from, changed for the cores' IDE ports ([vendor/lide/NOTICE](vendor/lide/NOTICE)). `bin/lide.rom` is built by our `tools/lide_rom.py`: the hard disk driver for a Kickstart without `scsi.device` (T370) |
| `cores/<id>/sim/stage.sh` | ours | prints the stage of a core (`tools/build_core.sh <id> --stage-only`), which has the shape of MultiCore's tree |
| `cores/<id>/sim/models/mig_ui_model.v` | MultiCore `host/sim/mig_ui_model.v` | the comment's path |
| `cores/<id>/sim/models/xilinx_models.v`, `ddr2_model.v` | MultiCore `designs/ddr2_test/sim/` | none |
| `cores/<id>/sim/models/avrgb/run_rq.sh`, `tb_avrgb_rq.v` | MultiCore `host/sim/avrgb/` | `run_rq.sh` reads the stage (`STAGE=`) instead of `host/`; the raster-path check reads the core's `core.toml` and the stage |
| `cores/amiga/sim/fb/ref_a500_0.8.0.v`, `ref_a1200_0.8.0.v` | this repository's `amiga_fb.v` of both cores at the tag `v0.8.0` | the module is renamed `amiga_fb_ref` |
| `cores/amiga1200/sim/tg68k/TG68KdotC_Kernel.v` | NanoMig's `sim/TG68KdotC_Kernel.v` (commit `a19604a1`), by way of MultiCore | none (LGPL, `cores/amiga1200/rtl/NOTICE`) |

## Upstream of the gateware

The blocks the cores were copied from (`trx64.sources.toml`, `cores/<id>/trx64.sources.toml`), all of [trx64-mc/sdk-foundation](https://github.com/trx64-mc/sdk-foundation); each block's
`block.toml` there names its origin and licence:

| Block | Core | What it is |
|---|---|---|
| `chipsets/chipset-amiga-minimig` | both | Minimig-AGA chipset and NanoMig wrapper ([MiSTle-Dev/NanoMig](https://github.com/MiSTle-Dev/NanoMig) `a19604a1`: Dennis van Weeren, Jakub Bednarski, Rok Krajnc, Alexey Melnikov, Tobias Gubener, Till Harbaum and others; GPL v3 or later in most headers, `ide.v` BSD-3-clause, about 40 files without licence text), with the A500 and A1200 variants |
| `cpus/cpu-68000-fx68k` | `amiga` | FX68K, Jorge Cwik, GPL v3 |
| `cpus/cpu-68020-tg68k` | `amiga1200` | TG68K kernel, Tobias Gubener (opencores), patches by MikeJ, Till Harbaum, Rok Krajnc and others, LGPL v3 or later; `tg68k_020.v` is ours |
| `host-platform/large-core-host`, `av-port`, `hdmi-hdl-util`, `vivado-build-lib`, `gideon-*` | both | the host files a large core is built with (Gideon Zweijtzer's [1541ultimate](https://github.com/GideonZ/1541ultimate), hdl-util/hdmi) |
| `host-platform/sd-slow` | `amiga` | the SD card port of the host files (`sd_port.vhd`); the A1200 keeps its own `sd_spi` |
| `trx-services/*`, `drives-and-buses/*`, `cpus/cpu-6502n-gideon`, `chipsets/chipset-c64`, `io-chips/io-via6522` | both | the TRX modules and the IEC / 1541 files the host's top reads |

No ROM, Kickstart, disk image or firmware image is in this repository or in a `.cor` it publishes.
