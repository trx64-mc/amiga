// T362: the shared folder's host side against the driver's own requests (driver_model.h), through every action and error path. The medium is a model (FakeFs) with switches for a
// medium that is gone and one that is read only. Scenarios: S2 a file that appears between two listings, S3 files read and written byte for byte, directories, rename, delete,
// S4 the medium (any CoreFs: the SD card, a stick, a network drive are the same calls), S5 no folder / medium gone / bad packets answered, S6 reset, eject and a changed folder.
#include "driver_model.h"
#include <map>
#include <set>
#include <stdio.h>
#include <stdlib.h>
#include <algorithm>

static int g_fail = 0, g_n = 0;
#define CHECK(c) do { g_n++; if (!(c)) { g_fail++; printf("FAIL line %d: %s\n", __LINE__, #c); } } while (0)

typedef std::vector<uint8_t> Bytes;
struct FakeFs : CoreFs {
    std::map<std::string, Bytes> files;
    std::map<std::string, uint32_t> mtime;                   // fdate << 16 | ftime
    std::set<std::string> dirs;
    bool gone = false, ro = false;
    int opens = 0, closes = 0;
    static std::string parent(const std::string &p) { size_t s = p.rfind('/'); return s == std::string::npos ? "" : p.substr(0, s); }
    FakeFs() { dirs.insert("/usb0"); dirs.insert("/usb0/share"); }
    void put(const std::string &p, const std::string &d) { files[p] = Bytes(d.begin(), d.end()); }
    int list(const char *dir, FsEntry *out, int max)
    {
        if (gone || !dirs.count(dir)) return -1;
        int n = 0;
        std::string d = dir;
        for (auto &f : files) if (parent(f.first) == d && n < max) {
            FsEntry &e = out[n++]; memset(&e, 0, sizeof e); snprintf(e.name, sizeof e.name, "%s", f.first.substr(d.size() + 1).c_str()); e.size = f.second.size();
            e.fdate = (uint16_t)(mtime[f.first] >> 16); e.ftime = (uint16_t)mtime[f.first];
        }
        for (auto &s : dirs) if (parent(s) == d && n < max) { FsEntry &e = out[n++]; memset(&e, 0, sizeof e); snprintf(e.name, sizeof e.name, "%s", s.substr(d.size() + 1).c_str()); e.dir = true; }
        return n;
    }
    bool stat(const char *path, uint64_t *size, bool *dir)
    {
        if (gone) return false;
        if (dirs.count(path)) { *dir = true; *size = 0; return true; }
        auto f = files.find(path); if (f == files.end()) return false;
        *dir = false; *size = f->second.size(); return true;
    }
    int load(const char *, void *, uint32_t) { return -1; }
    bool save(const char *path, const void *buf, uint32_t len)
    {
        if (gone || ro || !dirs.count(parent(path))) return false;
        files[path] = Bytes((const uint8_t *)buf, (const uint8_t *)buf + len); return true;
    }
    bool remove(const char *path)
    {
        if (gone || ro) return false;
        if (dirs.count(path)) { for (auto &f : files) if (parent(f.first) == path) return false; dirs.erase(path); return true; }
        return files.erase(path) > 0;
    }
    struct F : CoreFile {
        FakeFs *fs; std::string p; bool w;
        uint64_t size() { return fs->files[p].size(); }
        bool writable() { return w && !fs->ro; }
        bool read(uint64_t off, void *buf, uint32_t len) { if (fs->gone || off + len > size()) return false; memcpy(buf, fs->files[p].data() + off, len); return true; }
        bool write(uint64_t off, const void *buf, uint32_t len)
        {
            if (fs->gone || !writable()) return false;
            Bytes &b = fs->files[p]; if (b.size() < off + len) b.resize((size_t)(off + len)); memcpy(b.data() + off, buf, len); return true;
        }
        bool sync() { return true; }
    };
    CoreFile *open(const char *path, bool rw)
    {
        if (gone || !files.count(path)) return 0;
        F *f = new F; f->fs = this; f->p = path; f->w = rw; opens++; return f;
    }
    void close(CoreFile *f) { delete static_cast<F *>(f); closes++; }
    bool free_bytes(const char *, uint64_t *out) { *out = 1000 * 512; return !gone; }
    bool writable(const char *) { return !ro; }
    bool mkdir(const char *path) { if (gone || ro || !dirs.count(parent(path))) return false; dirs.insert(path); return true; }
    bool rename(const char *a, const char *b)
    {
        if (gone || ro || !dirs.count(parent(b))) return false;
        auto f = files.find(a); if (f != files.end()) { files[b] = f->second; files.erase(a); return true; }
        if (dirs.count(a)) { dirs.erase(a); dirs.insert(b); return true; }
        return false;
    }
};

