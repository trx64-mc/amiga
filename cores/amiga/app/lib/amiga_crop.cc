// T364: MiSTer's crop for the Amiga cores, see amiga_crop.h. The rules of the window are docs/crop.md; the reader follows Main_MiSTer's minimig_adjust_vsize (support/minimig/minimig_config.cpp, GPL-3.0):
// the file is read again at every change of the screen mode, a record is found by `mode`, no record means the whole picture.
#include "amiga_crop.h"
#include "amiga_share.h"
#include "ctx.h"
#include "video.h"
#include "videomode.h"
#include "picture.h"
#include <stdio.h>
#include <string.h>

// ---- the rules (pure) -----------------------------------------------------------------------------------------------------------------------
static int sx12(uint32_t v)
{
    const int x = (int)(v & 0xFFF);
    return x >= 0x800 ? x - 0x1000 : x;
}

static uint32_t le32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static int imin(int a, int b) { return a < b ? a : b; }
static int imax(int a, int b) { return a > b ? a : b; }

bool crop_window(uint32_t key, uint32_t hpos, uint32_t vpos, bool dbl, CropWin *o)
{
    if (!hpos && !vpos) {
        return false;                                     // a record of zeros is MiSTer's "no adjustment" (UIO_SET_VPOS 0): the whole picture
    }
    const int N = (int)(key & 0xFFF), V = (int)((key >> 12) & 0xFFF);
    const int L = sx12(hpos >> 16), R = sx12(hpos), T = sx12(vpos >> 16), B = sx12(vpos);
    const bool lace = !dbl && V > 400;
    const int F = lace ? (V + 1) / 2 : V;                 // the lines of one field
    const int blank = F >= 270 ? 26 : 21;                 // PAL, NTSC
    const int E = B < 0 ? F + B : B == 0 ? F : B - blank;
    int p0, p1;
    if (dbl) {
        const int P = N - 1, t = N + R - 1;
        p0 = imax(0, L - 1);
        p1 = imin(P, t < 0 ? 0 : t);
    } else {
        const int P = (N - 1) / 2, t = N + R;
        p0 = imax(0, L) / 2;
        p1 = imin(P, t < 0 ? 0 : t / 2);
    }
    int w = p1 - p0;
    if (w > 720) {
        p0 += (w - 720) / 2;
        w = 720;
    }
    const int top = imax(1, T);
    const int lines = imin(dbl ? 540 : 270, imin(E, F) - top);
    const int skip_y = top - 1;
    if (w < 8 || lines < 1 || p0 > 511 || skip_y > 255) {
        return false;
    }
    o->skip_x = p0;
    o->skip_y = skip_y;
    o->cols = (w + 7) / 8;
    o->lines = lines;
    o->dbl = dbl;
    o->w = w;
    o->rows = dbl ? lines : 2 * lines;
    o->L = L; o->R = R; o->T = T; o->B = B;
    return true;
}

bool crop_find(const uint8_t *file, uint32_t key, uint32_t *hpos, uint32_t *vpos)
{
    if (!key) {
        return false;                                     // MiSTer takes no action for mode 0
    }
    for (int i = 0; i < CROP_RECS; i++) {
        const uint8_t *r = file + 16 * i;
        if (le32(r) == key) {
            *hpos = le32(r + 4);
            *vpos = le32(r + 8);
            return true;
        }
    }
    return false;
}

// The SDK's Video lays the whole 720-wide buffer out and shows a part of it at the layout's scale (output size / layout size); the layout's rows are the one thing an application can choose (set_rows),
// the scale is then the Fit of 720 x rows into the frame (fh / rows, at most fw / 720) or, with Scale = Fill, fw / 720 across and fh / rows down. Integer cannot give half steps, so the layout is chosen
// for the scale the window needs and Fit is put in force: a buffer line stands for half a line, so the scale is n / 2 per buffer pixel for the largest whole n lores pixels and lines that fit.
void crop_fit(int person, int w, int rows, int fw, int fh, CropFit *o)
{
    o->scale_mode = person;
    o->layout_rows = (uint32_t)rows;
    o->units = 0;
    if (person != VID_SCALE_INTEGER) {
        if (person == VID_SCALE_FIT) {
            o->scale_mode = VID_SCALE_FIT;
        }
        return;
    }
    o->scale_mode = VID_SCALE_FIT;
    int n = imin(2 * fw / w, imin(2 * fh / rows, 2 * fw / 720));      // w, rows and the buffer's width times n / 2 have to fit; 720: the layout's own width limits the SDK's scale
    if (n < 1) {
        return;                                                       // not even half a step fits: Fit shows it as it can
    }
    int h = 2 * fh / n;
    if (h > 540) {
        h = 540;                                                      // the descriptor's height is the most set_rows takes
    }
    if (h < rows) {
        h = rows;
    }
    o->layout_rows = (uint32_t)h;
    o->units = n;
}

