// T104 5.15 / T85: the Amiga 500 runs the generic core application. Its record (cores/amiga/app/lib/amiga.cc, amiga_desc) is read against the
// register decode of the gateware the A500 core is built from (cores/amiga/rtl/trx/amiga_regs.v, NOT the A1200's own copy in cores/amiga1200):
// the application is driven through a start (settings, hold, release), the four floppy slots, both hard disks, the mouse and the picture
// window, and every register it writes or reads must be one the A500 gateware decodes. The A1200 has its own app (T213.3): built as that app
// (TEST_APP_A1200, unit a12) the same checks run on its record against ITS gateware copy, and the A500's decode is the control of the checker
// (the A1200's display and crop window registers are outside it and must be caught).
#include "check.h"
#include "amiga_model.h"
#include "boot.h"
#include "engines.h"
#include "fbwin.h"
#include "mousesink.h"
#include "ops_glue.h"
#include "video.h"
#include "videomode.h"
#include "edid.h"
#include "picture.h"
#include "hostshare.h"
#include "settings.h"
#include <fstream>
#include <set>
#include <sstream>
#include "rtl_text.h"

// the decode of the gateware: every `12'hXXX` of the write case, and the bytes of every word of the read case (10'hXXX is the word number)
struct Decode { std::set<uint32_t> wr, rd; };

static Decode read_decode(const char *path)
{
    Decode d;
    std::ifstream in(path);
    std::stringstream ss;
    ss << in.rdbuf();
    std::string t = rtl_literal(ss.str());                // T264 S2: the decode names its offsets by constants
    size_t w0 = t.find("if (we && p0)"), w1 = t.find("default: ;", w0);
    size_t r0 = t.find("case (off[11:2])"), r1 = t.find("default: ;", r0);
    CHECK(w0 != std::string::npos && w1 != std::string::npos && r0 != std::string::npos && r1 != std::string::npos);
    if (w0 == std::string::npos || r0 == std::string::npos) return d;
    for (size_t p = w0; (p = t.find("12'h", p)) != std::string::npos && p < w1; p += 4) {
        d.wr.insert((uint32_t)strtoul(t.c_str() + p + 4, 0, 16));
    }
    for (size_t p = r0; (p = t.find("10'h", p)) != std::string::npos && p < r1; p += 4) {
        uint32_t word = (uint32_t)strtoul(t.c_str() + p + 4, 0, 16);
        for (int b = 0; b < 4; b++) d.rd.insert(word * 4 + b);
    }
    return d;
}

static std::vector<uint8_t> blob(uint32_t n, uint8_t seed)
{
    std::vector<uint8_t> v(n);
    for (uint32_t i = 0; i < n; i++) v[i] = (uint8_t)(i * seed + (i >> 7));
    return v;
}

