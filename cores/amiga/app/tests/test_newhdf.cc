// T343: "Create blank HDF" of the Amiga cores. The image is read back by checkers written here from the format definitions (RDB, PART, FFS boot, root and bitmap blocks), not by the
// builder, on a sparse medium (a 4 GB file holds only the blocks that were written; an unwritten block reads as 0xA5, what an old medium may hold). The same file in both cores' app/tests.
#include <map>
#include <string>
#include <vector>
#include "check.h"
#include "fakes.h"
#include "cores.h"
#include "ops_glue.h"
#include "menuctl.h"
#include "keyboard.h"
#include "lib_skel.h"
#include "newhdf.h"
#ifdef TEST_APP_A1200
extern const CoreDesc amiga1200_desc;
#define THE_DESC amiga1200_desc
#else
extern const CoreDesc amiga_desc;
#define THE_DESC amiga_desc
#endif
const CoreDesc *const core_table[] = { &THE_DESC, 0 };

typedef std::vector<uint8_t> Bytes;

struct SparseFile { uint64_t size = 0; std::map<uint64_t, Bytes> blk; };

struct SparseFs : CoreFs {
    std::map<std::string, SparseFile> files;
    uint64_t room = 100ull << 30, cap = ~0ull;                         // cap: the file grows no further, and the write says nothing
    int writes = 0, fail_at = -1, syncs = 0;
    bool sync_ok = true, rw = true;
    struct F : CoreFile {
        SparseFs *fs; SparseFile *f;
        uint64_t size() { return f->size; }
        bool writable() { return fs->rw; }
        bool read(uint64_t, void *, uint32_t) { return false; }
        bool write(uint64_t off, const void *p, uint32_t n)
        {
            if (fs->fail_at >= 0 && fs->writes >= fs->fail_at) return false;
            fs->writes++;
            CHECK(off % 512 == 0 && n == 512);
            f->blk[off / 512] = Bytes((const uint8_t *)p, (const uint8_t *)p + n);
            if (off + n > f->size) f->size = off + n < fs->cap ? off + n : fs->cap;
            return true;
        }
        bool sync() { fs->syncs++; return fs->sync_ok; }
    };
    int open_files = 0;
    int list(const char *, FsEntry *, int) { return 0; }
    bool stat(const char *p, uint64_t *s, bool *d)
    {
        if (!strcmp(p, "/usb0") || !strcmp(p, "/usb0/hd") || !strcmp(p, "/usb0/hd/")) { *d = true; *s = 0; return true; }
        auto i = files.find(p);
        if (i == files.end()) return false;
        *d = false; *s = i->second.size;
        return true;
    }
    int load(const char *, void *, uint32_t) { return -1; }
    bool save(const char *p, const void *b, uint32_t n)
    {
        SparseFile f; f.size = n; f.blk[0] = Bytes((const uint8_t *)b, (const uint8_t *)b + n);
        files[p] = f;
        return true;
    }
    bool remove(const char *p) { return files.erase(p) != 0; }
    CoreFile *open(const char *p, bool) { auto i = files.find(p); if (i == files.end()) return 0; F *f = new F; f->fs = this; f->f = &i->second; open_files++; return f; }
    void close(CoreFile *f) { delete static_cast<F *>(f); open_files--; }
    bool free_bytes(const char *p, uint64_t *out) { uint64_t s; bool d; if (!stat(p, &s, &d) || !d) return false; *out = room; return true; }   // the board's FileManager knows no path that is not there
};

static uint32_t be(const Bytes &b, int l) { const uint8_t *p = &b[(size_t)l * 4]; return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3]; }
static uint32_t sum(const Bytes &b, int longs) { uint32_t s = 0; for (int i = 0; i < longs; i++) s += be(b, i); return s; }