static std::string latin(const char *utf8) { return utf8; }
static void test_all()
{
    FakeFs fs;
    Share sh;
    sh.bind(&fs);
    Driver d;
    d.sh = &sh;

    // no folder chosen: an empty root in memory. AmigaVision's S:mount-misterfs and avs-vadjust go through: Disk.info is not there and is copied into nothing, ags_boot is not there
    int32_t er;
    uint8_t tab[1024], got1[1024];
    for (int i = 0; i < 1024; i++) tab[i] = (uint8_t)(i * 3 + 1);
    uint32_t gen0, gen;
    CHECK(sh.number() == 0 && !sh.crop_table(&gen0));
    auto r = d.locate(0, "MiSTer:", -2);
    CHECK(r.res1 == 1 && r.key == SHARE_ROOT_KEY);
    CHECK(d.locate(0, "MiSTer:Disk.info", -2).res2 == 205 && d.locate(0, "MiSTer:ags_boot", -2).res2 == 205 && d.find(1005, 0, "MiSTer:ags_boot").res2 == 205);
    auto e0 = d.examine(r.key);
    CHECK(e0.ok && e0.type == 2 && e0.name == "Shared" && d.examine_next(r.key, e0.disk_key).err == 232);
    r = d.find(1006, 0, "MiSTer:Disk.info");
    CHECK(r.res1 == 1 && d.write(r.key, tab, 296, &er) == 296);
    CHECK(d.seek(r.key, 0, -1).res1 == 296 && d.read(r.key, got1, 10, &er) == 0 && d.examine_fh(r.key).size == 296 && d.end(r.key).res1 == 1);
    CHECK(d.locate(0, "MiSTer:Disk.info", -2).res2 == 205);              // written into nothing
    CHECK(d.mkdir(0, "x").res2 == 214 && d.del(0, "x").res2 == 205 && d.rename(0, "x", 0, "y").res2 == 205);
    { uint32_t tt, uu; d.info(&tt, &uu); CHECK(tt == 10); }
    r = d.find(1006, 0, "MiSTer:Amiga_vadjust.dat");
    CHECK(r.res1 == 1);
    for (int i = 0; i < 1024; i += 16) CHECK(d.write(r.key, tab + i, 16, &er) == 16);
    CHECK(!sh.crop_table(&gen) && gen == gen0);                            // not before the file is closed
    CHECK(d.end(r.key).res1 == 1);
    { const uint8_t *t = sh.crop_table(&gen); CHECK(t && gen != gen0 && !memcmp(t, tab, 1024)); }
    r = d.find(1004, 0, "MINIMIG_VADJUST.DAT");                          // an update writes into the table that is there
    CHECK(r.res1 == 1 && d.seek(r.key, 0, -1).res1 == 0);
    { const uint8_t nine[2] = { 9, 9 }; CHECK(d.write(r.key, nine, 2, &er) == 2 && d.end(r.key).res1 == 1); }
    { const uint8_t *t = sh.crop_table(&gen); CHECK(t && t[0] == 9 && t[1] == 9 && t[2] == tab[2]); }
    CHECK(d.free_lock(5).res1 == 1 && d.end(5).res1 == 1);               // closing is always answered with success
    sh.set_root("/usb0/nothing");                              // kept: its medium may come later; until then "no disk"
    CHECK(!strcmp(sh.root(), "/usb0/nothing") && d.locate(0, "one.txt", -2).res2 == 226);
    sh.set_root("/usb0/share");
    CHECK(!strcmp(sh.root(), "/usb0/share") && sh.number() == 2 && sh.crop_table(&gen));   // the table stays when the folder changes

    // S1: the volume lists the folder; S2: a file that appears between two listings
    fs.put("/usb0/share/one.txt", "hello");
    fs.mtime["/usb0/share/one.txt"] = (uint32_t)(((2026 - 1980) << 9 | 12 << 5 | 25) << 16) | (10 << 11 | 30 << 5 | 5);
    fs.dirs.insert("/usb0/share/Sub");
    r = d.locate(0, "", -2);
    CHECK(r.res1 == 1 && r.key);
    uint32_t root = r.key;
    auto e = d.examine(root);
    CHECK(e.ok && e.type == 2 && e.name == "Shared" && e.disk_key == 666);
    std::vector<std::string> names;
    uint32_t dk = e.disk_key;
    for (;;) { auto n = d.examine_next(root, dk); if (!n.ok) { CHECK(n.err == 232); break; } names.push_back(n.name); dk = n.disk_key; if (names.size() == 1) CHECK(n.date[0] > 17000 && n.date[1] == 10 * 60 + 30 && n.date[2] == 10 * 50); }
    std::sort(names.begin(), names.end());
    CHECK(names.size() == 2 && names[0] == "Sub" && names[1] == "one.txt");
    fs.put("/usb0/share/two.txt", "uploaded by FTP");                  // arrives while the Amiga runs
    e = d.examine(root); names.clear(); dk = e.disk_key;
    for (;;) { auto n = d.examine_next(root, dk); if (!n.ok) break; names.push_back(n.name); dk = n.disk_key; }
    CHECK(names.size() == 3 && std::find(names.begin(), names.end(), "two.txt") != names.end());

    // the volume's own icon while the folder has no Disk.info
    r = d.locate(0, "Shared:Disk.info", -2);
    CHECK(r.res1 == 1);
    const uint32_t icon_size = d.examine(r.key).size;
    CHECK(icon_size > 300 && d.free_lock(r.key).res1 == 1);
    r = d.find(1005, 0, "Disk.info");
    { std::vector<uint8_t> ic(icon_size + 10); CHECK(r.res1 == 1 && d.read(r.key, ic.data(), (int)ic.size(), &er) == (int)icon_size && ic[0] == 0xE3 && ic[1] == 0x10 && d.end(r.key).res1 == 1); }
    CHECK(d.del(0, "Disk.info").res2 == 205);
    r = d.find(1006, 0, "Disk.info");
    CHECK(r.res1 == 1 && d.write(r.key, tab, 20, &er) == 20 && d.end(r.key).res1 == 1);
    CHECK(fs.files["/usb0/share/Disk.info"].size() == 20);
    r = d.find(1005, 0, "Disk.info");
    CHECK(r.res1 == 1 && d.examine_fh(r.key).size == 20 && d.end(r.key).res1 == 1 && d.del(0, "Disk.info").res1 == 1);

    // a listing of 200 files and the bell counts
    for (int i = 0; i < 200; i++) { char b[64]; snprintf(b, sizeof b, "/usb0/share/Sub/f%03d.dat", i); fs.put(b, "x"); }
    r = d.locate(root, "Sub", -2); CHECK(r.res1 == 1);
    uint32_t sub = r.key; int before = d.bells;
    e = d.examine(sub); int cnt = 0; dk = e.disk_key;
    for (;;) { auto n = d.examine_next(sub, dk); if (!n.ok) break; cnt++; dk = n.disk_key; }
    CHECK(cnt == 200 && d.bells - before == 202);                         // one examine, 200 next, one that ends it

    // S3: read byte for byte, in chunks of 4 KB
    Bytes big(10000); for (size_t i = 0; i < big.size(); i++) big[i] = (uint8_t)(i * 7 + (i >> 8));
    fs.files["/usb0/share/big.bin"] = big;
    r = d.find(1005, 0, "share:big.bin"); CHECK(r.res1 == 1);
    uint32_t fh = r.key; Bytes got(10000);
    CHECK(d.read(fh, got.data(), 10000, &er) == 10000 && got == big);
    CHECK(d.read(fh, got.data(), 10, &er) == 0);                          // the end
    CHECK(d.seek(fh, 0, -1).res1 == 10000);                              // the old position, to the beginning
    CHECK(d.seek(fh, 5, 0).res1 == 0 && d.seek(fh, -5, 1).res1 == 5 && d.seek(fh, 0, 0).res1 == 9995);
    CHECK(d.seek(fh, -20000, 0).res1 == -1 && d.seek(fh, -20000, 0).res2 == 219);
    auto xf = d.examine_fh(fh); CHECK(xf.ok && xf.name == "big.bin" && xf.size == 10000);
    CHECK(d.end(fh).res1 == 1);
    CHECK(d.read(fh, got.data(), 10, &er) == 0);                          // a closed handle: no data (and an answer, not a wait)

    // S3: write a new file (FINDOUTPUT), 9000 bytes in one call, read it back from the medium
    Bytes up(9000); for (size_t i = 0; i < up.size(); i++) up[i] = (uint8_t)(255 - i);
    r = d.find(1006, root, "new.bin"); CHECK(r.res1 == 1);
    fh = r.key; CHECK(d.write(fh, up.data(), 9000, &er) == 9000); CHECK(d.end(fh).res1 == 1);
    CHECK(fs.files["/usb0/share/new.bin"] == up);
    r = d.find(1004, root, "new.bin"); CHECK(r.res1 == 1);                // update: keeps the content, writes in the middle
    fh = r.key; CHECK(d.seek(fh, 100, -1).res1 == 0); const uint8_t pat[3] = { 1, 2, 3 }; CHECK(d.write(fh, pat, 3, &er) == 3);
    CHECK(d.seek(fh, 0, 1).res1 == 103); d.end(fh);
    CHECK(fs.files["/usb0/share/new.bin"].size() == 9000 && fs.files["/usb0/share/new.bin"][101] == 2);
    r = d.find(1005, root, "none.bin"); CHECK(r.res1 == 0 && r.res2 == 205);   // a missing file for reading
    r = d.find(1005, root, "Sub"); CHECK(r.res1 == 0 && r.res2 == 212);        // a directory is no file

    // directories, rename, delete, parent, copy, same lock
    r = d.mkdir(root, "Made"); CHECK(r.res1 == 1 && fs.dirs.count("/usb0/share/Made"));
    uint32_t made = r.key;
    CHECK(d.mkdir(root, "Made").res2 == 203);
    CHECK(d.rename(root, "two.txt", root, "Made/three.txt").res1 == 1 && fs.files.count("/usb0/share/Made/three.txt"));
    CHECK(d.rename(root, "one.txt", root, "Made/three.txt").res2 == 203);
    CHECK(d.rename(root, "nope", root, "x").res2 == 205);
    CHECK(d.del(root, "Made").res2 == 202);                              // a lock is on it
    CHECK(d.free_lock(made).res1 == 1);
    CHECK(d.del(root, "Made").res2 == 216);                              // not empty
    CHECK(d.del(root, "Made/three.txt").res1 == 1 && d.del(root, "Made").res1 == 1);
    CHECK(d.del(root, "Made").res2 == 205);
    auto p = d.parent(sub); CHECK(p.res1 == 1 && p.key && d.same(p.key, root).res1 == 1);
    CHECK(d.parent(root).res1 == 1 && d.parent(root).key == 0);            // the root has none
    auto c = d.copy_dir(sub); CHECK(c.res1 == 1 && d.same(c.key, sub).res1 == 1 && d.same(c.key, root).res1 == 0 && d.same(c.key, root).res2 == 1);
    CHECK(d.same(c.key, 999).res1 == 0 && d.same(c.key, 999).res2 == -1);
    CHECK(d.copy_dir(4242).res2 == 205);
    uint32_t total, used; d.info(&total, &used); CHECK(total == 1000 && used == 0);

    // names: Latin-1 on the Amiga, UTF-8 on the medium; reserved characters as the folder disk; no way out
    std::string cafe = "Caf\xE9.txt";                                      // Latin-1 "Café.txt"
    r = d.find(1006, root, cafe.c_str()); CHECK(r.res1 == 1); d.end(r.key);
    CHECK(fs.files.count("/usb0/share/Caf\xC3\xA9.txt"));
    r = d.find(1006, root, "a*b?"); CHECK(r.res1 == 1); d.end(r.key);
    CHECK(fs.files.count("/usb0/share/a%2ab%3f"));
    CHECK(d.locate(root, "/", -2).res2 == 205);                           // the parent of the root
    CHECK(d.locate(root, "Sub//..", -2).res2 == 205);
    CHECK(d.locate(root, "..", -2).res2 == 205);
    CHECK(d.locate(sub, "/", -2).res1 == 1 && d.locate(root, "Sub/", -2).res1 == 1);
    // what stands before a ":" AmigaDOS has resolved: a volume or device comes with no lock (the root), an assign to a drawer with that drawer's lock; ":" alone is the root
    CHECK(d.locate(0, "SHARE:", -2).key == SHARE_ROOT_KEY && d.locate(0, "Shared:Sub", -2).res1 == 1 && d.locate(root, "MiSTer:Sub", -2).res1 == 1 && d.locate(sub, ":Sub", -2).res1 == 1);
    CHECK(d.locate(sub, "WORK:f001.dat", -2).res1 == 1 && d.locate(sub, "WORK:Sub", -2).res2 == 205);
    CHECK(d.locate(7777, "x", -2).res2 == 211);                           // a lock that is none
    std::string longn(200, 'n'); r = d.find(1006, root, longn.c_str()); CHECK(r.res1 == 1); d.end(r.key);
    fs.put("/usb0/share/\xD0\x96.txt", "cyrillic");                       // a name that is not Latin-1 is left out of the listing
    e = d.examine(root); int shown = 0; dk = e.disk_key;
    for (;;) { auto n = d.examine_next(root, dk); if (!n.ok) break; shown++; CHECK(n.name.size() <= 106); dk = n.disk_key; }
    CHECK(shown > 0);

    // S5: the medium goes away: every call is answered with an error, none hangs; reads answer short, not with an error the driver cannot take
    r = d.find(1005, root, "big.bin"); fh = r.key;
    fs.gone = true;
    CHECK(d.locate(root, "one.txt", -2).res2 == 226);
    CHECK(d.examine(root).err == 226);
    CHECK(d.read(fh, got.data(), 100, &er) == 0 && Driver::resp_err(d.req()) == 226);      // MiSTer's driver sees a short read, ours the error beside it
    CHECK(d.locate(0, "", -2).res2 == 226);
    CHECK(d.find(1006, root, "q").res1 == 0);
    CHECK(d.del(root, "one.txt").res1 == 0);
    CHECK(d.mkdir(root, "zz").res1 == 0);
    fs.gone = false;
    CHECK(d.end(fh).res1 == 1);
    fs.ro = true;
    r = d.find(1006, root, "ro.txt"); CHECK(r.res1 == 0 && r.res2 == 214);
    CHECK(d.del(root, "one.txt").res1 == 0 && d.mkdir(root, "zz").res1 == 0);
    r = d.find(1004, root, "one.txt"); CHECK(r.res1 == 0 && r.res2 == 214);   // read write on a read only medium
    r = d.find(1005, root, "one.txt"); CHECK(r.res1 == 1); CHECK(d.write(r.key, pat, 3, &er) == 0 && Driver::resp_err(d.req()) == 214); d.end(r.key);   // written: 0 bytes
    fs.ro = false;

    // bad packets are answered
    uint8_t *q = d.req();
    putbe(q, 3); d.win.m[2] = 0xA5; d.win.m[3] = 0x5A; sh.serve(d.win); CHECK(be(q + 4) == 0 && (int32_t)be(q + 8) == 115);   // a size that is none
    putbe(q, 100000); sh.serve(d.win); CHECK(be(q + 4) == 0 && be(q + 8) == 115);
    CHECK(d.raw(4711, 12).res2 == 209);                                  // an action nobody knows
    CHECK(d.raw(8, 12).res2 == 115);                                     // a locate request without its name
    q = d.req(); putbe(q + 4, 8); putbe(q + 8, 0); putbe(q + 12, 0xFFFFFFFE); q[16] = 200; CHECK(d.raw(8, 17).res2 == 115);   // a name longer than the packet
    CHECK(d.raw(24, 12).res2 == 115);
    CHECK(d.raw(82, 12).res2 == 115);
    d.raw(0, 8);                                                         // type 0

    // bounds: locks and files
    const int base_locks = sh.nlocks();
    std::vector<uint32_t> keys; int full = 0;
    for (int i = 0; i < 40; i++) { auto l = d.locate(root, "Sub", -2); if (l.res1) keys.push_back(l.key); else { CHECK(l.res2 == 103); full++; } }
    CHECK(sh.nlocks() == SHARE_MAX_LOCKS && full > 0);
    for (size_t i = 0; i < keys.size(); i++) d.free_lock(keys[i]);
    CHECK(sh.nlocks() == base_locks);
    std::vector<uint32_t> fhs; full = 0;
    for (int i = 0; i < 12; i++) { auto f = d.find(1005, root, "big.bin"); if (f.res1) fhs.push_back(f.key); else { CHECK(f.res2 == 103); full++; } }
    CHECK(sh.nfiles() == SHARE_MAX_FILES && full == 4);

    // S6: a reset of the Amiga closes every file and forgets every lock; the next request works; an eject and a changed folder too
    int closes0 = fs.closes;
    sh.reset();
    CHECK(sh.nfiles() == 0 && sh.nlocks() == 0 && fs.closes - closes0 == SHARE_MAX_FILES);
    CHECK(d.locate(sub, "one.txt", -2).res2 == 211);                      // the old lock key is forgotten,
    CHECK(d.locate(root, "one.txt", -2).res1 == 1);                       // the root's never is: MiSTer: stands on it
    r = d.locate(0, "", -2); CHECK(r.res1 == 1);
    r = d.find(1005, 0, "one.txt"); CHECK(r.res1 == 1);
    sh.clear_root(); CHECK(sh.nfiles() == 0 && sh.nlocks() == 0 && !sh.root()[0]);
    CHECK(d.locate(0, "", -2).res1 == 1 && d.locate(root, "one.txt", -2).res2 == 205 && sh.number() == 0);
    fs.dirs.insert("/usb0/other");
    sh.set_root("/usb0/share");
    CHECK(!strcmp(sh.root(), "/usb0/share"));
    r = d.locate(0, "", -2); CHECK(r.res1 == 1);
    sh.set_root("/usb0/other");
    CHECK(sh.nlocks() == 0 && d.locate(0, "one.txt", -2).res2 == 205);
    printf("the bell rang %d times\n", d.bells);
}

