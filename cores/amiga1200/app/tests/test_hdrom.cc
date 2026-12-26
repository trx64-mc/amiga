// T370: what the application puts at the Amiga's $F00000 (amiga_hdrom.cc), for every Kickstart, at every release of the machine. The same file in both cores' app/tests.
#include "check.h"
#include "fakes.h"
#include "cores.h"
#include "ctx.h"
#include "amiga_hdrom.h"
#include "instfiles.h"
// a second build of the same source whose .cor holds what the test says
static std::vector<uint8_t> g_file;
static int g_answer = -1, g_asked = 0;
static int cor_stub(CoreCtx *, const char *rel, uint8_t *buf, uint32_t cap)
{
    g_asked++;
    CHECK_STR(rel, "hd-driver/lide.rom");
    if (g_answer < 0) return g_answer;
    CHECK(g_file.size() <= cap);
    memcpy(buf, g_file.data(), g_file.size());
    return (int)g_file.size();
}
#define core_file_from_cor cor_stub
#define hdrom_load hdrom_load_cor
#define hdrom_kick_version hdrom_kick_version_cor
#include "amiga_hdrom.cc"
#undef core_file_from_cor
#undef hdrom_load
#undef hdrom_kick_version
#ifdef TEST_APP_A1200
extern const CoreDesc amiga1200_desc;
#define THE_DESC amiga1200_desc
#else
extern const CoreDesc amiga_desc;
#define THE_DESC amiga_desc
#endif
const CoreDesc *const core_table[] = { &THE_DESC, 0 };

struct Rig {
    FakeIo io; FakeFs fs; CoreCtx c;
    Rig()
    {
        memset(&c, 0, sizeof(c));
        c.desc = &THE_DESC; c.io = &io; c.fs = &fs;
        std::vector<uint8_t> junk(0x10000, 0xA5);
        io.ddr_write(HDROM_AT, junk.data(), (uint32_t)junk.size());
    }
    void kick(int version, long name_at)
    {
        std::vector<uint8_t> k(HDROM_KICK_SIZE, 0x73);                 // 's' everywhere: the name's first letter is no name
        const uint8_t h[16] = { 0x11, (uint8_t)(version < 36 ? 0x11 : 0x14), 0x4E, 0xF9, 0, 0xFC, 0, 0xD2, 0, 0, 0xFF, 0xFF, 0, (uint8_t)version, 0, 5 };
        memcpy(&k[0], h, 16);
        if (name_at >= 0) memcpy(&k[(size_t)name_at], "scsi.device", 11);
        io.ddr_write(HDROM_KICK, k.data(), (uint32_t)k.size());
    }
    bool zeros() { std::vector<uint8_t> b(HDROM_SIZE, 1); io.ddr_read(HDROM_AT, b.data(), HDROM_SIZE); for (uint8_t v : b) if (v) return false; return true; }
};

int main(void)
{
    // the name anywhere, also across two pieces of the search and at the very end
    for (long at : { 0x6288L, 4096L - 5, 4096L * 3, 0x7FFFFL - 10 }) {
        Rig r; r.kick(40, at);
        CHECK_EQ(hdrom_load(&r.c), HDROM_NOT_NEEDED); CHECK(r.zeros()); CHECK_EQ(hdrom_kick_version(&r.c), 40);
    }
    for (int v : { 34, 37 }) {                                     // no driver in the ROM, and no .cor to take ours from: zeros, never what the memory held
        Rig r; r.kick(v, -1);
        CHECK_EQ(hdrom_load(&r.c), HDROM_MISSING); CHECK(r.zeros()); CHECK_EQ(hdrom_kick_version(&r.c), v);
    }
    { Rig r; CHECK_EQ(hdrom_kick_version(&r.c), 0); }
    { Rig r; r.kick(33, -1); g_asked = 0; CHECK_EQ(hdrom_load_cor(&r.c), HDROM_TOO_OLD); CHECK(r.zeros()); CHECK_EQ(g_asked, 0); }      // 1.2: no driver, the .cor is not read
    {   // the driver of the .cor: its bytes, zeros behind them; read once; gone with a Kickstart that has its own, back with one that has none
        Rig r; r.kick(34, -1);
        for (int bad : { -1, -2 }) { g_answer = bad; CHECK_EQ(hdrom_load_cor(&r.c), HDROM_MISSING); CHECK(r.zeros()); }
        for (int i = 0; i < 25853; i++) g_file.push_back((uint8_t)(i * 7 + (i >> 8) + 1));
        g_answer = 0; g_asked = 0;
        for (int round = 0; round < 3; round++) {
            CHECK_EQ(hdrom_load_cor(&r.c), HDROM_DRIVER);
            std::vector<uint8_t> b(HDROM_SIZE), want(g_file); want.resize(HDROM_SIZE, 0);
            r.io.ddr_read(HDROM_AT, b.data(), HDROM_SIZE);
            CHECK(b == want);
            r.kick(40, 0x100); CHECK_EQ(hdrom_load_cor(&r.c), HDROM_NOT_NEEDED); CHECK(r.zeros());
            r.kick(round ? 37 : 34, -1);
        }
        CHECK_EQ(g_asked, 1);
    }
    {   // the release of the machine writes the place, whatever led to it
        Rig r; r.kick(34, -1);
        char m[80];
        THE_DESC.init(&r.c, m, sizeof(m)); CHECK(!r.zeros());
        THE_DESC.release(&r.c, m, sizeof(m)); CHECK(r.zeros());
    }
    DONE("hdrom");
}
