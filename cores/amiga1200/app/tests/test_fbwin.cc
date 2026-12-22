// T346: the picture has two places in PAL. Whatever the chipset's display window is, the application moves no crop window; the layer shows all 540 rows, or 428 for a low screen (200 lines), and
// changes only when the display window asked for it for three seconds. In NTSC 462 rows, in a doubled mode 540, whatever the window.
#include "check.h"
#include "amiga_model.h"
#include "engines.h"
#include "ops_glue.h"
#include "video.h"

struct Rig {
    FakeFs fs;
    AmigaRig r;
    Video vid;
    Rig() : r(&fs, &amiga1200_desc), vid(amiga1200_desc.video, &r.px, &r.io)
    {
        r.io.regs[AM_FEAT] = AM_FEAT_FBWIN | 1;
        engines_of(&r.c);
        r.c.video = &vid;
        vid.init();
        vid.show();
    }
    void diw(int vs, int ve, int hs = 0x81, int he = 0x1C1)
    {
        const uint32_t v = (uint32_t)vs | (uint32_t)ve << 16, h = (uint32_t)hs | (uint32_t)he << 16;
        for (int i = 0; i < 4; i++) { r.io.regs[AM_DIW_V + i] = (uint8_t)(v >> (8 * i)); r.io.regs[AM_DIW_H + i] = (uint8_t)(h >> (8 * i)); }
    }
    void run(int ms)
    {
        for (int t = 0; t < ms; t += 20) {
            r.io.delay_ms(20);
            r.io.regs[AM_FRAME_SEQ]++;
            fbwin_poll(&r.c);
            OpResult pr;
            ops_call(&r.c, "amiga.poll", 0, 0, &pr);
        }
    }
    int cuts() const { int n = 0; for (auto &w : r.px.w) n += w.reg == PX_SIZE; return n; }
    void ntsc(int on) { OpResult pr; OpIn in[1] = { in_int("value", on) }; ops_call(&r.c, "amiga.set_sysmode", in, 1, &pr); }
};

int main()
{
    CHECK(amiga1200_desc.fbwin == 0);
    CHECK_EQ(2 * (0x2C - 37), 540 - 2 * (0x12C - 37));                     // 256 lines: as much above as below in 540 rows
    CHECK_EQ(2 * (0x2C - 37), 428 - 2 * (0xF4 - 37));                      // 200 lines: the same in 428
    Rig g;
    g.diw(0x2C, 0x12C); g.run(5000);
    CHECK_EQ(g.vid.view_h(), 540u);
    const int n0 = g.cuts();
    g.diw(0x2C, 0xF4); g.run(2500); CHECK_EQ(g.vid.view_h(), 540u);        // a low screen: not before three seconds
    g.run(1000); CHECK_EQ(g.vid.view_h(), 428u); CHECK_EQ(g.vid.view_w(), 720u); CHECK_EQ(g.cuts(), n0 + 1);
    g.diw(0x25, 0xED); g.run(5000); CHECK_EQ(g.cuts(), n0 + 1);            // another low one (AmigaVision), and one further left: nothing moves
    g.diw(0x40, 0xD0, 0x91, 0x1A1); g.run(5000); CHECK_EQ(g.cuts(), n0 + 1);
    for (int i = 0; i < 20; i++) { g.diw(0x2C, i & 1 ? 0xF4 : 0x12C); g.run(2000); }   // a demo that changes every two seconds
    CHECK_EQ(g.cuts(), n0 + 1); CHECK_EQ(g.vid.view_h(), 428u);
    g.diw(0, 0); g.run(5000); CHECK_EQ(g.vid.view_h(), 428u);              // no window: the picture stays
    g.diw(0x2C, 0x12C); g.run(3500); CHECK_EQ(g.vid.view_h(), 540u);
    g.diw(0x2C, 0xF4); g.run(4000); CHECK_EQ(g.vid.view_h(), 428u);
    g.r.io.regs[AM_STATUS] |= AM_ST_DBL; g.run(100); CHECK_EQ(g.vid.view_h(), 540u); g.run(5000); CHECK_EQ(g.vid.view_h(), 540u);
    g.r.io.regs[AM_STATUS] &= (uint8_t)~AM_ST_DBL; g.run(100); CHECK_EQ(g.vid.view_h(), 428u);
    g.ntsc(1); CHECK_EQ(g.vid.view_h(), 462u); g.run(5000); CHECK_EQ(g.vid.view_h(), 462u);
    g.ntsc(0); CHECK_EQ(g.vid.view_h(), 428u);
    int crop = 0;
    for (auto &w : g.r.io.log) crop += w.reg >= AM_FB_SKIP_X && w.reg <= AM_FB_SKIP_X + 7;
    CHECK_EQ(crop, 0);
    DONE("fbwin");
}