// ---- the service ------------------------------------------------------------------------------------------------------------------------------
namespace {
enum { S_IDLE, S_PROBE, S_FORCE, S_REL };
enum { F_NONE, F_BROKEN, F_OK };
const uint32_t LOOK_MS = 50, SETTLE_MS = 120, FILE_MS = 3000, GEN_MS = 100, SIG_MS = 100;

struct Sig {
    int fw, fh, person, w, rows;
    bool operator!=(const Sig &o) const { return fw != o.fw || fh != o.fh || person != o.person || w != o.w || rows != o.rows; }
};

struct State {
    int enabled = 1;
    int s = S_IDLE;
    uint8_t file[CROP_BYTES];
    int fstate = F_NONE;
    bool have_file_state = false, reload = true;
    uint32_t f_ms = 0, f_gen = 0, gen_ms = 0;
    char f_root[FS_PATH_MAX];
    uint32_t look_ms = 0, enter_ms = 0, sig_ms = 0;
    uint32_t prev = 0;
    int stable = 0;
    bool file_changed = false;
    uint32_t key = 0;                        // FORCE: the mode the window is for; REL: the mode seen after the release
    bool rel_have = false;
    bool regs = false, layer = false;        // the registers hold a window, the layer holds a view
    CropWin win;
    Sig sig;
    char text[200];
};
State g;

void say(uint32_t key, bool dbl, const char *rec, const CropWin *w, CoreCtx *c)
{
    const int res = (int)((key >> 24) & 3), V = (int)((key >> 12) & 0xFFF);
    const bool lace = !dbl && V > 400;
    const int F = lace ? (V + 1) / 2 : V;
    char mode[48];
    snprintf(mode, sizeof(mode), "%s %s%s", dbl ? "doubled" : F >= 270 ? "PAL" : "NTSC", res == 0 ? "lores" : res == 1 ? "hires" : "superhires", lace ? " laced" : "");
    int x = 0, y = 0, ow = 0, oh = 0, aw = 0, ah = 0;
    const bool out = c->video && c->video->picture_out(&x, &y, &ow, &oh, &aw, &ah);
    if (w) {
        snprintf(g.text, sizeof(g.text), "crop: mode %08X (%s), %s, window x %d y %d, %d cols %d lines, shown %d x %d rows, screen %d x %d of %d x %d", (unsigned)key, mode, rec, w->skip_x, w->skip_y,
                 w->cols, w->lines, w->w, w->rows, out ? ow : 0, out ? oh : 0, out ? aw : 0, out ? ah : 0);
    } else {
        snprintf(g.text, sizeof(g.text), "crop: mode %08X (%s), %s, the whole picture", (unsigned)key, mode, rec);
    }
    printf("[amiga] %s\n", g.text);
}

void write_window(CoreCtx *c, const CropSpec &s, int skx, int sky, bool dbl, int cols, int lines)
{
    CoreIo *io = c->io;
    io->wr(s.skip_x, (uint8_t)skx);
    io->wr(s.skip_x + 1, (uint8_t)(skx >> 8));
    io->wr(s.skip_y, (uint8_t)sky);
    io->wr(s.crop_mode, dbl ? 1 : 0);
    io->wr(s.cols, (uint8_t)cols);
    io->wr(s.lines, (uint8_t)lines);
    io->wr(s.lines + 1, (uint8_t)(lines >> 8));         // the high byte commits the whole window
}

int person_scale(CoreCtx *c)
{
    const int i = c->desc ? scale_index(c->desc) : -1;
    return i >= 0 && c->settings ? c->settings->value(i) : VID_SCALE_INTEGER;
}

void layer_cut(CoreCtx *c, const CropWin &w)
{
    Video *v = c->video;
    if (!v) {
        return;
    }
    int fw = 0, fh = 0;
    v->active_size(&fw, &fh);
    const int person = person_scale(c);
    if (v->gateware() && fw > 0 && fh > 0) {
        CropFit f;
        crop_fit(person, w.w, w.rows, fw, fh, &f);
        v->set_scale_mode(f.scale_mode);
        v->set_rows(f.layout_rows);
    }
    v->set_view((uint32_t)w.w, (uint32_t)w.rows);
    g.sig = Sig{ fw, fh, person, w.w, w.rows };
    g.layer = true;
}

// The whole picture as before: the power-up window, the layer's scale and rows as the person set them. The machine's own view (NTSC's 462 rows) is put back by show_rows on the event.
int release(CoreCtx *c, const CropSpec &s)
{
    int ev = 0;
    if (g.regs) {
        write_window(c, s, 36, 10, false, 90, 270);
        g.regs = false;
    }
    if (g.layer && c->video) {
        Video *v = c->video;
        if (v->gateware()) {
            v->set_scale_mode(person_scale(c));
            v->set_rows(c->desc->video.h);
        }
        v->set_view(c->desc->video.w, c->desc->video.h);
        g.layer = false;
        ev = CROP_EVT_RELEASED;
    }
    return ev;
}

// The file in the shared folder: absent, short or unreadable (broken), or its 1024 bytes. Looked at again when it is due.
void load_file(CoreCtx *c, const char *root)
{
    uint8_t buf[CROP_BYTES];
    int st = F_NONE;
    char path[FS_PATH_MAX];
    snprintf(path, sizeof(path), "%s/%s", root, CROP_FILE);
    uint64_t size = 0;
    bool dir = false;
    bool there = c->fs && c->fs->stat(path, &size, &dir) && !dir;
    if (c->fs && !there) {
        snprintf(path, sizeof(path), "%s/%s", root, CROP_FILE_2);
        there = c->fs->stat(path, &size, &dir) && !dir;
    }
    if (there) {
        st = F_BROKEN;
        if (size >= CROP_BYTES) {
            CoreFile *f = c->fs->open(path, false);
            if (f) {
                if (f->read(0, buf, CROP_BYTES)) {
                    st = F_OK;
                }
                c->fs->close(f);
            }
        }
    }
    if (!g.have_file_state || st != g.fstate || (st == F_OK && memcmp(buf, g.file, CROP_BYTES))) {
        g.file_changed = true;
    }
    g.have_file_state = true;
    g.fstate = st;
    if (st == F_OK) {
        memcpy(g.file, buf, CROP_BYTES);
    }
}

bool read_key(CoreCtx *c, const CropSpec &s, uint32_t *k)
{
    uint32_t v[2];
    for (int i = 0; i < 2; i++) {
        c->io->wr(s.stat_sel, 12);
        v[i] = (uint32_t)c->io->rd(s.stat_val) | ((uint32_t)c->io->rd(s.stat_val + 1) << 8) | ((uint32_t)c->io->rd(s.stat_val + 2) << 16) | ((uint32_t)c->io->rd(s.stat_val + 3) << 24);
    }
    *k = v[0];
    return v[0] == v[1];
}

void to_probe(uint32_t now)
{
    g.s = S_PROBE;
    g.enter_ms = now;
    g.stable = 0;
    g.reload = true;                         // MiSTer reads the file at every change of the mode
}
}

