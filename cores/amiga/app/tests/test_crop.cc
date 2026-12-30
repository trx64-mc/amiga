// T364 S5-S7: MiSTer's crop (amiga_crop.cc). The records are made by the rules of AmigaVision's generator (build/make_vadjust.py: facts written down again here, nothing copied) for PAL and NTSC lores,
// hires, interlace and the doubled modes; the table comes as the Amiga writes it, by the requests of the file system driver in the shared folder's window, with and without a folder, and goes
// through the core's service loop (amiga.poll) on a model of the register block and the SDK's Video on a recorder of the pixel layer, for 720p, 1080p and 480p. The window registers, the layer's size
// and place, the table's states, the setting and what the driver reads about the folder are what is checked.
#include "check.h"
#include "amiga_model.h"
#include "engines.h"
#include "ops_glue.h"
#include "video.h"
#include "videomode.h"
#include "amiga_crop.h"
#include "amiga_share.h"
#include "winslot.h"
#include "sha256.h"

// ---- the generator's rules ------------------------------------------------------------------------------------------------------------------
struct Mode { uint32_t key; bool ntsc, lace; };
static const Mode modes[] = {
    { 0x000F25E4, true, false }, { 0x000F15E4, true, false }, { 0x010F25E4, true, false }, { 0x010F15E4, true, false }, { 0x020F25E4, true, false }, { 0x020F15E4, true, false },
    { 0x001E35E4, true, true }, { 0x001E25E4, true, true }, { 0x011E35E4, true, true }, { 0x011E25E4, true, true }, { 0x021E35E4, true, true }, { 0x021E25E4, true, true },
    { 0x0011F5E4, false, false }, { 0x0011E5E4, false, false }, { 0x0111F5E4, false, false }, { 0x0111E5E4, false, false }, { 0x0211F5E4, false, false }, { 0x0211E5E4, false, false },
    { 0x0023D5E4, false, true }, { 0x0023C5E4, false, true }, { 0x0123D5E4, false, true }, { 0x0123C5E4, false, true }, { 0x0223D5E4, false, true }, { 0x0223C5E4, false, true },
};
static int fdiv2(int a) { return a >= 0 ? a / 2 : -((1 - a) / 2); }
static void put(uint8_t *p, uint32_t v) { for (int i = 0; i < 4; i++) p[i] = (uint8_t)(v >> (8 * i)); }

// scale: 0 the default table, 4 to 6 a game's overscale; ntsc: the NTSC pixel correction
static std::vector<uint8_t> make_vadjust(int scale, bool ntsc_corr)
{
    std::vector<uint8_t> out(1024, 0);
    int idx = 0;
    for (const Mode &m : modes) {
        const int raw = (int)((m.key >> 12) & 4095);
        int left, end, top, bottom;
        if (m.lace) {
            if (m.ntsc) { if ((m.key >> 24) == 1) { left = 96; end = -132; } else { left = 152; end = -76; } top = 16; bottom = -9; }
            else { left = -64; end = 28; top = 11; bottom = -5; }
        } else {
            top = m.ntsc ? 16 : 11;
            const bool def = scale == 0 && !ntsc_corr;
            const int sf = ntsc_corr ? 5 : std::max(m.ntsc ? 5 : 4, std::min(6, scale));
            if (def || ntsc_corr || (!m.ntsc && sf == 4)) { left = -64; end = 28; } else { left = 152; end = -76; }
            const int height = sf == 5 ? 216 : sf == 6 ? 180 : 270;
            bottom = -(raw - top - height);
        }
        const int offset = (!m.ntsc && !m.lace && !ntsc_corr && scale == 5) ? 2 : 12;
        left += offset;
        end += offset;
        if (!m.lace && !ntsc_corr && (scale == 5 || scale == 6)) {
            const int old_h = raw - top + bottom, height = old_h;
            top = std::max(0, std::min(raw - height - 1, top + fdiv2(old_h - height)));
            bottom = top + height - raw;
        }
        put(&out[16 * idx], m.key);
        put(&out[16 * idx + 4], (uint32_t)(((left & 4095) << 16) | (end & 4095)));
        put(&out[16 * idx + 8], (uint32_t)((top << 16) | (bottom & 4095)));
        idx++;
    }
    static const int dbl[2][5] = { { 0x021C8310, 145, 1, 12, -12 }, { 0x02228310, 145, 1, 63, -57 } };
    for (auto &d : dbl) {
        put(&out[16 * idx], (uint32_t)d[0]);
        put(&out[16 * idx + 4], (uint32_t)((d[1] << 16) | (d[2] & 4095)));
        put(&out[16 * idx + 8], (uint32_t)((d[3] << 16) | (d[4] & 4095)));
        idx++;
    }
    return out;
}

