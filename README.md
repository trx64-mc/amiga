# Amiga 500 and Amiga 1200

Two cores for TRX64U MultiCore on the C64 Ultimate and the Ultimate 64 Elite II (XC7A50T or XC7A100T), in one repository:

| Core | Folder | ID register | Machine |
|---|---|---|---|
| Amiga (OCS/ECS, 68000) | `cores/amiga/` | `AMIG` | Amiga 500: Minimig-AGA chipset behind NanoMig's wrapper, Jorge Cwik's fx68k 68000 |
| Amiga 1200 (AGA, 68020) | `cores/amiga1200/` | `A120` | Amiga 1200: the same chipset in its AGA form, the TG68K kernel as 68020, an SD interface with IOB flops at 25 MHz |

Each core is a large core: its own bitstream, its own `.cor`, its own app. Each folder holds its own copy of what it needs
(the A1200's glue is a fork of the A500's); the driver of the shared folder, `cores/common/share_disk/`, is there once for both.

## New in 0.12.0

- **Apps on F6**: the core's menu has the page `Apps` as soon as an application with a page of its own is installed, for example the terminal (`terminal.u2a`). You add one in the File Browser of the host with **A** (MultiCore 0.4.1).
- **A USB stick comes back** after a failed transfer. Before, one failed read or write gave the stick up until a restart ([#575](https://github.com/Jondalar/TRX64U-MultiCore/issues/575)).
- **`SD` is on the screen only while an SD card is in.**
- **Amiga 500: shared folders and Fast RAM**: the processor made some accesses to the memory twice. A shared folder could hang ([#537](https://github.com/Jondalar/TRX64U-MultiCore/issues/537)) and programs in Fast RAM could crash ([#584](https://github.com/Jondalar/TRX64U-MultiCore/issues/584)).
- Built with SDK 0.13.0. New bitstreams for the Amiga 500; the Amiga 1200 has the bitstreams of 0.11.0.

## New in 0.11.0

- **Capture devices**: the HDMI vertical sync now starts together with the horizontal one. A tester's Elgato HD60+, which stayed black, shows both Amiga cores with it.
- **`Frame follow`**: the followed picture now has the standard line and frame length (a few lines outside the visible picture are one pixel longer). This is for capture cards that stayed black with `Frame follow` on ([#524](https://github.com/Jondalar/TRX64U-MultiCore/issues/524)); if yours still does, please write it there. After you switch it on, wait about 30 seconds before you judge the picture.
- **Sound on the optical S/PDIF output**, beside HDMI and the analogue output.
- **Case LEDs**: they show what you choose in F8 of the host (`LED 1`, `LED 2`, `LED 3`). These cores drive a drive lamp (a floppy motor runs or the hard disk is accessed), a hard disk lamp and the machine lamp, which is the Amiga's audio filter.
- **`Sync pause` and `Confirm time`** of the host are used by the core too, when you change the picture mode. The LED rows, `Sync pause` and `Confirm time` are set in MultiCore 0.4.1.
- **Kickstart versions**: the `Kickstart file` list names a known dump, and the host's ROM import (F8 System > `Cores and ROMs`, key **I**) finds a known dump under any file name. No file is refused for its checksum.
- **For scripts on the network**: the core describes status panels (floppy drives, hard disks, machine) and its own operations (mount and reset, create a blank HDF, insert the driver disk) to clients of its web interface.
- **Every Kickstart in the folder is found** ([#570](https://github.com/Jondalar/TRX64U-MultiCore/issues/570)): up to 32 files instead of the first 8, with long names too, and the menu says which file and which version runs.
- **The shared folder works with Workbench 1.3 and 2.0** too, not only with 2.1 and later: see [Workbench 1.3 and 2.0](#workbench-13-and-20).
- **Workbench 2.1 on Kickstart 2.04**: `Install` no longer says that the drawer `Devs/DOSDrivers` is missing ([#537](https://github.com/Jondalar/TRX64U-MultiCore/issues/537)). If your `Install` was refused with 0.10.0, choose
  `Insert driver disk` in the menu again and start `Install` from the new disk.
- `Insert driver disk` always makes the disk of the core that runs. Before, the disk of an older version could stay on the card.
- If the shared folder already works for you, for example with Workbench 3.1, you have to do nothing.
- **Bug report** in the core's F8 writes the report now. Before, it did nothing ([#563](https://github.com/Jondalar/TRX64U-MultiCore/issues/563)).
- Built with the TRX64 SDK 0.11.0.

## New in 0.10.0

- **For both FPGAs**: a release holds one file for a board with the XC7A50T (`amiga.cor`, `amiga1200.cor`) and one for a board with the XC7A100T (`amiga_100T.cor`, `amiga1200_100T.cor`), with the same version. F8 System of host 0.4.0 shows the board's FPGA. On the card the name is always `amiga.cor` or `amiga1200.cor`.
- **`Reset` and `Restart Core`** are the first two rows of F1. `Reset` resets the machine and loads the Kickstart again when you chose another one. `Restart Core` starts the core completely new, as from the host's menu: the core, the ROMs and the settings. The files in the media slots stay in. This needs MultiCore 0.4.0; an older host loads the ROMs again and resets the machine. The rows `Reset Amiga`, `Reload Kickstart, Reset` and `Restart core` (F8) are gone.
- **A web page for the running core**: open the board's address in a browser and enter the PIN of the host's page. The page shows the core's menu, media and settings. The PIN and the access key for scripts are the host's, one for all cores built with this change; host 0.4.0 sets them (F8, tab Network).
- **One MultiCore folder**: the core finds the library of the network drives in the MultiCore folder of host 0.4.0, no longer only in the flash.
- **Amiga 1200, faster with fast RAM**: the graphics and the sound wait less for the processor when a program uses fast RAM. Before, a busy game could run a few percent slow, with gaps in the sound. The gaps are gone in the game we tested (Pinball Fantasies); it still runs a little below full speed (49.1 to 49.8 of 50.08 pictures a second), so scrolling is not perfect yet.
- **`Frame follow`** (F5 Video) keeps the monitor's picture: small changes of the Amiga's rate no longer make the screen sync again.
- **Hard disks with Kickstart 1.3 and 2.04**: the core brings a hard disk driver for a Kickstart that has none of its own.

## What they are

The chipset (Agnus, Denise, Paula, Gary, Gayle, the CIAs) runs on the host's clock with a clock enable. Chip, slow and fast RAM, the Kickstart
and the frame buffers live in the DDR2. The picture goes to HDMI and to the A/V port through the host's frame buffer (the A500 writes RGB565,
the A1200 32-bit pixels). Floppies (ADF) and hard disks (HDF, or a folder mounted as a hard disk) are served by the app through the host's
SD/USB access. Keyboard, mouse and joysticks come from the C64U's USB and ports.

## Kickstart

Not in this repository, not in a `.cor`. Put the Kickstart files (`.rom`, 256 KB or 512 KB) in `roms/amiga/` on the stick, or in
`cores/amiga/roms/` / `cores/amiga1200/roms/` on the SD card; the setting `Kickstart file` picks one, `Auto` takes 1.3 first on the A500 and 3.1
first on the A1200. Both cores read the same files.

The core reads the version from inside the file, not from its name. The line below the setting says what runs, for example `In use: Kickstart1.3.rom (2.0)`: a file with 1.3 in its name that holds a 2.0. The setting lists up to 32 files, with
names of up to 127 characters; when some are not listed, the same line says how many. The ROM import of the host brings at most 8 Kickstarts into the folder of a core: copy more by hand.

## Settings and media

- Settings (F5): Kickstart file, Chip / Slow / Fast RAM, Chipset, Floppy drives, Floppy write protect, Real-time clock, `MiSTer crop` (Video page, below Picture), mouse sensitivity and
  acceleration, button map for port 2. `Reset` and `Restart Core` are the first rows of F1.
- `Load config...` starts the core completely new with the config's settings and media, as a start from the host menu. This needs MultiCore 0.4.0; an older host
  changes the media and resets the Amiga.
- Media: `.adf` into `DF0:` to `DF3:` (`Create blank ADF`), `.hdf` into `HD0:` to `HD2:`, or `Mount folder as HD0` to `HD2`, and the setting `Shared folder` (below).
- `Create blank HDF` at an empty hard disk slot makes a formatted, bootable hard disk image. Type name and size, `work 250MB` (10 MB to 4095 MB); without a
  size it gets 500 MB. Then mount it, and install Workbench on it. With a Kickstart 1.x it is smaller: see [Hard disks](#hard-disks-hd0-hd1-hd2).
- Screen modes: PAL and NTSC, interlaced screens woven, and the doubled modes of the monitor drivers (DBLPAL, DBLNTSC, Multiscan) up to 720 x 540 pixels.
- `Frame follow` (F5 Video, default `Off`): the HDMI picture runs at the Amiga's own rate, for example 1080p at 49.92 Hz, so scrolling has no repeated or dropped frame. The rate is steady: the lines and the pixel clock
  stay, only the length of the blanking follows. When a program makes the Amiga's frame a little longer or shorter (312 instead of 313 lines), the rate glides there in small steps and the screen keeps its picture.
  When the Amiga changes between PAL and NTSC the screen may sync again once, and after a start, a reset or the menu it can take up to 15 seconds until every frame
  is shown exactly once. Which HDMI mode follows what: 720p and 1080p at 50 Hz follow PAL and NTSC. 576p and 1280 x 1024 at 50 Hz follow PAL only, not NTSC. The modes at 60 Hz follow NTSC only, not PAL. What a mode
  cannot follow is shown as with `Off`.
- Picture place (PAL): the picture is centred after a reset and when the menu closes, and then stays. It moves by itself only when a screen would be cut
  off. If a low screen follows a high one and stands too high, open and close the menu once.

## Shared folder

A folder of the SD card, a USB stick or a network drive is a disk on the Workbench, named `Shared`. The Amiga looks into the real folder at every access: a file you copy into it by
FTP or from a PC is in the next listing, with no reset. Files go both ways. It needs Workbench 1.3 or later on a hard disk
(for 1.3 and 2.0 see [below](#workbench-13-and-20)).

1. **Make a copy of your hard disk image** (the `.hdf` file) and keep it. The next steps change that disk (three small files, or one file and five lines in a startup file), and with a copy nothing can go wrong for good.
2. Start the Amiga and wait for the Workbench. In the menu, F5, pick the folder in the row `Shared folder` (`Create folder here` makes a new one).
3. In the same menu, below it, choose `Insert driver disk`. The menu says which drive it is in. Close the menu: a disk `Shared folder` is on the Workbench.
4. Open that disk and double-click `Install`. The disk `Shared` appears at once, and from now on at every start. (To bring the driver up to date after an update of the core: `Insert driver disk` and `Install` once more.) Then eject the driver disk. (As after every write to a hard disk, wait a few seconds before you reset or switch off.)

`Remove` on the driver disk takes away again what `Install` wrote: with Workbench 2.1 and later `L/trxshare-handler`, `Devs/DOSDrivers/SHARE` and its icon. To stop sharing without removing anything, choose `No folder` in the menu:
the disk `Shared` goes, and it comes back with the next folder, both without a reset. On a real Amiga or in another emulator the driver does nothing and costs no time.

### Workbench 1.3 and 2.0

These systems have no drawer `Devs/DOSDrivers`. There `Install` writes the driver, `L/trxshare-handler`, and five lines at the top of a startup file: `S/User-Startup` when the startup sequence runs that
file (Workbench 2.04), otherwise `S/Startup-Sequence` (Workbench 1.3).

```
;BEGIN TRX64 shared folder
If EXISTS SYS:L/trxshare-handler
  SYS:L/trxshare-handler
EndIf
;END TRX64 shared folder
```

- `Remove` takes out exactly these lines, and the file is byte for byte what it was. `Install` once more adds nothing. You may move the five lines to another place in the file; keep them together.
- The startup file is not written in place: the new one is written beside it, read back and compared, and then the names change. If that fails, the old file is still there.
- **The power went away during `Install` or `Remove`, and now the Amiga starts into a bare CLI (a window with `1>`):** your startup file is complete, only its name is `Startup-Sequence.trx-old`. Type
  `Rename S:Startup-Sequence.trx-old TO S:Startup-Sequence`, wait until the hard disk is quiet, and reset. Or choose `Insert driver disk` in the menu, type `CD DF0:` and then `Install`: it gives the file
  its name back first. (`S/User-Startup` can have the same: the Amiga then starts, but without your own additions. `Install` or `Remove` repairs it.)
- If you wrote a new startup file after that, `Install` and `Remove` find two different files. They change neither, and ask you to keep the right one under the first name and to delete the other.
- The mountlist and `C:Mount` are not used. `Install` changes nothing, and says why, when the disk is full or write protected, when the startup file is protected or a link to another file, or when the Amiga was started from a floppy disk.
- Workbench 2.04 with a drawer `Devs/DOSDrivers` you made yourself: `Install` takes the way of 2.1 there, and if your startup file mounts nothing from that drawer, `Shared` is gone after a reset. Rename the drawer, then `Install`.
- What is different with 1.3:
  - The Workbench shows only files that have an icon. A file from a PC has none, so the window of `Shared` can look empty. Use the Shell or CLI: `Dir Shared:`, `Copy Shared:name TO SYS:`.
  - Names: a longer name than 30 characters in the shared folder is listed (`Dir` then prints its columns without a gap) and can be read, but AmigaDOS keeps only 30 on its own disks: the copy has a shorter
    name, and two names with the same first 30 characters become one file there. Give such files short names. (2.0 and later do the same with their own disks.)
  - Programs of 1.3 cannot be told about a changed file; open the window again, or list the folder again.
  - On a system disk without `C:If` and `C:EndIf` (they are on every Workbench disk) `Install` asks for them.

`Mount folder as HD0` is something else and stays as it is: it reads a folder once and shows it as a finished hard disk, so files that come later are not in it.

- To delete something on `Shared`, select it and take `Icons`, `Delete` in the Workbench's menu. A Trashcan belongs to its own disk; `Shared` has none.
- `MiSTer:` is another name of the shared folder, for programs written for MiSTer (AmigaVision). It is there with and without a folder; without one it is empty, and what is written to it is gone.
- Names are Latin-1 on the Amiga and UTF-8 on the medium; characters AmigaDOS or the medium cannot hold are written as FS-UAE writes them (`%2a`). A name that is not Latin-1, longer than 106 bytes or longer
  than 54 bytes in UTF-8 is not listed, nor is one with a `%` that stands for something else (`50%20off.txt`). At most 2048 entries of a folder are listed, 24 locks and 8 files are open at a time.
- Protection bits, comments and dates that the Amiga sets are not stored. The date of a file is in the listing, not where a file is looked at by its name.
- The disk shows the free space of the medium, at most 2 GB.
- While the stick or the network drive of the folder is not there, every access answers `No disk in drive`. A reset, also one made on the Amiga, writes back and closes every open file; so does another
  folder in the menu, and what programs still hold of the old one is an error then. `Return to host menu`, `Load config...` and power off write back first.
- A folder on an FTP host (`/FTP/...`) is read only, because FTP does not say whether a file arrived. Network drives (NFS, SMB) can be written.
- An image that is in a drive (`DF0:` to `HD2:`) cannot be deleted, renamed or overwritten through the shared folder, nor can what is in a folder mounted as a hard disk: `object is in use`.
- Hidden files of the medium are not listed; a folder that only holds such files cannot be deleted: `directory not empty`.

The driver is ours, after MiSTer's file system ([cores/common/share_disk](cores/common/share_disk), [vendor/misterfs/NOTICE](vendor/misterfs/NOTICE)); it talks through 8 KB of memory at `$DD4000`.
MiSTer's own driver works with these cores too. `tests/share/emu` runs the driver on a real Kickstart in an emulator; `safe.sh` there goes through
the commands that could lose a file, and `old.sh` through Install, the files and Remove with Kickstart 1.3 and 2.04. `tests/share/startup.sh` lets every step of the change of a startup file fail.

## Hard disks: HD0, HD1, HD2

Mount the images (`HD0` to `HD2`), then reset. There is nothing to install: no driver disk, no HDToolBox. Hard disks need Kickstart 1.3 or later; with 1.2 there are none.

- **Kickstart 1.3 and 2.04** have no driver for this hard disk hardware (it is the Amiga 600's and 1200's). The core brings one: [lide.device](https://github.com/LIV2/lide.device), shown to the Amiga
  as a ROM at `$F00000`. The disks are on the Workbench and boot, HD2 too. A Kickstart with a `scsi.device` of its own (2.05, 3.x for the A600 and A1200) starts as before, without it.
  A changed (custom) Kickstart that brings a hard disk driver of another name than `scsi.device` is not supported with hard disks: use an original one.
  `tests/hd/run.sh` boots Kickstart 1.3, 2.04 and 2.05 from such disks on a simulation of this gateware, and writes and reads files on each of them.
- **HDToolBox** says that there is no driver, because it looks for a `scsi.device`, and ours is called `lide.device`. It is not needed: an image of `Create blank HDF` is partitioned and formatted. To use it anyway
  (2.04 and later), start it as `HDToolBox lide.device`.
- **`Create blank HDF` with a Kickstart 1.x running** makes an image that 1.x can read: the old file system, 10 MB to 197 MB, in partitions of at most 50 MB (`DH0` to `DH3`; the old file system cannot hold more in one).
  `DH0` boots. Every later Kickstart reads such an image too. With 2.04 and later it is one partition with the fast file system, as before.
  The image is already formatted: mount it, reset, and it is on the Workbench. `Initialize` is not needed. It asks for one cylinder of the disk as chip RAM: 63 KB in an image of version 0.12.0 or later,
  504 KB in an older one, so with 512 KB chip RAM an older image answers `not enough memory`; such an image works as it is.
- **The image must be a whole hard disk, not a single partition.** A whole hard disk begins with a partition table (the RDB). A file with only one partition in it, as some emulators use, does not appear. Then make
  an image with `Create blank HDF` and copy the files into it, or make one with a tool that writes an RDB (HDToolBox, HDInstTools, or `rdbtool` of amitools on a PC).
- **An image made elsewhere** works with 1.x when its partitions use the old file system or when the image itself carries the fast one (HDToolBox and HDInstTools can put it there). Otherwise the partition
  is there, but `not a DOS disk`. `Mount folder as HD0` needs 2.04 or later.
- HD2 is on the second IDE connector, which the `scsi.device` of 2.05 and 3.x does not look at: there it needs `IDEFix97` or `AtapiMagic` on the Amiga, as on MiSTer.
- Many images say in their first block that no disk comes after them (every image made with amitools does, and one of a real Amiga's only disk), and AmigaOS then does not look for HD1. While another
  disk is mounted behind it, the core hides that note from the Amiga; the image is not changed. Mount the second disk, then reset.

## MiSTer crop

MiSTer cuts the Amiga's picture to the part a game draws and shows it as large as the screen allows. It is told how by a table of 64 records, one per screen mode, that
[AmigaVision](https://github.com/amigavision/AmigaVision) writes to `MiSTer:Amiga_vadjust.dat` when it starts and before each game. These cores take the table as it is written and keep it in memory.

- What you need: the driver of the shared folder on AmigaVision's system disk (steps 1, 3 and 4 above). A shared folder is not needed; with one, the file also lies in it, as any other file.
- Setting: F5 Video, `MiSTer crop`, `On` (the default) or `Off`. `Off`, no table yet, a table shorter than 1024 bytes, no record for the screen mode the Amiga is in, or a record of zeros: the whole
  picture, as without the feature.
- The cut follows the screen mode: when a game opens its screen, the record of that mode takes effect within a fraction of a second, and when the game ends and the Workbench
  comes back, the record of that mode does. A new table is taken at once. It stays until the Amiga writes or deletes it, or the core is restarted. A file that a PC puts into the folder
  does not crop; copy it to `MiSTer:Amiga_vadjust.dat` on the Amiga.
- The size on the screen is the largest whole number of pixels per low-resolution pixel and line that fits the HDMI mode (5 times at 1080p for 216 lines: 320 x 216 become
  1600 x 1080), as the `Scale` setting `Integer` says. `Fit` makes the cut as large as the screen's height allows, `Fill` stretches it across 720 buffer pixels and the
  full height. The 720 pixel wide picture buffer limits the scale: at 1080p a cut cannot be shown larger than 2.67 per buffer pixel (5.33 per low-resolution pixel).
- While there is a table, a PAL screen is always shown from the first of the picture's two places (the one a 256 line screen is centred in); the Amiga cannot read its
  screen mode and move the place at the same time. A mode without a record moves to the other place for a moment (a quarter of a second) when the mode changes.
- The console and the bug report carry one line for each decision: `[amiga] crop: mode 0011F5E4 (PAL lores), record found, window x 77 y 10, 80 cols 216 lines, shown 640 x 432 rows, screen 1600 x 1080 of 1920 x 1080`.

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