void crop_reset()
{
    g = State();
}

void crop_set(CoreCtx *, int on)
{
    g.enabled = on ? 1 : 0;
}

bool crop_holds_early()
{
    return g.s == S_PROBE || g.s == S_FORCE;
}

bool crop_in_force()
{
    return g.layer;
}

int crop_poll(CoreCtx *c, const CropSpec &s)
{
    if (!(c->io->rd(s.feat) & s.feat_mask)) {
        return 0;                                        // a bitstream without the crop registers
    }
    const uint32_t now = c->io->now_ms();
    const char *root = share_root(c);
    int ev = 0;
    if (!g.enabled || !root[0]) {
        if (g.s != S_IDLE) {
            ev = release(c, s);
            g.s = S_IDLE;
            g.fstate = F_NONE;
            g.have_file_state = false;
            g.reload = true;
            snprintf(g.text, sizeof(g.text), "crop: %s, the whole picture", g.enabled ? "no shared folder" : "off");
            printf("[amiga] %s\n", g.text);
        }
        return ev;
    }
    // the file: when the folder or what the Amiga wrote changed, at a change of the mode, and now and then for a change from outside (the file keeps its size)
    const uint32_t gen = share_gen(c);
    if (strcmp(root, g.f_root) != 0 || !g.have_file_state) {
        snprintf(g.f_root, sizeof(g.f_root), "%s", root);
        g.reload = true;
        g.s = S_IDLE;
        g.have_file_state = false;
    }
    if (g.reload || (gen != g.f_gen && now - g.gen_ms >= GEN_MS) || now - g.f_ms >= FILE_MS) {
        if (gen != g.f_gen) {
            g.gen_ms = now;
        }
        g.f_gen = gen;
        g.f_ms = now;
        g.reload = false;
        load_file(c, root);
    }
    if (g.fstate != F_OK) {
        if (g.s != S_IDLE || g.file_changed) {
            ev = release(c, s);
            g.s = S_IDLE;
            snprintf(g.text, sizeof(g.text), "crop: %s, the whole picture", g.fstate == F_NONE ? "no " CROP_FILE : "the vadjust file is short or unreadable");
            printf("[amiga] %s\n", g.text);
        }
        g.file_changed = false;
        return ev;
    }
    if (c->io->rd(s.status) & s.reset_mask) {
        return ev;                                       // the machine is in reset: no mode to read
    }
    if (g.s == S_IDLE) {
        to_probe(now);
    }
    if (g.file_changed && g.s == S_REL) {
        to_probe(now);
    }
    if (now - g.look_ms < LOOK_MS) {
        return ev;
    }
    g.look_ms = now;
    uint32_t k;
    if (!read_key(c, s, &k)) {
        return ev;                                       // it changed while it was read
    }
    if (g.stable == 0 || k != g.prev) {
        g.prev = k;
        g.stable = 1;
    } else if (g.stable < 1000) {
        g.stable++;
    }
    const bool dbl = (c->io->rd(s.status) & s.dbl_mask) != 0;
    bool decide = false;
    switch (g.s) {
    case S_PROBE:
        decide = now - g.enter_ms >= SETTLE_MS && g.stable >= 2;
        break;
    case S_FORCE:
        if (g.stable >= 2 && k != g.key) {
            to_probe(now);
            g.stable = 1;
        } else if (g.file_changed) {
            decide = g.stable >= 2;                      // the file changed under the same mode: its record again
        }
        break;
    case S_REL:
        if (now - g.enter_ms >= SETTLE_MS && g.stable >= 2) {
            if (!g.rel_have) {
                g.key = k;
                g.rel_have = true;
            } else if (k != g.key) {
                to_probe(now);
            }
        }
        break;
    }
    if (decide) {
        g.file_changed = false;
        uint32_t hp, vp;
        CropWin w;
        if (crop_find(g.file, k, &hp, &vp) && crop_window(k, hp, vp, dbl, &w)) {
            const bool same = g.s == S_FORCE && g.regs && w.skip_x == g.win.skip_x && w.skip_y == g.win.skip_y && w.cols == g.win.cols && w.lines == g.win.lines && w.dbl == g.win.dbl;
            g.win = w;
            g.key = k;
            if (!same) {
                write_window(c, s, w.skip_x, w.skip_y, w.dbl, w.cols, w.lines);
                g.regs = true;
                layer_cut(c, w);
                say(k, dbl, "record found", &w, c);
            }
            g.s = S_FORCE;
            g.sig_ms = now;
        } else {
            uint32_t hp2, vp2;
            const bool found = crop_find(g.file, k, &hp2, &vp2);
            ev |= release(c, s);
            g.s = S_REL;
            g.enter_ms = now;
            g.rel_have = false;
            g.stable = 0;
            say(k, dbl, found ? "record is no window" : "no record", 0, c);
        }
    } else if (g.s == S_FORCE && g.layer && now - g.sig_ms >= SIG_MS) {
        g.sig_ms = now;                                  // the output mode or the person's Scale changed: the layer is laid out again
        int fw = 0, fh = 0;
        if (c->video) {
            c->video->active_size(&fw, &fh);
        }
        const Sig now_sig = Sig{ fw, fh, person_scale(c), g.win.w, g.win.rows };
        if (now_sig != g.sig || (c->video && (uint32_t)g.win.w != c->video->view_w())) {
            layer_cut(c, g.win);
            say(g.key, g.win.dbl, "record found", &g.win, c);
        }
    }
    return ev;
}