// ---- a .cor with one file in its record 8 (tools/cor_pack.py of the SDK) ------------------------------------------------------------------------
static void le32(std::vector<uint8_t> &v, uint32_t x) { for (int i = 0; i < 4; i++) v.push_back((uint8_t)(x >> (8 * i))); }
static std::string sha(const std::vector<uint8_t> &v)
{
    sha256_t s;
    uint8_t d[32];
    char h[65];
    sha256_init(&s); sha256_update(&s, v.data(), (uint32_t)v.size()); sha256_final(&s, d);
    for (int i = 0; i < 32; i++) snprintf(h + 2 * i, 3, "%02x", d[i]);
    return h;
}
static std::vector<uint8_t> make_cor(const char *name, const char *file, const std::vector<uint8_t> &bytes)
{
    std::vector<uint8_t> one(4, 1), rec = { 'T', 'R', 'X', 'F' }, body, out = { 'T', 'R', 'X', 'C', 'O', 'R', '0', '1' };
    le32(rec, 1); le32(rec, 1);
    const uint32_t len = 8 + (uint32_t)strlen(file) + (uint32_t)bytes.size(), pad = (4 - len % 4) % 4;
    le32(rec, len + pad);
    rec.push_back((uint8_t)strlen(file)); rec.push_back(0); rec.push_back(0); rec.push_back(0);
    le32(rec, (uint32_t)bytes.size());
    rec.insert(rec.end(), file, file + strlen(file));
    rec.insert(rec.end(), bytes.begin(), bytes.end());
    rec.resize(rec.size() + pad);
    char m[1000];
    snprintf(m, sizeof(m), "{\"app_entry\":196608,\"app_load\":196608,\"app_sha256\":\"%s\",\"app_size\":4,\"bit_sha256\":\"%s\",\"bit_size\":4,\"files_count\":1,\"files_sha256\":\"%s\",\"files_size\":%u,"
             "\"format\":2,\"fpga\":\"xc7a50t\",\"id\":\"amiga\",\"idcode\":\"0362c093\",\"kind\":\"large\",\"map\":\"identity\",\"name\":\"%s\",\"records\":1,\"version\":\"1\"}",
             sha(one).c_str(), sha(one).c_str(), sha(rec).c_str(), (unsigned)rec.size(), name);
    const std::vector<uint8_t> man(m, m + strlen(m));
    const struct { uint32_t type; const std::vector<uint8_t> &v; } parts[] = { { 1, man }, { 3, one }, { 5, one }, { 8, rec } };
    for (auto &p : parts) { le32(body, p.type); le32(body, (uint32_t)p.v.size()); body.insert(body.end(), p.v.begin(), p.v.end()); }
    le32(out, (uint32_t)body.size());
    out.insert(out.end(), body.begin(), body.end());
    return out;
}

