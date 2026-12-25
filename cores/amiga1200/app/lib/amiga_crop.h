// T364: MiSTer's crop for the Amiga cores. AmigaVision writes `MiSTer:Amiga_vadjust.dat` (64 records of {mode, hpos, vpos, 0}, 1024 bytes) at its start, per game and per output size; the table is taken
// from the shared folder's window as it passes (amiga_share.h) and cuts the picture for the running screen mode; the window goes to the frame writer's crop registers and the layer shows the cut picture as large as MiSTer does. The rules are docs/crop.md.
// One source for both Amiga cores: cores/amiga/app/lib and cores/amiga1200/app/lib hold the same file.
#ifndef AMIGA_CROP_H
#define AMIGA_CROP_H

#include <stdint.h>

struct CoreCtx;

#define CROP_FILE "Amiga_vadjust.dat"           // <core name>_vadjust.dat in Main_MiSTer; AmigaVision runs the core under the name "Amiga" and writes this one
#define CROP_RECS 64

// The window of one record for a screen mode (docs/crop.md, "From a record to the window"). false: the record is no window (the whole picture shows).
struct CropWin {
    int skip_x, skip_y, cols, lines;      // the registers
    bool dbl;                             // crop_mode
    int w, rows;                          // the part the layer shows: w columns, rows rows (a line is two rows, in a doubled mode one)
    int L, R, T, B;                       // the record's signed numbers
};
bool crop_window(uint32_t key, uint32_t hpos, uint32_t vpos, bool dbl, CropWin *out);
// The first record of the 1024 bytes whose mode is `key` (key 0 is no mode); false: none.
bool crop_find(const uint8_t *table, uint32_t key, uint32_t *hpos, uint32_t *vpos);

// What the layer takes for a window on an output of fw x fh: the Scale in force for it (VID_SCALE_*) and the rows of the layout the SDK's Video lays the picture out for (Video::set_rows).
// The scale per buffer pixel is `units` / 2 (Integer: the largest whole number of lores pixels and lines that fits; a buffer line stands for half a line), 0: not a whole number.
struct CropFit {
    int scale_mode;
    uint32_t layout_rows;
    int units;
};
void crop_fit(int person, int w, int rows, int fw, int fh, CropFit *out);

// The core's registers (offsets in the core window) and the bits of its status.
struct CropSpec {
    uint32_t feat, feat_mask;             // FEATURES and its crop bit
    uint32_t stat_sel, stat_val;          // the selectable counter; 12 is the screen mode
    uint32_t status, dbl_mask, reset_mask;
    uint32_t skip_x, skip_y, crop_mode, cols, lines;    // 0D0 .. 0D7: lines' high byte (+1) commits
};

#define CROP_EVT_RELEASED 1               // the cut went away: the machine puts its own rows back (show_rows)

// One call per pass of the service loop: the table (null: there is none; `gen` changes with it), the screen mode, the window, the layer. Returns CROP_EVT_*.
int crop_poll(CoreCtx *c, const CropSpec &s, const uint8_t *table, uint32_t gen);
// Forgets the mode and the window (a test starts from here; the board's application keeps them for as long as it runs).
void crop_reset();
// The setting "MiSTer crop": 0 Off, 1 On.
void crop_set(CoreCtx *c, int on);
// While there is a table and the mode is looked at (a crop in force or being looked for) the machine's place bit `early` stays 0: it changes the vertical blanking and with it the mode's key.
bool crop_holds_early();
bool crop_in_force();                     // the layer shows a cut: the machine's own rows (show_rows) stay out of it

#endif