// the image as the gateware (nanomig.v: longs 16, 17, 18 of the RDSK block), the boot ROM and FFS read it
static void check_image(const SparseFile &f, const char *volname, int parts = 1, uint32_t dostype = 0x444F5303u)
{
    auto blk = [&](uint64_t b) { auto i = f.blk.find(b); return i == f.blk.end() ? Bytes(512, 0xA5) : i->second; };
    Bytes r = blk(0);
    CHECK(!memcmp(&r[0], "RDSK", 4));
    CHECK_EQ(be(r, 1), 64); CHECK_EQ(sum(r, 64), 0); CHECK_EQ(be(r, 4), 512);
    uint64_t cyl = be(r, 16), sec = be(r, 17), heads = be(r, 18);
    CHECK_EQ(cyl * sec * heads * 512, f.size);
    CHECK(cyl <= 65535);
    const bool old = dostype == 0x444F5300u;                           // #525: a cylinder of at most 64 KB, Workbench 1.3 takes one in memory to initialize a disk
    CHECK_EQ(heads, old ? 2u : 16u); CHECK(!old || heads * sec * 512 <= 65536);
    CHECK_EQ(be(r, 36), heads * sec); CHECK_EQ(be(r, 33) + 1, be(r, 34) * heads * sec); CHECK_EQ(be(r, 35), cyl - 1);
    uint64_t next = be(r, 7), end = be(r, 34);                                 // the partition list: one behind the other, without a gap
    for (int pi = 0; pi < parts; pi++) {
    const std::string vs = pi ? std::string(volname) + "-" + (char)('1' + pi) : volname;
    const char *vol = vs.c_str();
    Bytes p = blk(next);
    next = be(p, 4);
    CHECK(!memcmp(&p[0], "PART", 4)); CHECK_EQ(sum(p, 64), 0); CHECK_EQ(next == 0xFFFFFFFFu, pi == parts - 1);
    CHECK_EQ(be(p, 5) & 1, pi == 0);                                   // the first is bootable
    CHECK_EQ(p[36], 3); CHECK(!memcmp(&p[37], "DH", 2)); CHECK_EQ(p[39], '0' + pi);
    CHECK_EQ(be(p, 33), 128); CHECK_EQ(be(p, 35), heads); CHECK_EQ(be(p, 37), sec); CHECK_EQ(be(p, 48), dostype);
    uint64_t low = be(p, 41), high = be(p, 42), reserved = be(p, 38);
    CHECK(low == end && high >= low && high < cyl); end = high + 1;
    if (pi == parts - 1) CHECK_EQ(high, cyl - 1);
    uint64_t base = low * heads * sec, n = (high - low + 1) * heads * sec;
    if (dostype == 0x444F5300u) CHECK(n <= 2 + 25 * 4064);             // the root block of the old file system has no bitmap extension
    Bytes b0 = blk(base), b1 = blk(base + 1);
    CHECK_EQ(be(b0, 0), dostype);
    uint64_t s = 0;
    for (int i = 0; i < 128; i++) s += (uint64_t)be(b0, i) + be(b1, i);
    while (s >> 32) s = (s & 0xFFFFFFFFu) + (s >> 32);
    CHECK_EQ(s, 0xFFFFFFFFu);
    uint64_t root = (reserved + n - 1) / 2;                            // where FFS looks for it
    CHECK_EQ(be(b0, 2), root);
    Bytes rt = blk(base + root);
    CHECK_EQ(be(rt, 0), 2); CHECK_EQ(be(rt, 3), 72); CHECK_EQ(be(rt, 127), 1); CHECK_EQ(sum(rt, 128), 0); CHECK_EQ(be(rt, 78), 0xFFFFFFFFu);
    for (int i = 6; i < 78; i++) CHECK_EQ(be(rt, i), 0);               // no file
    CHECK_EQ(rt[432], strlen(vol)); CHECK(!memcmp(&rt[433], vol, strlen(vol)));
    std::vector<uint64_t> pages; std::map<uint64_t, bool> used;
    used[root] = true;
    for (int i = 0; i < 25; i++) if (be(rt, 79 + i)) pages.push_back(be(rt, 79 + i));
    for (uint64_t e = be(rt, 104); e; ) { used[e] = true; Bytes x = blk(base + e); for (int i = 0; i < 127; i++) if (be(x, i)) pages.push_back(be(x, i)); e = be(x, 127); }
    CHECK_EQ(pages.size(), (n - 2 + 4063) / 4064);
    for (uint64_t g : pages) { CHECK(g < n && !used.count(g)); used[g] = true; }
    long bad = 0, nfree = 0;
    for (size_t k = 0; k < pages.size(); k++) {
        Bytes m = blk(base + pages[k]);
        if (sum(m, 128)) bad++;
        for (int i = 0; i < 4064; i++) {
            uint64_t b = 2 + k * 4064 + (uint64_t)i;
            bool fr = be(m, 1 + i / 32) >> (i % 32) & 1;
            if (fr != (b < n && !used.count(b))) bad++;
            nfree += fr;
        }
    }
    CHECK_EQ(bad, 0);
    CHECK_EQ(nfree, (long)(n - 2 - used.size()));
    if (dostype == 0x444F5300u) CHECK_EQ(be(rt, 104), 0);
    }
}