// ---- the rig ----------------------------------------------------------------------------------------------------------------------------------
struct Rig {
    FakeFs fs;
    AmigaRig r;
    Video vid;
    explicit Rig(bool folder = true) : r(&fs, &AM_REC), vid(AM_REC.video, &r.px, &r.io)
    {
        crop_reset();
        r.io.regs[AM_FEAT] = AM_FEAT_CROP;
        engines_of(&r.c);
        vid.set_gateware(true);
        r.c.video = &vid;
        vid.init();
        vid.set_mode(VID_HDMI_1080P, VID_SYS_PAL50);
        vid.show();
        fs.put_size("/share/other.txt", 5);
        share_set_folder(&r.c, "");
        share_reset(&r.c);
        run(5);
        del(CROP_FILE);                                           // the table is a static of the application: none at the start
        r.io.log.clear();
        share_set_folder(&r.c, folder ? "/share" : "");
        crop_set(&r.c, 1);
        ntsc(0);                                                  // the machine's standard is a static of the application
        key(0x0011F5E4, false);
    }
    void key(uint32_t k, bool dbl)
    {
        for (int i = 0; i < 4; i++) r.io.regs[AM_STAT_VAL + i] = (uint8_t)(k >> (8 * i));
        r.io.regs[AM_STATUS] = (uint8_t)((r.io.regs[AM_STATUS] & ~AM_ST_DBL) | (dbl ? AM_ST_DBL : 0));
    }
    void run(int ms)
    {
        for (int t = 0; t < ms; t += 5) {
            r.io.delay_ms(5);
            OpResult pr;
            ops_call(&r.c, "amiga.poll", 0, 0, &pr);
        }
    }
    // ---- the Amiga's side: one request in the window, served by the next poll; the answer's error (0: success) and its first word
    uint32_t answer_word = 0;
    static void be(uint8_t *p, uint32_t v) { p[0] = (uint8_t)(v >> 24); p[1] = (uint8_t)(v >> 16); p[2] = (uint8_t)(v >> 8); p[3] = (uint8_t)v; }
    static uint32_t rbe(const uint8_t *p) { return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3]; }
    int ask(uint32_t type, uint32_t a, uint32_t b, uint32_t c, const char *name, int name_at, int len)
    {
        uint8_t *q = r.io.share + 4;
        be(q + 4, type); be(q + 8, a);
        if (name) {
            q[name_at] = (uint8_t)strlen(name);
            memcpy(q + name_at + 1, name, strlen(name));
            len = name_at + 1 + (int)strlen(name);
        } else {
            be(q + 12, b); be(q + 16, c);
        }
        be(q, (uint32_t)len);
        r.io.regs[AM_SHARE_STATUS] = 1;
        run(5);
        CHECK_EQ(r.io.regs[AM_SHARE_STATUS], 0);
        answer_word = rbe(q + 12);
        return rbe(q + 4) ? 0 : (int)rbe(q + 8);
    }
    void del(const char *name) { ask(16, 0, 0, 0, name, 12, 0); }
    // the table as AmigaVision writes it: a new file, its records one after the other, closed
    void file(const std::vector<uint8_t> &d, const char *name = "MiSTer:" CROP_FILE)
    {
        CHECK_EQ(ask(1006, 0, 0, 0, name, 12, 0), 0);
        const uint32_t fh = answer_word;
        for (size_t o = 0; o < d.size(); o += 256) {
            memcpy(r.io.share + 0x1000, &d[o], 256);
            CHECK_EQ(ask(87, fh, 0xDD5000, 256, 0, 0, 20), 0);
            CHECK_EQ(answer_word, 256u);
        }
        CHECK_EQ(ask(1007, fh, 0, 0, 0, 0, 12), 0);
    }
    void ntsc(int on) { OpResult pr; OpIn in[1] = { in_int("value", on) }; ops_call(&r.c, "amiga.set_sysmode", in, 1, &pr); }
    int rd16(uint32_t reg) const { return r.io.regs[reg] | (r.io.regs[reg + 1] << 8); }
    int skip_x() const { return rd16(AM_FB_SKIP_X); }
    int skip_y() const { return r.io.regs[AM_FB_SKIP_Y]; }
    int cols() const { return r.io.regs[AM_FB_COLS]; }
    int lines() const { return rd16(AM_FB_LINES); }
    int mode() const { return r.io.regs[AM_FB_CROP_MODE] & 1; }
    // the picture whole: the power-up window is in the registers, or nothing was ever written to them
    bool whole()
    {
        bool any = false;
        for (auto &w : r.io.log) any = any || (w.reg >= AM_FB_SKIP_X && w.reg <= AM_FB_LINES + 1);
        return !any || (skip_x() == 36 && skip_y() == 10 && cols() == 90 && lines() == 270 && mode() == 0);
    }
    int ox() const { return r.px.last(PX_OSIZE) & 0xFFFF; }
    int oy() const { return r.px.last(PX_OSIZE) >> 16; }
    int vw() const { return r.px.last(PX_SIZE) & 0xFFFF; }
    int vh() const { return r.px.last(PX_SIZE) >> 16; }
    int px() const { return r.px.last(PX_POS) & 0xFFFF; }
    int py() const { return r.px.last(PX_POS) >> 16; }
    void hdmi(int m, int sys) { vid.set_mode(m, sys); run(300); }
};

