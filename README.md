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
- Media: `.adf` into `DF0:` to `DF3:` (`Create blank ADF`), `.hdf` into `HD0:` to `HD2:`, or `Mount folder as HD0` to `HD2`, and the tasks `Choose shared folder` / `Eject shared folder` (below).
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
- Use: the task `Choose shared folder`: pick the folder (`Use this folder`; the text asked for after it is a folder below it, empty is the folder itself). It is no row beside HD0-HD2:
  the SDK's record holds seven media. `Eject shared folder` (listed while a folder is shared) and nothing is shared (the default): the volume answers every access with `no disk in drive`, the Amiga does not wait.
- Limits: names are Latin-1 on the Amiga, UTF-8 on the medium (characters AmigaDOS cannot hold, and `% \ * ? " | < > :` as FS-UAE writes them: `%2a`); a name that is not
  Latin-1, longer than 106 bytes or longer than 54 bytes in UTF-8 stays out of a listing. At most 2048 entries of a folder are listed, 24 locks and 8 files are open at a time.
  Protection bits and comments are answered, not stored. Dates of files are shown in the listing, not for a file opened by name. The free space is what the medium has free, all of the disk.
  A read or write that fails on the medium (a stick pulled) is a short read or write, not an error: the driver does not answer its caller after an error of those two.
  A reset of the Amiga, a restart of the core, an eject and a changed folder close every file and forget every lock. The folder is not stored over a restart of the core.
  The window is 8 KB of block RAM at `$DD4000-$DD5FFF`; nothing else of `$DDxxxx` changes, and without the driver the Amiga never looks at it.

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