// Drives a machine the way the application does and returns the registers outside the decode (writes first, then reads).
static std::vector<std::string> outside(const CoreDesc *desc, const Decode &dec, int *n_wr = 0, int *n_rd = 0)
{
    FakeFs fs;
    fs.put("/usb0/a.adf", blob(AM_ADF_SIZE, 3));
    fs.put("/usb0/h.hdf", blob(64 * 512, 5));
    AmigaRig r(&fs, desc);
    r.io.regs[AM_FEAT] = desc->fbwin ? (AM_FEAT_FBWIN | 1) : 0;                // what the two gateware builds report (A500: bytes, no window registers)
    engines_of(&r.c);
    Video vid(desc->video, &r.px, &r.io);
    r.c.video = &vid;
    vid.init();
    vid.show();
    if (desc->fbwin) {                                                         // a display window that is not the standard one: the crop window moves
        uint32_t h = 0x91u | (0x1A1u << 16), v = 0x2Cu | (0x12Cu << 16);
        for (int i = 0; i < 4; i++) { r.io.regs[AM_DIW_H + i] = (uint8_t)(h >> (8 * i)); r.io.regs[AM_DIW_V + i] = (uint8_t)(v >> (8 * i)); }
    }
    boot_apply_settings(&r.c, true);
    desc->init(&r.c, 0, 0);
    desc->release(&r.c, 0, 0);
    char msg[200];
    for (int s = 0; s < 4; s++) {
        CHECK_EQ(win_mount(&r.c, s, "/usb0/a.adf", msg, sizeof(msg)), 0);
    }
    for (int u = 0; u < 2; u++) {
        CHECK_EQ(sec_mount(&r.c, u, "/usb0/h.hdf", msg, sizeof(msg)), 0);
    }
    r.io.post(0, false, 3);
    sec_service(&r.c, 16);
    r.io.log_track(0, 7);
    mouse_sink_configure(desc->mouse);
    mouse_sink_reset();
    mouse_sink_motion(5, -3, 1);
    r.io.delay_ms(5);
    mouse_sink_pace(&r.c);
    for (int i = 0; i < 40; i++) {
        r.io.delay_ms(100);
        fbwin_poll(&r.c);
        OpResult pr;
        ops_call(&r.c, "media.poll", 0, 0, &pr);
    }
    CHECK_EQ(win_eject(&r.c, 0, msg, sizeof(msg)), 0);
    CHECK_EQ(sec_eject(&r.c, 1, msg, sizeof(msg)), 0);
    std::vector<std::string> bad;
    int w = 0, rd = 0;
    for (auto &x : r.io.log) {
        w++;
        if (!dec.wr.count(x.reg)) { char b[40]; snprintf(b, sizeof(b), "write %03X", (unsigned)x.reg); bad.push_back(b); }
    }
    for (uint32_t x : r.io.rdlog) {
        rd++;
        if (!dec.rd.count(x)) { char b[40]; snprintf(b, sizeof(b), "read %03X", (unsigned)x); bad.push_back(b); }
    }
    if (n_wr) *n_wr = w;
    if (n_rd) *n_rd = rd;
    return bad;
}

// T191: the clock. The setting Real-time clock Off writes nothing; On loads the board's time once (13 nibbles under the loader hold, then LOADED),
// a second release does not load again, and without a board clock the fixed date goes in.
static void rtc_case(const CoreDesc *desc)
{
    FakeFs fs;
    AmigaRig r(&fs, desc);
    r.io.have_time = true;
    int rs = r.st->find("Real-time clock (at next reset)");
    CHECK(rs >= 0);
    CHECK_EQ(desc->settings[rs].def, 0);                                       // default Off: the stock machine
    boot_apply_settings(&r.c, true);
    desc->init(&r.c, 0, 0);
    desc->release(&r.c, 0, 0);
    CHECK_EQ(r.io.regs[AM_RTC_EN] & 1, 0);
    CHECK_EQ(r.io.rtc_commits, 0);
    CHECK(!r.io.rtc_loaded);
    r.st->set(rs, 1);                                                          // On, at the next reset
    boot_apply_settings(&r.c, true);
    desc->init(&r.c, 0, 0);
    desc->release(&r.c, 0, 0);
    CHECK_EQ(r.io.regs[AM_RTC_EN] & 1, 1);
    CHECK_EQ(r.io.rtc_commits, 16);                                            // loader hold, 13 nibbles, zero the second, release the hold
    CHECK_EQ(r.io.rtc_unheld, 0);
    CHECK(r.io.rtc_loaded && !r.io.rtc_lhold);
    static const uint8_t want[13] = { 9, 0, 5, 0, 4, 1, 6, 0, 1, 1, 6, 2, 5 };   // S1 S10 MI1 MI10 H1 H10 D1 D10 MO1 MO10 Y1 Y10 W: 2026-11-06 14:05:09, Friday
    for (int i = 0; i < 13; i++) {
        CHECK_EQ(r.io.rtc_nib[i], want[i]);
    }
    desc->init(&r.c, 0, 0);                                                    // a machine reset keeps the time the machine has
    desc->release(&r.c, 0, 0);
    CHECK_EQ(r.io.rtc_commits, 16);
    r.io.rtc_loaded = false;                                                   // a reloaded bitstream: not loaded, and no board clock this time
    r.io.have_time = false;
    desc->init(&r.c, 0, 0);
    desc->release(&r.c, 0, 0);
    CHECK_EQ(r.io.rtc_commits, 32);
    CHECK(r.io.rtc_nib[11] == 2 && r.io.rtc_nib[10] == 6 && r.io.rtc_nib[9] == 0 && r.io.rtc_nib[8] == 1 && r.io.rtc_nib[7] == 0 && r.io.rtc_nib[6] == 1);   // 2026-01-01
}