struct CoreRig {
    FakeIo io;
    CoreCtx c;
    FakeFs fs;
    Settings *st;
    explicit CoreRig(const CoreDesc *d)
    {
        memset(&c, 0, sizeof(c));
        c.desc = d;
        c.io = &io;
        c.fs = &fs;
        st = new Settings(d->settings, d->nsettings, d->store, &fs, "/sd/cores/x.cfg", 0);
        st->load();
        c.settings = st;
    }
};

static int create(CoreRig &r, const char *path, OpResult *res)
{
    OpIn in[1] = { in_str("path", path) };
    return ops_call(&r.c, "amiga.create_hdf", in, 1, res);
}

int main(void)
{
    // ---- the text of the prompt
    struct { const char *t, *name; uint32_t mb; bool ok; } const cases[] = {
        { "work 250MB", "work", 250, true }, { "work", "work", 0, true }, { "2GB", "", 2048, true }, { "", "", 0, true }, { "my disk 0.5gb ", "my disk", 512, true },
        { "4GB", "", 4095, true }, { "x 5GB", "", 0, false }, { "x 9MB", "", 0, false }, { "x 10MB", "x", 10, true }, { "x 4095MB", "x", 4095, true }, { "x 4096MB", "", 0, false },
        { "x 99999999999GB", "", 0, false }, { "GB", "GB", 0, true }, { "a 1.5.2GB", "a 1.5.2GB", 0, true }, { "a250MB", "a250MB", 0, true },
    };
    for (auto &c : cases) {
        char n[40]; uint32_t mb = 0;
        CHECK_EQ(nh_parse(c.t, n, sizeof(n), &mb), c.ok);
        if (c.ok) { CHECK_STR(n, c.name); CHECK_EQ(mb, c.mb); }
    }
    // ---- the images: the smallest, one without and with bitmap extension blocks, the largest
    for (const char *t : { "a 10MB", "a 20MB", "a 48MB", "a 52MB", "a 500MB", "a 2GB", "a 4095MB" }) {
        CoreRig r(&THE_DESC); SparseFs fs; r.c.fs = &fs;
        OpResult res;
        CHECK_EQ(create(r, (std::string("/usb0/hd/") + t).c_str(), &res), 0);
        CHECK_EQ(fs.files.size(), 1u); CHECK(fs.files.count("/usb0/hd/a.hdf") == 1); CHECK_EQ(fs.open_files, 0); CHECK_EQ(fs.syncs, 1);
        if (fs.files.count("/usb0/hd/a.hdf")) check_image(fs.files["/usb0/hd/a.hdf"], "a");
        CHECK(fs.files["/usb0/hd/a.hdf"].size < (1ull << 32));
        if (const char *out = getenv("NEWHDF_OUT")) {                  // the image as a sparse file, for amitools (rdbtool, xdftool: spec T343 S5)
            const SparseFile &f = fs.files["/usb0/hd/a.hdf"];
            FILE *o = fopen((std::string(out) + "/" + (t + 2) + ".hdf").c_str(), "wb");
            for (auto &b : f.blk) { fseeko(o, (off_t)(b.first * 512), SEEK_SET); fwrite(b.second.data(), 1, 512, o); }
            fclose(o);
        }
    }
    {   // a size alone: the free name; an existing file keeps its bytes
        CoreRig r(&THE_DESC); SparseFs fs; r.c.fs = &fs;
        OpResult res;
        CHECK_EQ(create(r, "/usb0/hd/20MB", &res), 0); CHECK_EQ(create(r, "/usb0/hd/20MB", &res), 0);
        CHECK(fs.files.count("/usb0/hd/blank.hdf") == 1 && fs.files.count("/usb0/hd/blank2.hdf") == 1);
        int w = fs.writes;
        CHECK(create(r, "/usb0/hd/blank 30MB", &res) != 0); CHECK_EQ(fs.writes, w); CHECK_EQ(fs.files.size(), 2u);
        CHECK(strstr(res.msg, "not overwritten") != 0);
        CHECK(create(r, "/usb0/hd/x 5GB", &res) != 0); CHECK(strstr(res.msg, "4095MB") != 0); CHECK_EQ(fs.files.size(), 2u);
        fs.room = 10u << 20;
        CHECK(create(r, "/usb0/hd/y 20MB", &res) != 0); CHECK(strstr(res.msg, "free") != 0); CHECK_EQ(fs.writes, w); CHECK_EQ(fs.files.size(), 2u);
    }
    // ---- every write that fails, and the sync: no file is left (the control of S4: without a failure there is one, above)
    {   // a full medium the free space did not tell: the write past the end stops short
        CoreRig r(&THE_DESC); SparseFs fs; r.c.fs = &fs; fs.cap = 30u << 20;
        OpResult res;
        CHECK(create(r, "/usb0/hd/z 40MB", &res) != 0); CHECK(fs.files.empty()); CHECK_EQ(fs.open_files, 0);
    }
    for (int k = 0; k < 14; k++) {
        CoreRig r(&THE_DESC); SparseFs fs; r.c.fs = &fs;
        OpResult res;
        if (k < 13) fs.fail_at = k; else fs.sync_ok = false;
        CHECK(create(r, "/usb0/hd/z 40MB", &res) != 0); CHECK(fs.files.empty()); CHECK_EQ(fs.open_files, 0);
    }
    {   // in steps, as the menu runs it: progress grows, the RDB is the last block, a cancel leaves nothing
        CoreRig r(&THE_DESC); SparseFs fs; r.c.fs = &fs;
        OpResult res; int steps = 0, last = -1;
        r.c.job_step = true;
        do {
            CHECK_EQ(create(r, "/usb0/hd/s 500MB", &res), 0);
            CHECK(r.c.job_pct >= last); last = r.c.job_pct; steps++;
            if (res.more) CHECK(be(fs.files["/usb0/hd/s.hdf"].blk[0], 0) == 0);
        } while (res.more && steps < 1000);
        CHECK(steps > 16); CHECK_EQ(last, 100); check_image(fs.files["/usb0/hd/s.hdf"], "s");
        for (int i = 0; i < 5; i++) create(r, "/usb0/hd/c 500MB", &res);
        CHECK_EQ(fs.files.size(), 2u);
        r.c.job_cancel = true;
        CHECK_EQ(create(r, "/usb0/hd/c 500MB", &res), 0); CHECK(!res.more); CHECK_EQ(fs.files.size(), 1u); CHECK_EQ(fs.open_files, 0);
    }
    {   // what the prompt starts with
        CoreRig r(&THE_DESC);
        CHECK_STR(ops_state(&r.c, "amiga.suggest.hdf"), "blank 500MB");
    }
    // ---- T370: a Kickstart 1.x in the window: the old file system, more partitions above 50 MB, its own limit; 2.04 as before
    struct { int kick; const char *t; int parts; } const olds[] = { { 34, "a", 1 }, { 33, "a 10MB", 1 }, { 34, "a 50MB", 1 }, { 34, "a 51MB", 2 }, { 34, "a 100MB", 3 }, { 34, "a 197MB", 4 }, { 37, "a", 0 }, { 40, "a 500MB", 0 } };
    for (auto &c : olds) {
        CoreRig r(&THE_DESC); SparseFs fs; r.c.fs = &fs;
        uint8_t k[16] = { 0x11, 0x11, 0x4E, 0xF9, 0, 0xFC, 0, 0xD2, 0, 0, 0xFF, 0xFF, 0, (uint8_t)c.kick, 0, 5 };
        if (c.kick >= 36) k[1] = 0x14;
        r.io.ddr_write(0x780000, k, sizeof(k));
        OpResult res;
        CHECK_EQ(create(r, (std::string("/usb0/hd/") + c.t).c_str(), &res), 0);
        const SparseFile &f = fs.files["/usb0/hd/a.hdf"];
        if (c.parts) check_image(f, "a", c.parts, 0x444F5300u); else check_image(f, "a");
        CHECK_EQ(strstr(res.msg, "old file system") != 0, c.parts != 0); CHECK_EQ(strstr(res.msg, "DH0 to DH") != 0, c.parts > 1);
        CHECK_STR(ops_state(&r.c, "amiga.suggest.hdf"), c.parts ? "blank 50MB" : "blank 500MB");
        if (c.parts) { CHECK(create(r, "/usb0/hd/b 198MB", &res) != 0); CHECK(strstr(res.msg, "197MB") != 0); CHECK_EQ(fs.files.size(), 1u); }
        if (const char *out = getenv("NEWHDF_OUT")) {
            FILE *o = fopen((std::string(out) + "/k" + std::to_string(c.kick) + "-" + std::to_string(f.size >> 20) + ".hdf").c_str(), "wb");
            for (auto &b : f.blk) { fseeko(o, (off_t)(b.first * 512), SEEK_SET); fwrite(b.second.data(), 1, 512, o); }
            fseeko(o, (off_t)f.size - 1, SEEK_SET); fputc(0, o);
            fclose(o);
        }
    }
    DONE("newhdf");
}