struct Want { int skip_x, skip_y, cols, lines, dbl, vw, vh; };
static void expect(Rig &g, const Want &w, int ow, int oh, int x, int y, const char *what)
{
    if (g.skip_x() != w.skip_x || g.skip_y() != w.skip_y || g.cols() != w.cols || g.lines() != w.lines || g.mode() != w.dbl || g.vw() != w.vw || g.vh() != w.vh || g.ox() != ow || g.oy() != oh || g.px() != x || g.py() != y) {
        printf("%s: skip %d,%d cols %d lines %d dbl %d view %d x %d out %d x %d at %d,%d\n", what, g.skip_x(), g.skip_y(), g.cols(), g.lines(), g.mode(), g.vw(), g.vh(), g.ox(), g.oy(), g.px(), g.py());
        printf("%s: want %d,%d cols %d lines %d dbl %d view %d x %d out %d x %d at %d,%d\n", what, w.skip_x, w.skip_y, w.cols, w.lines, w.dbl, w.vw, w.vh, ow, oh, x, y);
    }
    CHECK(g.skip_x() == w.skip_x && g.skip_y() == w.skip_y && g.cols() == w.cols && g.lines() == w.lines && g.mode() == w.dbl);
    CHECK(g.vw() == w.vw && g.vh() == w.vh);
    CHECK(g.ox() == ow && g.oy() == oh && g.px() == x && g.py() == y);
}