// T206: "Mount DF0 and reset" is on .adf, mounts the file in DF0 and resets the machine; a file that cannot be mounted resets nothing.
// The reset is counted by the core's reset line (mode_reset).
static void mount_reset_case(const CoreDesc *desc)
{
    FakeFs fs;
    fs.put("/usb0/a.adf", blob(AM_ADF_SIZE, 3));
    AmigaRig r(&fs, desc);
    engines_of(&r.c);
    boot_apply_settings(&r.c, true);
    desc->init(&r.c, 0, 0);
    desc->release(&r.c, 0, 0);
    int c0 = r.io.reset_asserts;
    bool has = false;
    for (int i = 0; i < desc->nfiletypes; i++) {
        if (strcmp(desc->filetypes[i].ext, ".adf")) continue;
        const FileType &ft = desc->filetypes[i];
        CHECK_EQ(ft.nactions, 5);
        CHECK_STR(ft.actions[0].label, "Mount DF0");
        CHECK_STR(ft.actions[1].label, "Mount DF0 and reset");                 // the name of the other machines' "... and reset"
        CHECK_STR(ft.actions[1].op, "amiga.mount_reset");
        has = true;
    }
    CHECK(has);
    OpResult res;
    memset(&res, 0, sizeof(res));
    OpIn miss = in_str("path", "/usb0/none.adf");
    CHECK_EQ(ops_call(&r.c, "amiga.mount_reset", &miss, 1, &res), OPE_FAILED);
    CHECK_EQ(r.io.reset_asserts, c0);                                           // nothing mounted, nothing reset
    OpIn in = in_str("path", "/usb0/a.adf");
    memset(&res, 0, sizeof(res));
    CHECK_EQ(ops_call(&r.c, "amiga.mount_reset", &in, 1, &res), OPE_OK);
    CHECK_EQ(r.io.reset_asserts, c0 + 1);                                       // reset once
    char msg[100];
    CHECK_EQ(win_eject(&r.c, 0, msg, sizeof(msg)), 0);
}

// T316 P1: System Mode, the machine's standard (CHIPSET_CFG b1, which minimig.v takes in reset). The board's video function as a fake: it records the row the application asked
// the host's video for, so the family the host ended in can be read.
static int g_gw_row = 2;
void video_apply(int sys, int hdmi) { g_gw_row = video_mode_index(hdmi, sys); }
static void gw_as_handed_over(void)      // each block starts with the host in the mode of the hand-over (video_current), as at a power-on
{
    int s = -1, h = -1;
    if (video_unpack(video_current, &s, &h)) g_gw_row = video_mode_index(h, s);
}
static bool family_is(int sys)
{
    int s = -1, h = -1;
    return video_unpack(video_current, &s, &h) && s == sys && video_row_sys(g_gw_row) == sys;   // the application's family and the row the host was given
}

// T316 P1, a core with a picture window (fbwin.h; the A1200): its spec follows the standard. NTSC: origin 22 (the beam counter blanks 5 lines fewer:
// agnus_beamcounter.v VBSTOP_NTSC_VAL 20, VBSTOP_PAL_VAL 25), and the standard display window (DIWSTRT 0x2C81, DIWSTOP 0xF4C1 in NTSC, 0x2CC1 in PAL) gives a
// window centred on it that ends inside the lines every frame of the standard writes (NTSC 241 after the blanking, PAL 286). PAL is the window test_fbwin.cc
// knows (10, 270 lines).
static void fbwin_std_check(const CoreDesc *desc, bool ntsc)
{
    if (!desc->fbwin) return;
    const FbWinSpec &s = *desc->fbwin;
    CHECK_EQ(s.y_origin, ntsc ? 22 : 27);
    const int vs = 0x2C, ve = ntsc ? 0xF4 : 0x12C;
    FbWin w;
    CHECK(fbwin_compute(s, desc->video.w, desc->video.h / 2, 0x81, 0x1C1, (uint32_t)vs, (uint32_t)ve, &w));
    CHECK_EQ(2 * w.skip_y + w.lines, (vs - s.y_origin) + (ve - s.y_origin));     // centred on the display window
    CHECK(w.skip_y + w.lines <= (ntsc ? 241 : 286));
    CHECK_EQ(w.skip_y, ntsc ? 7 : 10);
    CHECK_EQ(w.lines, ntsc ? 230 : 270);
}

