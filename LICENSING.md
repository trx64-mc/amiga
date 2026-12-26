# Licensing of Amiga 500 and Amiga 1200

This repository is licensed under the GNU General Public License version 3 ([LICENSE](LICENSE)), as TRX64U MultiCore and
[trx64-mc/core-example](https://github.com/trx64-mc/core-example) are.

Files copied from elsewhere keep their own notices:

| Files | Licence |
|---|---|
| `vendor/gideon/` | Gideon Zweijtzer's 1541ultimate: GPL-3.0 |
| `host/hdmi_enc/`, `vendor/icepi/` of the stage | hdl-util/hdmi: MIT or Apache-2.0 (the licence files beside them) |
| the other files `trx64.sources.toml` lists (each block of [trx64-mc/sdk-foundation](https://github.com/trx64-mc/sdk-foundation) names its licence in its `block.toml`), `ci/`, `tools/`, `tests/` | TRX64U MultiCore and [trx64-mc/core-example](https://github.com/trx64-mc/core-example): GPL-3.0 |
| `vendor/lide/` | lide.device, Matthew Harlum: GPL-2.0-only; its mounter (`3rdparty/mounter/`): BSD-2-Clause. A program for the emulated Amiga, not linked with the cores or the app |
| `cores/amiga/`, `cores/amiga1200/` | GPL-3.0 unless a file says otherwise |

Third-party gateware of the Amiga cores. It is stored in the tree, copied from the foundation's blocks
(details: [PROVENANCE.md](PROVENANCE.md), `cores/amiga/rtl/NOTICE`, `cores/amiga1200/rtl/NOTICE`; NanoMig's repository has no LICENSE file, the headers decide):

| Files | Licence |
|---|---|
| Minimig-AGA chipset (block `chipset-amiga-minimig`) | GPL v3 or later in most headers; about 40 files carry no licence text; `ide.v` BSD-3-clause (Alexey Melnikov) |
| `nanomig.v` (NanoMig wrapper, Till Harbaum et al.) | no licence text in the header |
| FX68K, Jorge Cwik (block `cpu-68000-fx68k`; `cores/amiga/rtl/src/fx68k/LICENSE`) | GPL v3 |
| TG68K kernel, Tobias Gubener (block `cpu-68020-tg68k`; `cores/amiga1200/sim/tg68k/TG68KdotC_Kernel.v`, the generated Verilog form, in the tree) | GNU Lesser General Public License v3 or later (the file headers) |

No Kickstart, Workbench or other ROM is in this repository. A `.cor` holds a bitstream made with AMD Vivado from these sources and an app
linked from the SDK of TRX64U MultiCore.
