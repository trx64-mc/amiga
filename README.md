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

- Settings (F5): Kickstart file, Chip / Slow / Fast RAM, Chipset, Floppy drives, Floppy write protect, Real-time clock, `MiSTer crop` (Video page, below Picture), mouse sensitivity and
  acceleration, button map for port 2. Reset rows: `Reset Amiga`, `Reload Kickstart, Reset`.
- Media: `.adf` into `DF0:` to `DF3:` (`Create blank ADF`), `.hdf` into `HD0:` to `HD2:`, or `Mount folder as HD0` to `HD2`, and the setting `Shared folder` (below).
- `Create blank HDF` at an empty hard disk slot makes a formatted, bootable hard disk image. Type name and size, `work 250MB` (10 MB to 4095 MB); without a
  size it gets 500 MB. Then mount it, and install Workbench on it.
- Screen modes: PAL and NTSC, interlaced screens woven, and the doubled modes of the monitor drivers (DBLPAL, DBLNTSC, Multiscan) up to 720 x 540 pixels.
- Picture place (PAL): the picture is centred after a reset and when the menu closes, and then stays. It moves by itself only when a screen would be cut
  off. If a low screen follows a high one and stands too high, open and close the menu once.

## Shared folder

MiSTer's way: a folder of the SD card, a USB stick or a network drive is a volume on the Amiga (`SHARE:`, named `MiSTer`) that looks into the real folder at every
access. A file that arrives by FTP or from a PC is in the next listing, with no reset and no new mount. (`Mount folder as HD0` stays as it is: it reads the folder once
and shows it as a finished hard disk, so later files are not in it.)

- Install the driver once. The core writes MiSTer's file system driver (unchanged, [vendor/misterfs/NOTICE](vendor/misterfs/NOTICE)) to `share-driver/` in its own folder
  on the stick at its first start. Mount that folder as a hard disk (`Mount folder as HD0`), boot the Amiga from another disk and copy `L/MiSTerFileSystem` to `SYS:L/`,
  `DEVS/dummy.device` and `DEVS/MountList` to `SYS:DEVS/`, `DEVS/DOSDrivers/SHARE` and `SHARE.info` to `SYS:DEVS/DOSDrivers/`, then reboot. `share-driver/README.txt` says the same.
- Use: F5, `Shared folder`: pick the folder. It is kept over a restart like every setting. `No folder` ends it (the default): the volume answers every access with
  `no disk in drive`, the Amiga does not wait. The same answer comes while the folder's stick or network drive is not there.
- Limits: names are Latin-1 on the Amiga, UTF-8 on the medium (characters AmigaDOS cannot hold, and `% \ * ? " | < > :` as FS-UAE writes them: `%2a`); a name that is not
  Latin-1, longer than 106 bytes or longer than 54 bytes in UTF-8 stays out of a listing. At most 2048 entries of a folder are listed, 24 locks and 8 files are open at a time.
  Protection bits and comments are answered, not stored. Dates of files are shown in the listing, not for a file opened by name. The free space is what the medium has free, all of the disk.
  A read or write that fails on the medium (a stick pulled) is a short read or write, not an error: the driver does not answer its caller after an error of those two.
  A reset of the Amiga, a restart of the core and a changed folder close every file and forget every lock.
  The window is 8 KB of block RAM at `$DD4000-$DD5FFF`; nothing else of `$DDxxxx` changes, and without the driver the Amiga never looks at it.

## MiSTer crop

MiSTer cuts the Amiga's picture to the part a game draws and shows it as large as the screen allows. It is told how by the file `Amiga_vadjust.dat` (or `Minimig_vadjust.dat`; 64 records of 16
bytes, one per screen mode). [AmigaVision](https://github.com/amigavision/AmigaVision) writes that file into the shared folder before it starts a game (its `avs-vadjust`
command, per game and per output size), and these cores read it the same way.

- Put the shared folder as above; `Amiga_vadjust.dat` lies in the folder itself, not in a subfolder. AmigaVision brings the file with its `SHARE:` setup; a file you
  made yourself works the same way.
- Setting: F5 Video, `MiSTer crop`, `On` (the default) or `Off`. `Off`, no shared folder, no file, a file shorter than 1024 bytes, no record for the screen mode the Amiga
  is in, or a record of zeros: the whole picture, as without the feature.
- The cut follows the screen mode: when a game opens its screen, the record of that mode takes effect within a fraction of a second, and when the game ends and the Workbench
  comes back, the record of that mode does. A changed file is taken at once when the Amiga wrote it, within three seconds when it was changed from outside.
- The size on the screen is the largest whole number of pixels per low-resolution pixel and line that fits the HDMI mode (5 times at 1080p for 216 lines: 320 x 216 become
  1600 x 1080), as the `Scale` setting `Integer` says. `Fit` makes the cut as large as the screen's height allows, `Fill` stretches it across 720 buffer pixels and the
  full height. The 720 pixel wide picture buffer limits the scale: at 1080p a cut cannot be shown larger than 2.67 per buffer pixel (5.33 per low-resolution pixel).
- While a file is in the folder, a PAL screen is always shown from the first of the picture's two places (the one a 256 line screen is centred in); the Amiga cannot read its
  screen mode and move the place at the same time. A mode without a record moves to the other place for a moment (a quarter of a second) when the mode changes.
- The console and the bug report carry one line for each decision: `[amiga] crop: mode 0011F5E4 (PAL lores), record found, window x 77 y 10, 80 cols 216 lines, shown 640 x 432 rows, screen 1600 x 1080 of 1920 x 1080`.

## Issues

Report problems with these cores in this repository's issues.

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