int main()
{
    // ---- the pure rules ----
    {
        CropWin w;
        CHECK(crop_window(0x0011F5E4, (uint32_t)((-52 & 4095) << 16 | 40), (uint32_t)((11 << 16) | (-6 & 4095)), false, &w));
        CHECK(w.skip_x == 16 && w.cols == 90 && w.skip_y == 10 && w.lines == 270 && w.w == 720 && w.rows == 540);             // docs/crop.md, the first example
        CHECK(crop_window(0x000F25E4, (uint32_t)((164 << 16) | (-64 & 4095)), (uint32_t)((16 << 16) | (-10 & 4095)), false, &w));
        CHECK(w.skip_x == 82 && w.skip_y == 15 && w.lines == 216 && w.w == 640 && w.cols == 80 && w.rows == 432);              // the second
        CHECK(crop_window(0x021C8310, (uint32_t)((145 << 16) | 1), (uint32_t)((12 << 16) | (-12 & 4095)), true, &w));
        CHECK(w.skip_x == 144 && w.skip_y == 11 && w.lines == 432 && w.w == 639 && w.cols == 80 && w.dbl && w.rows == 432);   // the third
        CHECK(!crop_window(0x0011F5E4, 0, 0, false, &w));                                                                      // a record of zeros is MiSTer's "no adjustment"
        CHECK(!crop_window(0x0011F5E4, (uint32_t)((0 << 16) | 0), (uint32_t)((11 << 16) | (-280 & 4095)), false, &w));        // a cut of no lines
        CHECK(!crop_window(0x0011F5E4, (uint32_t)((-52 & 4095) << 16 | (-1500 & 4095)), (uint32_t)(11 << 16), false, &w));     // no columns
        uint8_t f[1024] = { 0 };
        uint32_t h, v;
        CHECK(!crop_find(f, 0, &h, &v));                                                                                       // mode 0 is no mode, though the file is full of zeros
        put(f + 16 * 63, 0x123);
        put(f + 16 * 63 + 4, 7);
        CHECK(crop_find(f, 0x123, &h, &v) && h == 7);
        CropFit ft;
        crop_fit(VID_SCALE_INTEGER, 640, 432, 1920, 1080, &ft);
        CHECK_EQ(ft.units, 5); CHECK_EQ(ft.layout_rows, 432u); CHECK_EQ(ft.scale_mode, VID_SCALE_FIT);
        crop_fit(VID_SCALE_INTEGER, 720, 540, 1920, 1080, &ft);
        CHECK_EQ(ft.units, 4); CHECK_EQ(ft.layout_rows, 540u);
        crop_fit(VID_SCALE_INTEGER, 640, 360, 1920, 1080, &ft);
        CHECK_EQ(ft.units, 5); CHECK_EQ(ft.layout_rows, 432u);                                                                 // 6 would need 3 per pixel: the layout is 720 wide, 2.67 is the most the SDK gives
        crop_fit(VID_SCALE_FIT, 640, 432, 1920, 1080, &ft);
        CHECK_EQ(ft.scale_mode, VID_SCALE_FIT); CHECK_EQ(ft.layout_rows, 432u);
        crop_fit(VID_SCALE_FILL, 640, 432, 1920, 1080, &ft);
        CHECK_EQ(ft.scale_mode, VID_SCALE_FILL); CHECK_EQ(ft.layout_rows, 432u);
    }
    // ---- the fit through the SDK's Video: Integer, Fit and Fill on 1080p ----
    {
        Rig g;
        const int cases[3][2] = { { VID_SCALE_INTEGER, 1600 }, { VID_SCALE_FIT, 1600 }, { VID_SCALE_FILL, 1706 } };
        for (auto &c : cases) {
            CropFit ft;
            crop_fit(c[0], 640, 432, 1920, 1080, &ft);
            g.vid.set_scale_mode(ft.scale_mode); g.vid.set_rows(ft.layout_rows); g.vid.set_view(640, 432);
            CHECK_EQ(g.ox(), c[1]); CHECK_EQ(g.oy(), 1080);
        }
    }
    // ---- no table, a broken one: the whole picture as today; with and without a folder ----
    for (int folder = 0; folder < 2; folder++) {
        Rig g(folder != 0);
        g.run(500);
        CHECK(g.whole()); CHECK_EQ(g.vh(), 540); CHECK_EQ(g.ox(), 1440); CHECK(!crop_holds_early());
        g.file(std::vector<uint8_t>(512, 0xFF));                                  // short
        g.run(500);
        CHECK(g.whole()); CHECK(!crop_holds_early());
        std::vector<uint8_t> junk(1024, 0x5A);                                    // no record for the mode
        g.file(junk);
        g.run(1000);
        CHECK(g.whole()); CHECK_EQ(g.vh(), 540); CHECK_EQ(g.ox(), 1440);
        CHECK(!(g.r.io.regs[AM_LACE_CFG] & AM_LACE_EARLY));
    }
    // ---- the records, the HDMI modes ----
    struct Case { const char *name; std::vector<uint8_t> file; uint32_t key; bool dbl; int hdmi, sys; Want w; int ow, oh, x, y; };
    const std::vector<uint8_t> def = make_vadjust(0, false), pal5 = make_vadjust(5, false), ntsc5 = make_vadjust(5, true);
    // 1080p: the whole PAL picture as today (1440 x 1080 centred), PAL 5x and NTSC 5x fill 1600 x 1080, a laced PAL screen, the doubled launcher 2.5 x
    const Case cases[] = {
        { "PAL lores default 1080p", def, 0x0011F5E4, false, VID_HDMI_1080P, VID_SYS_PAL50, { 16, 10, 90, 270, 0, 720, 540 }, 1440, 1080, 240, 0 },
        { "PAL hires default 1080p", def, 0x0111F5E4, false, VID_HDMI_1080P, VID_SYS_PAL50, { 16, 10, 90, 270, 0, 720, 540 }, 1440, 1080, 240, 0 },
        { "PAL lores 5x 1080p", pal5, 0x0011F5E4, false, VID_HDMI_1080P, VID_SYS_PAL50, { 77, 10, 80, 216, 0, 640, 432 }, 1600, 1080, 160, 0 },
        { "NTSC lores 5x 1080p", pal5, 0x000F25E4, false, VID_HDMI_1080P, VID_SYS_NTSC60, { 82, 15, 80, 216, 0, 640, 432 }, 1600, 1080, 160, 0 },
        { "NTSC lores 4:5 1080p", ntsc5, 0x000F25E4, false, VID_HDMI_1080P, VID_SYS_NTSC60, { 16, 15, 90, 216, 0, 720, 432 }, 1800, 1080, 60, 0 },
        { "PAL laced default 1080p", def, 0x0023D5E4, false, VID_HDMI_1080P, VID_SYS_PAL50, { 16, 10, 90, 270, 0, 720, 540 }, 1440, 1080, 240, 0 },
        { "DBLNTSC 1080p", def, 0x021C8310, true, VID_HDMI_1080P, VID_SYS_NTSC60, { 144, 11, 80, 432, 1, 639, 432 }, 1597, 1080, 160, 0 },
        { "PAL lores 5x 720p", pal5, 0x0011F5E4, false, VID_HDMI_720P, VID_SYS_PAL50, { 77, 10, 80, 216, 0, 640, 432 }, 960, 648, 160, 36 },
        { "PAL lores default 720p", def, 0x0011F5E4, false, VID_HDMI_720P, VID_SYS_PAL50, { 16, 10, 90, 270, 0, 720, 540 }, 960, 720, 160, 0 },
        { "NTSC lores 5x 480p", pal5, 0x000F25E4, false, VID_HDMI_480_576, VID_SYS_NTSC60, { 82, 15, 80, 216, 0, 640, 432 }, 568, 384, 35, 48 },     // 480p is 640 x 480 and the SDK's layout is the 720-wide buffer: at most 0.89 per pixel
    };
    for (const Case &c : cases) for (int folder = 0; folder < 2; folder++) {
        Rig g(folder != 0);
        g.file(c.file);
        g.hdmi(c.hdmi, c.sys);
        g.key(c.key, c.dbl);
        g.run(600);
        expect(g, c.w, c.ow, c.oh, c.x, c.y, c.name);
        CHECK(crop_in_force());
        CHECK(!(g.r.io.regs[AM_LACE_CFG] & AM_LACE_EARLY));
        // the window is written whole: the high byte of lines is the last write of the last commit
        int last = -1;
        for (size_t i = 0; i < g.r.io.log.size(); i++) if (g.r.io.log[i].reg >= AM_FB_SKIP_X && g.r.io.log[i].reg <= AM_FB_LINES + 1) last = (int)g.r.io.log[i].reg;
        CHECK_EQ(last, (int)AM_FB_LINES + 1);
    }
    // ---- a mode that has no record while the file has some; the mode changes in quick succession; back ----
    {
        Rig g;
        g.file(pal5);
        g.key(0x0011F5E4, false); g.run(600);
        CHECK(crop_in_force()); CHECK_EQ(g.cols(), 80);
        g.key(0x0111F5E4, false); g.run(30); g.key(0x0011F5E4, false); g.run(30); g.key(0x0023D5E4, false); g.run(30); g.key(0x0011E5E4, false);   // flicker
        g.run(600);
        CHECK(crop_in_force());                                                                        // 0011E5E4 has a record (the "--" mode)
        g.key(0x00123456, false); g.run(600);
        CHECK(g.whole()); CHECK(!crop_in_force()); CHECK_EQ(g.vh(), 540); CHECK_EQ(g.ox(), 1440);     // no record for it: the whole picture
        g.key(0x0011F5E4, false); g.run(600);
        CHECK(crop_in_force()); CHECK_EQ(g.cols(), 80); CHECK_EQ(g.ox(), 1600);
        g.key(0x0011F5E4, false); g.r.io.regs[AM_STAT_VAL] ^= 1; g.run(20); g.key(0x0011F5E4, false); g.run(600);   // a key that was read while it changed is not taken
        CHECK(crop_in_force());
    }
    // ---- NTSC: the 462 rows of the whole picture, the cut's own rows, back ----
    {
        Rig g;
        g.file(pal5);
        g.ntsc(1);
        g.hdmi(VID_HDMI_1080P, VID_SYS_NTSC60);
        g.key(0x000F25E4, false); g.run(600);
        CHECK(crop_in_force()); CHECK_EQ(g.vh(), 432); CHECK_EQ(g.vw(), 640);
        g.key(0x00123456, false); g.run(600);
        CHECK(!crop_in_force()); CHECK_EQ(g.vh(), 462); CHECK_EQ(g.vw(), 720); CHECK(g.whole());
        g.key(0x000F25E4, false); g.run(600);
        CHECK(crop_in_force());
    }
    // ---- the table changes: taken when the Amiga closes the file; the medium has no say in it, nor has the folder ----
    {
        Rig g;
        g.file(pal5);
        CHECK(g.fs.has("/share/" CROP_FILE));                                                          // a file like any other in the folder
        CHECK(g.fs.files["/share/amiga_vadjust.dat"] == pal5);
        g.run(600);
        CHECK_EQ(g.cols(), 80);
        g.file(def);                                                                                   // the next game's
        g.run(150);
        CHECK_EQ(g.cols(), 90); CHECK_EQ(g.ox(), 1440);
        g.fs.put("/share/" CROP_FILE, pal5);                                                           // changed from outside: not looked at
        g.run(4000);
        CHECK_EQ(g.cols(), 90);
        g.fs.gone = true;                                                                              // the stick is pulled: the table is in memory, and a new one still gets there
        g.run(4000);
        CHECK(crop_in_force()); CHECK_EQ(g.cols(), 90);
        g.file(pal5);
        g.run(300);
        CHECK_EQ(g.cols(), 80);
        g.fs.gone = false;
        g.fs.read_only = true;                                                                         // a write protected card
        g.file(def, "Minimig_vadjust.dat");                                                            // the second name
        g.run(300);
        CHECK_EQ(g.cols(), 90);
        g.fs.read_only = false;
        g.file(pal5);
        g.run(300);
        CHECK_EQ(g.cols(), 80);
        share_set_folder(&g.r.c, "");                                                                  // the folder goes, the table stays
        g.run(300);
        CHECK(crop_in_force()); CHECK_EQ(g.cols(), 80);
        CHECK_EQ(g.ask(8, 0, 0, 0, CROP_FILE, 16, 0), 205);                                             // without a folder no file is there
        g.file(def);
        g.run(300);
        CHECK_EQ(g.cols(), 90);
        share_reset(&g.r.c);                                                                           // a reset of the Amiga
        g.run(300);
        CHECK(crop_in_force());
        g.file(std::vector<uint8_t>(256, 1));                                                          // a short one is none
        g.run(300);
        CHECK(g.whole()); CHECK(!crop_in_force()); CHECK_EQ(g.vh(), 540); CHECK(!crop_holds_early());
        share_set_folder(&g.r.c, "/share");
        g.file(pal5);
        g.run(600);
        CHECK(crop_in_force());
        g.del(CROP_FILE);                                                                              // deleted on the Amiga
        g.run(300);
        CHECK(g.whole()); CHECK(!crop_in_force()); CHECK(!g.fs.has("/share/" CROP_FILE));
    }
    // ---- what the driver on the Amiga reads at $DD4400: the name, the version, the folder's number ----
    {
        Rig g(false);
        g.run(10);
        CHECK(!memcmp(g.r.io.share + 0x400, "TRXSHARE\1", 9));
        CHECK_EQ(g.r.io.share[0x409], 0);
        share_set_folder(&g.r.c, "/share");
        g.run(10);
        const int n = g.r.io.share[0x409];
        CHECK(n > 0);
        share_set_folder(&g.r.c, "/share/");                                                           // the same folder again: the same disk
        g.run(10);
        CHECK_EQ(g.r.io.share[0x409], n);
        share_set_folder(&g.r.c, "/usb0/b");
        g.run(10);
        CHECK(g.r.io.share[0x409] > 0 && g.r.io.share[0x409] != n);
        share_set_folder(&g.r.c, " ");
        g.run(10);
        CHECK_EQ(g.r.io.share[0x409], 0);
    }
    // ---- the setting, switched while running ----
    {
        Rig g;
        g.file(pal5);
        g.key(0x000F25E4, false); g.run(600);
        CHECK(crop_in_force()); CHECK_EQ(g.ox(), 1600);
        crop_set(&g.r.c, 0); g.run(100);
        CHECK(g.whole()); CHECK(!crop_in_force()); CHECK_EQ(g.vh(), 540); CHECK_EQ(g.ox(), 1440); CHECK(!crop_holds_early());
        g.run(4000);
        CHECK(g.whole());                                                                              // off stays off
        crop_set(&g.r.c, 1); g.run(600);
        CHECK(crop_in_force()); CHECK_EQ(g.ox(), 1600);
        g.hdmi(VID_HDMI_720P, VID_SYS_NTSC60);                                                         // the output changes under a cut: it is laid out again
        CHECK_EQ(g.ox(), 960);
        g.hdmi(VID_HDMI_1080P, VID_SYS_NTSC60);
        CHECK_EQ(g.ox(), 1600);
    }
    // ---- a gateware without the crop registers: nothing is written ----
    {
        Rig g;
        g.r.io.log.clear();
        g.r.io.regs[AM_FEAT] = 0;
        g.file(pal5);
        g.run(600);
        CHECK(!crop_in_force());
        int n = 0;
        for (auto &w : g.r.io.log) n += w.reg >= AM_FB_SKIP_X && w.reg <= AM_FB_LINES + 1;
        CHECK_EQ(n, 0);
    }
    // ---- "Insert driver disk": the packed disk of the running .cor becomes the ADF and goes into the first empty drive that is switched on ----
    {
        Rig g;
        OpResult pr;
        auto put_in = [&]() { pr.msg[0] = 0; return ops_call(&g.r.c, "amiga.share_disk", 0, 0, &pr); };
        g.r.io.regs[AM_FLOPPY_CFG] = 1 << 2;                                                           // two drives
        CHECK(put_in() != 0 && pr.msg[0]);                                                             // no core folder
        snprintf(g.r.c.cor_path, sizeof(g.r.c.cor_path), "/usb0/cores/amiga.cor");
        CHECK(put_in() != 0 && strstr(pr.msg, "/usb0/cores/amiga.cor"));                         // the .cor is not there
        std::vector<uint8_t> pk(8 + 514 + 2, 0x33);
        memcpy(&pk[0], "TRXDISK1", 8);
        pk[8] = 880 >> 8; pk[9] = 880 & 255; pk[522] = pk[523] = 0xFF;
        std::vector<uint8_t> older(pk);
        older[10] = 0x11;
        g.fs.put("/usb0/cores/amiga/share-disk/disk.bin", older);                                      // what an earlier version of the core left on the card
        g.fs.put("/usb0/cores/amiga.cor", make_cor(AM_REC.cor_name, "share-disk/disk.bin", pk));
        g.fs.put("/usb0/cores/amiga/share-disk/shared folder.adf", std::vector<uint8_t>(901120, 0x11));
        g.fs.put_size("/usb0/x.adf", 901120);
        char msg[200];
        CHECK_EQ(win_mount(&g.r.c, 0, "/usb0/x.adf", msg, sizeof(msg)), 0);
        CHECK_EQ(put_in(), 0);
        CHECK(strstr(pr.msg, "DF1") && !strncmp(win_name(&g.r.c, 1), "Shared folder.adf", 17));
        const std::vector<uint8_t> &a = g.fs.files["/usb0/cores/amiga/share-disk/shared folder.adf"];
        CHECK(a.size() == 901120 && a[880 * 512] == 0x33 && a[880 * 512 - 1] == 0 && a[881 * 512] == 0);
        CHECK_EQ(g.r.io.ddr[AM_W_ADF + AM_ADF_STRIDE + 880 * 512 + 5], 0x33);
        CHECK(put_in() == 0 && strstr(pr.msg, "DF1"));                                                 // it is in already
        CHECK_EQ(win_eject(&g.r.c, 1, msg, sizeof(msg)), 0);
        g.fs.put("/usb0/cores/amiga/share-disk/shared folder.adf", std::vector<uint8_t>(901120, 0x11));
        CHECK_EQ(win_mount(&g.r.c, 1, "/usb0/cores/amiga/share-disk/Shared folder.adf", msg, sizeof(msg)), 0);
        CHECK_EQ(g.r.io.ddr[AM_W_ADF + AM_ADF_STRIDE + 5], 0x11);
        CHECK(put_in() == 0 && strstr(pr.msg, "DF1"));                                                 // an old one is in the drive: the new one takes its place
        CHECK(g.r.io.ddr[AM_W_ADF + AM_ADF_STRIDE + 5] == 0 && g.r.io.ddr[AM_W_ADF + AM_ADF_STRIDE + 880 * 512 + 5] == 0x33);
        CHECK_EQ(win_eject(&g.r.c, 1, msg, sizeof(msg)), 0);
        CHECK_EQ(win_mount(&g.r.c, 1, "/usb0/x.adf", msg, sizeof(msg)), 0);
        CHECK(put_in() != 0 && strstr(pr.msg, "DF0 to DF1 are in use"));
    }
    DONE("crop");
}
