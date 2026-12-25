# The crop window and MiSTer's `Amiga_vadjust.dat`

What the gateware of both cores offers, and how a record of MiSTer's file becomes the window. Register offsets are in the application's core window (0x101A0000).

## Registers

| Offset | Name | |
|---|---|---|
| `00C` b6 | FEATURES `crop` | 1: the registers below and the screen mode (STAT_SEL 12) are there |
| `0D0`-`0D1` | `skip_x` (W, 9 bit) | pixels after the horizontal blanking; a pixel is 2 ticks of 28 MHz, in a doubled mode 1 tick. Power-up 36 |
| `0D2` | `skip_y` (W, 8 bit) | lines after the vertical blanking. Power-up 10 |
| `0D3` b0 | `crop_mode` (W) | 1: the window also counts in a doubled mode (DBLPAL, DBLNTSC, Multiscan); 0: there the gateware places the picture by itself (720 x 540). Power-up 0 |
| `0D4` | `cols` (W, 7 bit) | width in units of 8 pixels, at most 90; 0 = a black picture. Power-up 90 |
| `0D6`-`0D7` | `lines` (W, 10 bit) | lines of a field, at most 270; in a doubled mode rows, at most 540. Power-up 270 |
| `0B8`, `0BC`-`0BF` | STAT_SEL = 12, STAT_VAL | the screen mode: the key of a record |

- **Write `0D7` last, always.** The write of `0D7` hands the whole window over; the others only store. The frame writer takes a window where a frame starts (an interlaced pair: its first field), never inside one.
- The window lies at the top left of the 720 x 540 buffer. A line is two rows (interlace: one row of each field), in a doubled mode one row. Everything outside the window is black, also after a change of the window:
  the application clears nothing.
- A limit that is too large is cut to the maximum; a window that reaches past the picture is filled up with black.

## The screen mode

`STAT_VAL` with STAT_SEL 12 is the word MiSTer's `Main_MiSTer` builds as `scr_hsize | scr_vsize << 12 | (res & 0xFF) << 24` and compares with `mode` of a record:

- b11:0 `N`: ticks of 28 MHz from the end to the start of the horizontal blanking (15 kHz modes: 1508 = `5E4`).
- b23:12 `V`: lines from the end to the start of the vertical blanking; in an interlaced screen the sum of both fields (PAL 287 or 286, interlaced 573 or 572; NTSC 242 or 241, interlaced 483 or 482).
- b25:24: {superhires, hires}. `0011F5E4` is a PAL screen in lores.

It changes once a frame at most. The statistics select it, so write STAT_SEL before each look, read the four bytes twice and take them when both readings agree. The value stands for a picture that begins after the
vertical blanking: LACE_CFG b2 (`early`) has to be 0 while the crop is on, it makes the vertical blanking one line long and `V` with it.

## From a record to the window

A record is four little-endian 32-bit words {`mode`, `hpos`, `vpos`, 0}; the file has 64 of them. The first record whose `mode` equals the screen mode counts.

    sx(v) = the low 12 bits of v as a signed number
    L = sx(hpos >> 16), R = sx(hpos)      T = sx(vpos >> 16), B = sx(vpos)
    dbl = STATUS b7;  lace = !dbl && V > 400
    F = lace ? (V + 1) / 2 : V            lines of one field

MiSTer shows the samples (ticks) `L` to `N + R - 1` counted from the end of the horizontal blanking and the lines `T` to `E - 1` counted from the end of the vertical blanking; negative values reach into the blanking and are black there.

    E = B < 0 ? F + B : B == 0 ? F : B - blank      blank = lines of the vertical blanking (PAL 26, NTSC 21); no record of AmigaVision has B > 0

