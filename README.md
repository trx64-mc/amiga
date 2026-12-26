# Amiga 500 and Amiga 1200

Two cores for TRX64U MultiCore on the C64 Ultimate and the Ultimate 64 Elite II (XC7A50T), in one repository:

| Core | Folder | ID register | Machine |
|---|---|---|---|
| Amiga (OCS/ECS, 68000) | `cores/amiga/` | `AMIG` | Amiga 500: Minimig-AGA chipset behind NanoMig's wrapper, Jorge Cwik's fx68k 68000 |
| Amiga 1200 (AGA, 68020) | `cores/amiga1200/` | `A120` | Amiga 1200: the same chipset in its AGA form, the TG68K kernel as 68020, an SD interface with IOB flops at 25 MHz |

Each core is a large core: its own bitstream, its own `.cor`, its own app. The two share no files; each folder holds its own copy of what it
needs (the A1200's glue is a fork of the A500's).

## What they are

The chipset (Agnus, Denise, Paula, Gary, Gayle, the CIAs) runs on the host's clock with a clock enable. Chip, slow and fast RAM, the Kickstart
and the frame buffers live in the DDR2. The picture goes to HDMI and to the A/V port through the host's frame buffer (the A500 writes RGB565,
the A1200 32-bit pixels). Floppies (ADF) and hard disks (HDF, or a folder mounted as a hard disk) are served by the app through the host's
SD/USB access. Keyboard, mouse and joysticks come from the C64U's USB and ports.

## Kickstart

Not in this repository, not in a `.cor`. Put the Kickstart files (`.rom`, 256 KB or 512 KB) in `roms/amiga/` on the stick, or in
`cores/amiga/roms/` / `cores/amiga1200/roms/` on the SD card; the setting `Kickstart file` picks one, `Auto` takes 1.3 first on the A500 and 3.1
first on the A1200. Both cores read the same files.

## Settings and media

- Settings (F5): Kickstart file, Chip / Slow / Fast RAM, Chipset, Floppy drives, Floppy write protect, Real-time clock, mouse sensitivity and
  acceleration, button map for port 2. Reset rows: `Reset Amiga`, `Reload Kickstart, Reset`.
- Media: `.adf` into `DF0:` to `DF3:` (`Create blank ADF`), `.hdf` into `HD0:` to `HD2:`, or `Mount folder as HD0` to `HD2`.
- `Create blank HDF` at an empty hard disk slot makes a formatted, bootable hard disk image. Type name and size, `work 250MB` (10 MB to 4095 MB); without a
  size it gets 500 MB. Then mount it, and install Workbench on it.
- Screen modes: PAL and NTSC, interlaced screens woven, and the doubled modes of the monitor drivers (DBLPAL, DBLNTSC, Multiscan) up to 720 x 540 pixels.
- Picture place (PAL): the picture is centred after a reset and when the menu closes, and then stays. It moves by itself only when a screen would be cut
  off. If a low screen follows a high one and stands too high, open and close the menu once.

## Issues

Report problems with these cores in the [issues of TRX64U MultiCore](https://github.com/Jondalar/TRX64U-MultiCore/issues), not in this repository.

## Get it

The pipeline publishes `amiga.cor` and `amiga1200.cor` as the pre-release `<core>-<sha8>` of every push to `main`
([releases](https://github.com/trx64-mc/amiga/releases)). Copy them to `cores/` on the USB stick or the SD card and start them from the
MultiCore host menu. `manifest.json` and `SHA256SUMS` beside them give their SHA-256.

## Build

[BUILD.md](BUILD.md).

## Contribute

[CONTRIBUTING.md](CONTRIBUTING.md).

## Based on

Made from [trx64-mc/core-example](https://github.com/trx64-mc/core-example). Its guides for the pipeline are in [docs/upstream/](docs/upstream/).
Everything the bitstreams are built from is in this repository. The files of the cores come
from TRX64U MultiCore ([PROVENANCE.md](PROVENANCE.md)).

## Licence

GPL-3.0 ([LICENSE](LICENSE)). Files copied from elsewhere keep their own notices ([LICENSING.md](LICENSING.md),
[PROVENANCE.md](PROVENANCE.md), `cores/amiga/rtl/NOTICE`, `cores/amiga1200/rtl/NOTICE`).