// S2 and D6: without a stored value the host's System decides where it names PAL 50 Hz or NTSC 60 Hz (HostCfgLayer and settings_start, the board's functions); no host.cfg
// and the host values the Amiga has no machine for (PAL 60 Hz, NTSC 50 Hz) give PAL, the standard the core has always run. S1: a change takes effect at the next reset (the
// steps of boot_cold_reset: hold, the reset rows, release); the Chipset bits stay; the Picture's family follows. ntsc_rows (T316 Q2): the rows the layer shows in NTSC (the
// A500's fixed window: 462 of 540), 0 = the view is not the operation's (the A1200's picture window follows the display window, fbwin_std_check).
static void sysmode_case(const CoreDesc *desc, uint32_t ntsc_rows)
{
    const std::string cfg = "/sd/cores/amiga.cfg";
    struct { const char *host; uint8_t b1; } cases[] = { { 0, 0 }, { "PAL 50 Hz", 0 }, { "NTSC 60 Hz", AM_CHS_NTSC }, { "PAL 60 Hz", 0 }, { "NTSC 50 Hz", 0 } };
    for (auto &k : cases) {
        FakeFs fs;
        if (k.host) fs.put_text(HOSTSHARE_CFG_PATH, std::string("[Video]\nSystem=") + k.host + "\n");
        HostCfgLayer hl(&fs);
        AmigaRig r(&fs, desc);
        r.st = new Settings(desc->settings, desc->nsettings, desc->store, &fs, cfg.c_str(), &hl);
        settings_start(r.st, SS_NORMAL);
        r.c.settings = r.st;
        Video vid(desc->video, &r.px, &r.io);
        r.c.video = &vid;
        vid.init();
        vid.show();
        const int i = r.st->find("System Mode"), ch = r.st->find("Chipset (at next reset)");
        CHECK(i > ch && ch >= 0);                                                      // after the Chipset row: its commit writes b1 as 0
        CHECK_EQ(desc->settings[i].def, 0);
        CHECK_EQ(desc->settings[i].when, WHEN_RESET);
        CHECK_STR(desc->settings[i].values[r.st->value(i)], k.b1 ? "NTSC" : "PAL");
        gw_as_handed_over();
        boot_apply_settings(&r.c, true);
        desc->init(&r.c, 0, 0);
        desc->release(&r.c, 0, 0);
        CHECK_EQ(r.io.regs[AM_CHIPSET_CFG] & AM_CHS_NTSC, k.b1);
        CHECK_EQ(r.io.regs[AM_CHIPSET_CFG] & (uint8_t)~AM_CHS_NTSC, desc->settings[ch].bind->bytes[desc->settings[ch].def]);
        CHECK(family_is(k.b1 ? VID_SYS_NTSC60 : VID_SYS_PAL50));
        fbwin_std_check(desc, k.b1 != 0);
        if (ntsc_rows) {
            CHECK_EQ(vid.view_w(), desc->video.w);
            CHECK_EQ(vid.view_h(), k.b1 ? ntsc_rows : desc->video.h);
            if (k.b1) {                                                                // T344: a doubled mode writes every row, also on an NTSC machine; back to 462 when it ends
                OpResult pr;
                r.io.regs[AM_STATUS] |= AM_ST_DBL;
                ops_call(&r.c, "amiga.poll", 0, 0, &pr);
                CHECK_EQ(vid.view_h(), desc->video.h);
                r.io.regs[AM_STATUS] &= (uint8_t)~AM_ST_DBL;
                ops_call(&r.c, "amiga.poll", 0, 0, &pr);
                CHECK_EQ(vid.view_h(), ntsc_rows);
            }
        }
    }
    {
        FakeFs fs;
        fs.put_text(cfg, std::string("[") + desc->store + "]\nSystem Mode=NTSC\nChipset (at next reset)=ECS\n\n");
        AmigaRig r(&fs, desc);
        r.st = new Settings(desc->settings, desc->nsettings, desc->store, &fs, cfg.c_str(), 0);
        settings_start(r.st, SS_NORMAL);
        r.c.settings = r.st;
        Video vid(desc->video, &r.px, &r.io);
        r.c.video = &vid;
        vid.init();
        vid.show();
        const int i = r.st->find("System Mode");
        gw_as_handed_over();
        boot_apply_settings(&r.c, true);
        desc->init(&r.c, 0, 0);
        desc->release(&r.c, 0, 0);
        CHECK_EQ(r.io.regs[AM_CHIPSET_CFG], AM_CHS_ECS | AM_CHS_NTSC);
        CHECK(family_is(VID_SYS_NTSC60));
        fbwin_std_check(desc, true);
        if (ntsc_rows) CHECK_EQ(vid.view_h(), ntsc_rows);
        OpResult res;
        memset(&res, 0, sizeof(res));
        OpIn set[] = { in_str("key", "System Mode"), in_str("value", "PAL") };
        CHECK_EQ(ops_call(&r.c, "settings.set", set, 2, &res), OPE_OK);             // the person chooses PAL: it takes effect at the next reset
        CHECK_EQ(r.st->value(i), 0);
        CHECK_EQ(r.io.regs[AM_CHIPSET_CFG], AM_CHS_ECS | AM_CHS_NTSC);
        CHECK(family_is(VID_SYS_NTSC60));
        fbwin_std_check(desc, true);
        desc->init(&r.c, 0, 0);                                                         // the cold reset: hold, the reset rows, release
        boot_apply_settings(&r.c, false);
        desc->release(&r.c, 0, 0);
        CHECK_EQ(r.io.regs[AM_CHIPSET_CFG], AM_CHS_ECS);
        CHECK(family_is(VID_SYS_PAL50));
        fbwin_std_check(desc, false);
        if (ntsc_rows) CHECK_EQ(vid.view_h(), desc->video.h);
        r.st->set(i, 1);
        desc->init(&r.c, 0, 0);
        boot_apply_settings(&r.c, false);
        desc->release(&r.c, 0, 0);
        CHECK_EQ(r.io.regs[AM_CHIPSET_CFG], AM_CHS_ECS | AM_CHS_NTSC);
        CHECK(family_is(VID_SYS_NTSC60));
        fbwin_std_check(desc, true);
        if (ntsc_rows) CHECK_EQ(vid.view_h(), ntsc_rows);
    }
}