static Bytes host_file(const char *p)
{
    Bytes b;
    if (FILE *f = fopen(p, "rb")) { for (int c; (c = fgetc(f)) != EOF;) b.push_back((uint8_t)c); fclose(f); }
    return b;
}
// the driver disk: what the .cor carries becomes the ADF, byte for byte; a file that is none, one that breaks off and a medium that refuses leave no half a disk
static void test_disk(const char *adf, const char *packed)
{
    FakeFs fs;
    const Bytes want = host_file(adf), p = host_file(packed);
    CHECK(want.size() == 901120 && p.size() > 1000 && p.size() < 200000);
    fs.files["/usb0/share/disk.bin"] = p;
    CHECK(share_disk_make(&fs, "/usb0/share/disk.bin", "/usb0/share/d.adf") && fs.files["/usb0/share/d.adf"] == want && fs.opens == fs.closes);
    CHECK(share_disk_make(&fs, "/usb0/share/disk.bin", "/usb0/share/d.adf") && fs.files["/usb0/share/d.adf"] == want);
    CHECK(!share_disk_make(&fs, "/usb0/share/none.bin", "/usb0/share/e.adf") && !fs.files.count("/usb0/share/e.adf"));
    fs.files["/usb0/share/cut.bin"] = Bytes(p.begin(), p.end() - 600);
    CHECK(!share_disk_make(&fs, "/usb0/share/cut.bin", "/usb0/share/e.adf") && !fs.files.count("/usb0/share/e.adf"));
    fs.files["/usb0/share/bad.bin"] = Bytes(1000, 7);
    CHECK(!share_disk_make(&fs, "/usb0/share/bad.bin", "/usb0/share/e.adf") && fs.opens == fs.closes);
    fs.ro = true;
    CHECK(!share_disk_make(&fs, "/usb0/share/disk.bin", "/usb0/share/d.adf") && fs.files["/usb0/share/d.adf"] == want);
}

int main(int argc, char **argv)
{
    test_all();
    if (argc == 3) test_disk(argv[1], argv[2]);
    if (g_fail) { printf("FAIL test_share: %d of %d\n", g_fail, g_n); return 1; }
    printf("PASS test_share (%d checks)\n", g_n);
    return 0;
}
