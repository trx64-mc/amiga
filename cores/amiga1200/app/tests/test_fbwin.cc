// T346: the picture's place in PAL: all 540 rows are shown, LACE_CFG b2 says from which line of the frame. It is chosen after a reset and when the menu closes; after that it moves only when a screen
// would be cut off, and never back. In NTSC 462 rows, in a doubled mode 540, whatever the window; no crop window is moved.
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
    bool early() const { return (r.io.regs[AM_LACE_CFG] & AM_LACE_EARLY) != 0; }
    void menu() { r.c.menu_open = r.c.frozen = true; r.io.delay_ms(700); r.c.menu_open = r.c.frozen = false; run(1500); }   // Freeze: no poll runs while the menu is open
    int cuts() const { int n = 0; for (auto &w : r.px.w) n += w.reg == PX_SIZE; return n; }
    void ntsc(int on) { OpResult pr; OpIn in[1] = { in_int("value", on) }; ops_call(&r.c, "amiga.set_sysmode", in, 1, &pr); }
};

int main()
{
    CHECK(amiga1200_desc.fbwin == 0);
    Rig g;
    g.r.io.regs[AM_LACE_CFG] = 3;
    g.ntsc(0);                                                             // the start: the reset row runs
    g.diw(0x2C, 0xF4); g.run(500); CHECK(!g.early());                      // the Kickstart's screen of 200 lines: a second, then it is in the middle
    g.run(1000); CHECK(g.early()); CHECK_EQ(g.vid.view_h(), 540u);         // no rows are left out: no black above or below
    CHECK_EQ(g.r.io.regs[AM_LACE_CFG], 7);                                 // the Interlace setting's bits stay
    const int n0 = g.cuts();
    g.diw(0x25, 0xED); g.run(5000); CHECK(g.early());                      // other low screens (AmigaVision, a small one): nothing moves
    g.diw(0x40, 0xD0, 0x91, 0x1A1); g.run(5000); CHECK(g.early());
    g.diw(0x2C, 0x11A); g.run(5000); CHECK(g.early());                     // higher, all of it still to be seen: it stays
    g.diw(0x2C, 0x12C); g.run(100); CHECK(g.early()); g.run(500); CHECK(!g.early());   // 256 lines would be cut off: it moves
    int moves = 0; bool was = g.early();
    for (int i = 0; i < 40; i++) { g.diw(0x2C, i & 1 ? 0x12C : 0xF4); g.run(5000); moves += g.early() != was; was = g.early(); }
    CHECK_EQ(moves, 0);                                                    // a demo that changes every five seconds: the picture stands still
    g.diw(0x2C, 0xF4); g.run(20000); CHECK(!g.early());                    // a low screen after a high one stays where it is ...
    g.menu(); CHECK(g.early());                                            // ... until the menu was opened and closed
    g.menu(); CHECK(g.early());
    g.diw(0x2C, 0x12C); g.run(1000); CHECK(!g.early()); g.diw(0x2C, 0xF4); g.run(1000);
    g.r.io.delay_ms(700); g.r.io.regs[AM_FRAME_SEQ] += 35; g.run(1500); CHECK(!g.early());   // the poll waited 0.7 s for the lock while the machine ran: no menu, nothing moves
    g.menu(); CHECK(g.early());
    g.diw(0, 0); g.menu(); CHECK(g.early());                               // no window: no answer, the picture stays
    g.diw(0x2C, 0x12C); g.run(1500); CHECK(!g.early());
    g.diw(0x2C, 0xF4); g.ntsc(0); g.run(1500); CHECK(g.early());           // a reset chooses again
    g.r.io.regs[AM_LACE_CFG] = 1; g.run(20); CHECK_EQ(g.r.io.regs[AM_LACE_CFG], 5);    // the Interlace setting writes its byte: the place is put back at once
    CHECK_EQ(g.cuts(), n0);                                                // the layer was never cut or rewritten
    g.r.io.regs[AM_STATUS] |= AM_ST_DBL; g.run(100); CHECK(!g.early()); CHECK_EQ(g.vid.view_h(), 540u);     // a doubled mode places the picture itself
    g.r.io.regs[AM_STATUS] &= (uint8_t)~AM_ST_DBL; g.run(100); CHECK(g.early());
    g.ntsc(1); g.run(5000); CHECK(!g.early()); CHECK_EQ(g.vid.view_h(), 462u);
    g.ntsc(0); g.run(1500); CHECK(g.early()); CHECK_EQ(g.vid.view_h(), 540u);
    g.diw(0x2C, 0x12C); g.run(1000); g.diw(0x2C, 0xF4); g.run(3000); CHECK(!g.early());
    g.r.io.regs[AM_STATUS] |= AM_ST_RESET; g.run(100); g.r.io.regs[AM_STATUS] &= (uint8_t)~AM_ST_RESET; g.run(1500); CHECK(g.early());   // the reset keys
    int crop = 0;
    for (auto &w : g.r.io.log) crop += w.reg >= AM_FB_SKIP_X && w.reg <= AM_FB_SKIP_X + 7;
    CHECK_EQ(crop, 0);
    DONE("fbwin");
}