int main()
{
    mount_reset_case(&amiga_desc);
    rtc_case(&amiga_desc);
    sysmode_case(&amiga_desc, 462);
    Decode dec = read_decode(COREAPP_DIR "/../cores/amiga/rtl/trx/amiga_regs.v");
    CHECK(dec.wr.count(AM_CTRL) && dec.wr.count(AM_HDF_MOUNT) && dec.wr.count(AM_MOUSE_DY) && dec.rd.count(AM_STATUS) && dec.rd.count(AM_FEAT));
    CHECK(!dec.wr.count(AM_FB_SKIP_X) && dec.rd.count(AM_DIW_V));             // the decode is the A500's: the display window (T346), no crop window

    // the A500 record: the application touches nothing the gateware does not decode, and it does touch the machine (not vacuous)
    int nw = 0, nr = 0;
    std::vector<std::string> bad = outside(&amiga_desc, dec, &nw, &nr);
    for (auto &b : bad) printf("A500 uses a register its gateware does not have: %s\n", b.c_str());
    CHECK_EQ(bad.size(), 0);
    printf("A500: %d writes, %d reads\n", nw, nr);
    CHECK(nw > 30 && nr > 50);
    CHECK(amiga_desc.fbwin == 0 && amiga_desc.sector_media && amiga_desc.window_media && amiga_desc.mouse);

    // what the old application gave the A500 is in the record: four drives with the dirty log, three hard disks (T295), the mouse, Kickstart 1.3, 512K/OCS
    CHECK_EQ(amiga_desc.window_media->nslots, 4);
    CHECK_EQ(amiga_desc.sector_media->nunits, 3);
    CHECK_EQ(amiga_desc.romset->want, KS_VER_13);
    CHECK_STR(amiga_desc.cor_name, "Amiga (OCS/ECS, 68000)");
    CHECK_EQ(amiga_desc.settings[4].nvalues, 2);                               // OCS, ECS: no AGA on a 68000 machine
    DONE("test_amiga500");
}
