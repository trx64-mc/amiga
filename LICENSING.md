# Licensing

TRX64U-MC-CoreExample is licensed under the GNU General Public License version 3 ([LICENSE](LICENSE)), as TRX64U MultiCore is (D14).

Files copied from elsewhere keep their own notices:

| Files | Licence |
|---|---|
| staged at `vendor/gideon/` (the foundation's `gideon-*` blocks, `blocks.lock`) | Gideon Zweijtzer's 1541ultimate: GPL-3.0 |
| staged at `host/mem/ovl_font8.mem`, `ovl_font12.mem` (the host overlay's fonts) | made from Gideon Zweijtzer's `char_generator_rom_pkg.vhd` and `font_pkg.vhd` (1541ultimate): GPL-3.0 (`vendor/gideon/LICENSE.txt` in the stage). `ovl_font8.mem` holds the glyphs of the C64 character set as hex text, as MultiCore's copy does |
| staged at `host/hdmi_enc/`, `vendor/icepi/` | hdl-util/hdmi: MIT or Apache-2.0 (`LICENSE-MIT`, `LICENSE-APACHE` beside them) |
| everything else | TRX64U MultiCore, the Kawari core, TRX64-Ultimate and this repository: GPL-3.0 |

A `.cor` holds a bitstream made with AMD Vivado from these sources and an app linked from the SDK of TRX64U MultiCore.
Vivado itself is AMD's and is not in this repository or in any image it names.