Columns. The capture has `P` pixels a line: pixel `p` is the samples `2p + 1`, `2p + 2`, in a doubled mode the sample `p + 1`. Integer divisions, all values not negative:

    15 kHz:   P = (N - 1) / 2    p0 = max(0, L) / 2        p1 = min(P, (N + R) / 2)
    doubled:  P = N - 1          p0 = max(0, L - 1)        p1 = min(P, N + R - 1)
    w = p1 - p0;  if (w > 720) { p0 += (w - 720) / 2; w = 720; }
    skip_x = p0;  cols = (w + 7) / 8

Lines. The line in which the vertical blanking ends (line 0) is not captured:

    skip_y = max(1, T) - 1
    lines  = min(dbl ? 540 : 270, min(E, F) - max(1, T))
    crop_mode = dbl

A record with `w < 8`, `lines < 1`, `skip_x > 511` or `skip_y > 255` is no window: show the whole picture (the power-up values). So is a record whose `hpos` and `vpos` are both 0: MiSTer sends zeros as "no adjustment" (`UIO_SET_VPOS`).

The layer shows `w` columns and `h = dbl ? lines : 2 * lines` rows from the top left of the buffer. MiSTer's rectangle at the height `OH` of the output has square lores pixels:

    out(s) = s * OH / (4 * (E - T)) for s samples; doubled modes: s * OH / (E - T)
    MiSTer's rectangle is out(N + R - L) wide; the part in the buffer is out(w * (dbl ? 1 : 2)) wide and begins out(p0 * (dbl ? 1 : 2) - L) right of its left edge; the rest of it is black.

Examples (AmigaVision, `build/make_vadjust.py`):

| Record | L, R, T, B | Window |
|---|---|---|
| `0011F5E4`, PAL, default | -52, 40, 11, -6 | w 720 from 16, 270 lines from skip 10; in 1080 rows 1440 x 1080 inside 1600 x 1080 |
| `000F25E4`, NTSC, scale 5 | 164, -64, 16, -10 | w 640 from 82, 216 lines from skip 15; 320 x 216 to 1600 x 1080 |
| `021C8310`, DBLNTSC | 145, 1, 12, -12 | doubled, w 639 from 144, 432 lines from skip 11 |

The pixel grid is right to one pixel: which half of a hires pixel MiSTer's first sample is depends on its video output.

## The application (amiga_crop.cc, one source for both cores)

- The table is what the Amiga writes to `Amiga_vadjust.dat` (the name AmigaVision writes) or `Minimig_vadjust.dat` in the root of the shared folder, `MiSTer:`. `amiga_share.cc` takes the bytes out of the
  shared folder's window as the writes pass, hands them over when the file is closed (1024 bytes; a longer file: the first 1024; a shorter one: no table) and counts a generation. No file is read from a
  medium. Without a shared folder, and with one whose medium refuses the file, the write ends well and the table is there all the same.
- It stays until the next write, until the Amiga deletes the file, or until the core is restarted: not a reset, not another folder. AmigaVision writes it at every start, so nothing is read back.
- The mode is read through STAT_SEL 12 every 50 ms, four bytes twice equal, and taken when two looks agree. A new mode puts the application in a probe: `LACE_CFG` b2 (`early`) is 0 (it changes the vertical blanking and the key),
  after 120 ms and two equal looks the record is looked up. Found: the window is written (the high byte of lines last) and the layer is cut; not found: the power-up window, the layer as before, `early` as the picture's place
  logic wants it, and the mode as seen then is the one to watch.
- The layer. The SDK's Video lays the whole 720-wide buffer out and shows a part of it at the layout's scale. The application chooses the layout's rows (`Video::set_rows`) and the Scale in force (`set_scale_mode`) so
  that the scale per buffer pixel is `n / 2` for the largest whole `n` with `w * n <= 2 * fw`, `rows * n <= 2 * fh`, `720 * n <= 2 * fw` (a buffer line stands for half a line; the last is the layout's width), by Fit on
  720 x `2 * fh / n` rows (at most 540); Scale = Fit lays out 720 x `rows` (fit to the height), Fill likewise with the layout's own scale across and `fh / rows` down. 640 x 432 on 1080p: n = 5, 1600 x 1080.
