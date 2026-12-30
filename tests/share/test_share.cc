// T362: the shared folder's host side against the driver's own requests (driver_model.h), through every action and error path. The medium is a model (FakeFs) with switches for a
// medium that is gone and one that is read only. Scenarios: S2 a file that appears between two listings, S3 files read and written byte for byte, directories, rename, delete,
// S4 the medium (any CoreFs: the SD card, a stick, a network drive are the same calls), S5 no folder / medium gone / bad packets answered, S6 reset, eject and a changed folder.
// R1-R12: ordinary commands that must not lose a file, each through the application's own share_poll and share_set_folder.
#include "driver_model.h"
#include "fakes.h"
#include "ctx.h"
#include "winslot.h"
#include "sectors.h"
#include <map>
#include <set>
#include <stdio.h>
#include <stdlib.h>
#include <algorithm>

static int g_fail = 0, g_n = 0;
#define CHECK(c) do { g_n++; if (!(c)) { g_fail++; printf("FAIL line %d: %s\n", __LINE__, #c); } } while (0)

typedef std::vector<uint8_t> Bytes;
// FAT as the board's FileManager shows it: names without regard to case, hidden files in no listing, a target of a rename that is there (in any case) refused, a file that is open deleted, emptied and
// renamed without a word, and a folder moved into itself lost with all that is in it.
struct FatFs : CoreFs {
    std::map<std::string, Bytes> files;
    std::map<std::string, uint32_t> mtime;                   // fdate << 16 | ftime
    std::set<std::string> dirs, hidden;
    std::map<std::string, bool> media;                       // medium_info: does the medium answer
    bool gone = false, ro = false, silent = false;           // silent: a look at a name gets no answer
    bool sync_fails = false;
    int opens = 0, closes = 0, saves = 0, syncs = 0, unsynced = 0;
    static std::string parent(const std::string &p) { size_t s = p.rfind('/'); return s == std::string::npos ? "" : p.substr(0, s); }
    static std::string fold(const std::string &s)
    {
        std::string o = s;
        for (size_t i = 0; i < o.size(); i++) {
            const uint8_t c = (uint8_t)o[i];
            if (c >= 'a' && c <= 'z') o[i] -= 32;
            if (i && (uint8_t)o[i - 1] == 0xC3 && c >= 0xA0 && c != 0xB7 && c != 0xBF) o[i] = (char)(c - 32);
        }
        return o;
    }
    static bool in(const std::string &dir, const std::string &p) { return p.size() > dir.size() && p[dir.size()] == '/' && !p.compare(0, dir.size(), dir); }
    std::string at(const std::string &p) const              // the path as the medium has it
    {
        for (auto &f : files) if (fold(f.first) == fold(p)) return f.first;
        for (auto &d : dirs) if (fold(d) == fold(p)) return d;
        const std::string up = parent(p);
        return up.empty() ? p : at(up) + p.substr(up.size());
    }
    FatFs() { dirs.insert("/usb0"); dirs.insert("/usb0/share"); }
    void put(const std::string &p, const std::string &d) { files[p] = Bytes(d.begin(), d.end()); }
    std::string text(const std::string &p) { auto f = files.find(p); return f == files.end() ? "(none)" : std::string(f->second.begin(), f->second.end()); }
    int list(const char *dir, FsEntry *out, int max)
    {
        const std::string d = at(dir);
        if (gone || !dirs.count(d)) return -1;
        int n = 0;
        for (auto &f : files) if (parent(f.first) == d && !hidden.count(f.first) && n < max) {
            FsEntry &e = out[n++]; memset(&e, 0, sizeof e); snprintf(e.name, sizeof e.name, "%s", f.first.substr(d.size() + 1).c_str()); e.size = f.second.size();
            e.fdate = (uint16_t)(mtime[f.first] >> 16); e.ftime = (uint16_t)mtime[f.first];
        }
        for (auto &s : dirs) if (parent(s) == d && n < max) { FsEntry &e = out[n++]; memset(&e, 0, sizeof e); snprintf(e.name, sizeof e.name, "%s", s.substr(d.size() + 1).c_str()); e.dir = true; }
        return n;
    }
    bool stat(const char *path, uint64_t *size, bool *dir)
    {
        const std::string p = at(path);
        if (gone || (silent && p != "/nas/work")) return false;
        if (dirs.count(p)) { *dir = true; *size = 0; return true; }
        auto f = files.find(p); if (f == files.end()) return false;
        *dir = false; *size = f->second.size(); return true;
    }
    int load(const char *, void *, uint32_t) { return -1; }
    bool save(const char *path, const void *buf, uint32_t len)
    {
        saves++;
        const std::string p = at(path);
        if (gone || ro || !dirs.count(parent(p))) return false;
        files[p] = Bytes((const uint8_t *)buf, (const uint8_t *)buf + len); return true;
    }
    bool remove(const char *path)
    {
        const std::string p = at(path);
        if (gone || ro) return false;
        if (dirs.count(p)) {
            for (auto &f : files) if (in(p, f.first)) return false;
            for (auto &d : dirs) if (in(p, d)) return false;
            dirs.erase(p); return true;
        }
        return files.erase(p) > 0;
    }
    struct F : CoreFile {
        FatFs *fs; std::string p; bool w, dirty = false;
        uint64_t size() { return fs->files[p].size(); }
        bool writable() { return w && !fs->ro; }
        bool read(uint64_t off, void *buf, uint32_t len) { if (fs->gone || off + len > size()) return false; memcpy(buf, fs->files[p].data() + off, len); return true; }
        bool write(uint64_t off, const void *buf, uint32_t len)
        {
            if (fs->gone || !writable()) return false;
            Bytes &b = fs->files[p]; if (b.size() < off + len) b.resize((size_t)(off + len)); memcpy(b.data() + off, buf, len); dirty = true; return true;
        }
        bool sync() { if (fs->sync_fails) return false; fs->syncs++; dirty = false; return true; }
    };
    CoreFile *open(const char *path, bool rw)
    {
        const std::string p = at(path);
        if (gone || !files.count(p)) return 0;
        F *f = new F; f->fs = this; f->p = p; f->w = rw; opens++; return f;
    }
    void close(CoreFile *f) { unsynced += static_cast<F *>(f)->dirty; delete static_cast<F *>(f); closes++; }
    bool free_bytes(const char *, uint64_t *out) { *out = 1000 * 512; return !gone; }
    bool writable(const char *) { return !ro; }
    bool medium_info(const char *name, MediumInfo *out) { if (!media.count(name)) return false; memset(out, 0, sizeof *out); out->ready = media[name]; return true; }
    bool mkdir(const char *path) { const std::string p = at(path); if (gone || ro || !dirs.count(parent(p))) return false; dirs.insert(p); return true; }
    bool rename(const char *a, const char *b)
    {
        const std::string from = at(a), to = at(b);
        if (gone || ro || !dirs.count(parent(to)) || files.count(to) || dirs.count(to)) return false;
        if (files.count(from)) { files[to] = files[from]; files.erase(from); return true; }
        if (!dirs.count(from)) return false;
        std::map<std::string, Bytes> nf;
        std::set<std::string> nd;
        const bool lost = in(from, to);
        for (auto &f : files) if (!in(from, f.first)) nf[f.first] = f.second; else if (!lost) nf[to + f.first.substr(from.size())] = f.second;
        for (auto &d : dirs) if (d != from && !in(from, d)) nd.insert(d); else if (!lost) nd.insert(to + d.substr(from.size()));
        files = nf; dirs = nd;
        return true;
    }
};

static void test_all()
{
    FatFs fs;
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
    CHECK(r.res1 == 1 && r.key >= SHARE_ROOT_KEYS);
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
    for (;;) { auto n = d.examine_next(root, dk); if (!n.ok) { CHECK(n.err == 232); break; } names.push_back(n.name); dk = n.disk_key; if (n.name == "one.txt") CHECK(n.date[0] > 17000 && n.date[1] == 10 * 60 + 30 && n.date[2] == 10 * 50); }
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
    CHECK(d.locate(0, "SHARE:", -2).key == root && d.locate(0, "Shared:Sub", -2).res1 == 1 && d.locate(root, "MiSTer:Sub", -2).res1 == 1 && d.locate(sub, ":Sub", -2).res1 == 1);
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
    CHECK(d.locate(root, "one.txt", -2).res1 == 1);                       // the root's stays as long as the folder does
    r = d.locate(0, "", -2); CHECK(r.res1 == 1);
    r = d.find(1005, 0, "one.txt"); CHECK(r.res1 == 1);
    sh.clear_root(); CHECK(sh.nfiles() == 0 && sh.nlocks() == 0 && !sh.root()[0]);
    CHECK(d.locate(0, "", -2).res1 == 1 && d.locate(0, "one.txt", -2).res2 == 205 && d.locate(root, "one.txt", -2).res2 == 211 && sh.number() == 0);
    fs.dirs.insert("/usb0/other");
    sh.set_root("/usb0/share");
    CHECK(!strcmp(sh.root(), "/usb0/share"));
    r = d.locate(0, "", -2); CHECK(r.res1 == 1);
    sh.set_root("/usb0/other");
    CHECK(sh.nlocks() == 0 && d.locate(0, "one.txt", -2).res2 == 205);
    printf("the bell rang %d times\n", d.bells);
}

// ---- the application's side: its registers over the driver's window, its singleton, and the state of the drives (winslot.cc and sectors.cc have it in the application) ----
WinState &win_all(void) { static WinState s; return s; }
SecState &sec_all(void) { static SecState s; return s; }
enum { R_WIN = 0x2000, R_STATUS = 0x1E0, R_ACK = 0x1E1, R_REPLY = 0x1E2, R_MACHINE = 0xA8, RESET = 0x20 };
static const ShareSpec spec = { R_WIN, R_STATUS, R_ACK, R_REPLY, R_MACHINE, RESET };
struct AppIo : FakeIo {
    Window *w;
    bool bell = false;
    uint8_t rd(uint32_t r) { return r >= R_WIN ? w->m[r - R_WIN] : r == R_STATUS ? bell : 0; }
    void wr(uint32_t r, uint8_t v) { if (r >= R_WIN) w->m[r - R_WIN] = v; else if (r == R_ACK) bell = false; }
};
static AppIo g_io;
static CoreCtx g_ctx;
static void app_serves(Window &) { g_io.bell = true; CHECK(share_poll(&g_ctx, spec)); }

struct App {
    FatFs fs;
    Driver d;
    int32_t er = 0;
    App()
    {
        memset((void *)&g_ctx, 0, sizeof g_ctx);
        memset((void *)&win_all(), 0, sizeof(WinState));
        memset((void *)&sec_all(), 0, sizeof(SecState));
        g_io.w = &d.win;
        g_ctx.io = &g_io;
        g_ctx.fs = &fs;
        d.via = app_serves;
        share_set_folder(&g_ctx, "/usb0/share");
    }
    ~App() { share_set_folder(&g_ctx, ""); CHECK(fs.opens == fs.closes); }
    std::vector<std::string> names(uint32_t lock)
    {
        std::vector<std::string> v;
        auto e = d.examine(lock);
        for (uint32_t k = e.disk_key; e.ok; k = e.disk_key) { e = d.examine_next(lock, k); if (e.ok) v.push_back(e.name); }
        std::sort(v.begin(), v.end());
        return v;
    }
    int put(uint32_t fh, const char *s) { return d.write(fh, (const uint8_t *)s, (int)strlen(s), &er); }
    int32_t why() { return Driver::resp_err(d.req()); }
    // C:Delete ALL: the entries as they come, a drawer after what is in it
    void delete_all(uint32_t lock)
    {
        auto e = d.examine(lock);
        for (uint32_t k = e.disk_key; e.ok; k = e.disk_key) {
            e = d.examine_next(lock, k);
            if (!e.ok) break;
            if (e.type == 2) { auto l = d.locate(lock, e.name.c_str(), -2); CHECK(l.res1); delete_all(l.key); d.free_lock(l.key); }
            CHECK(d.del(lock, e.name.c_str()).res1 == 1);
        }
    }
};

static void r1_into_itself()
{
    App a;
    a.fs.dirs.insert("/usb0/share/Work"); a.fs.dirs.insert("/usb0/share/Work/Sub"); a.fs.put("/usb0/share/Work/letter", "dear");
    CHECK(a.d.rename(0, "Work", 0, "Work/b").res2 == 202);
    CHECK(a.d.rename(0, "Work", 0, "WORK/Sub/b").res2 == 202);
    CHECK(a.fs.text("/usb0/share/Work/letter") == "dear" && a.fs.dirs.count("/usb0/share/Work/Sub"));
    CHECK(a.d.rename(0, "Work", 0, "Work2").res1 == 1 && a.fs.text("/usb0/share/Work2/letter") == "dear");     // a longer name is no folder below
}
static void r2_open_files()
{
    App a;
    a.fs.put("/usb0/share/one.txt", "hello"); a.fs.dirs.insert("/usb0/share/Sub"); a.fs.dirs.insert("/usb0/share/Sub/Deep"); a.fs.put("/usb0/share/Sub/Deep/f", "x"); a.fs.put("/usb0/share/\xC3\xA9", "e");
    auto rd = a.d.find(1005, 0, "one.txt");
    CHECK(a.d.find(1006, 0, "ONE.TXT").res2 == 202 && a.fs.text("/usb0/share/one.txt") == "hello");          // not emptied under its reader
    CHECK(a.d.del(0, "One.txt").res2 == 202 && a.d.rename(0, "One.txt", 0, "two").res2 == 202);
    auto up = a.d.find(1004, 0, "ONE.txt");
    CHECK(up.res1 == 1 && a.d.find(1004, 0, "one.TXT").res2 == 202);                                          // one writer
    a.d.end(rd.key); a.d.end(up.key);
    rd = a.d.find(1005, 0, "\xE9");                                                                          // Latin-1's letters have a case too
    CHECK(rd.res1 == 1 && a.d.del(0, "\xC9").res2 == 202);
    a.d.end(rd.key);
    rd = a.d.find(1005, 0, "Sub/Deep/f");
    CHECK(a.d.rename(0, "SUB", 0, "Other").res2 == 202 && a.d.del(0, "sub").res2 == 202 && a.fs.text("/usb0/share/Sub/Deep/f") == "x");      // open somewhere below
    a.d.end(rd.key);
    auto deep = a.d.locate(0, "Sub/Deep", -2);
    CHECK(a.d.rename(0, "SUB", 0, "Other").res1 == 1 && a.d.examine(deep.key).name == "Deep" && a.d.locate(deep.key, "f", -2).res1 == 1);     // the lock below follows
    CHECK(a.d.del(0, "other/deep").res2 == 202);
    CHECK(a.d.rename(0, "one.txt", 0, "One.TXT").res1 == 1 && a.fs.text("/usb0/share/One.TXT") == "hello" && a.fs.files.size() == 3);         // only the case changes
    CHECK(a.d.rename(0, "Other", 0, "OTHER").res1 == 1 && a.fs.text("/usb0/share/OTHER/Deep/f") == "x");
}
static void r3_mounted()
{
    App a;
    a.fs.dirs.insert("/usb0/share/Disks"); a.fs.dirs.insert("/usb0/share/DH1"); a.fs.dirs.insert("/usb0/share/Free");
    for (const char *p : { "Disks/Work.hdf", "game.adf", "driver.adf", "DH1/s", "free.hdf" }) a.fs.put(std::string("/usb0/share/") + p, "image");
    SecUnit *u = sec_all().unit; WinSlot *w = win_all().slot;
    u[0].mounted = u[0].writable = true; strcpy(u[0].spec, "/USB0/Share/Disks/WORK.hdf"); strcpy(u[0].name, "WORK.hdf");
    u[1].mounted = u[1].writable = u[1].folder = true; strcpy(u[1].spec, "folder /usb0/share/DH1, 2 GB"); strcpy(u[1].name, "DH1 (folder)");
    w[0].mounted = w[0].writable = true; strcpy(w[0].spec, "/usb0/share/game.adf"); strcpy(w[0].name, "game.adf");
    w[1].mounted = true; strcpy(w[1].name, "driver.adf (read only)");                                         // win_mount_ro keeps no path
    for (const char *p : { "Disks/Work.hdf", "game.ADF", "driver.adf", "DH1/s" }) {
        CHECK(a.d.del(0, p).res2 == 202 && a.d.rename(0, p, 0, "gone").res2 == 202 && a.d.find(1006, 0, p).res2 == 202 && a.d.find(1004, 0, p).res2 == 202);
        auto f = a.d.find(1005, 0, p);                                                                        // it can be read and copied,
        CHECK(f.res1 == 1 && a.put(f.key, "XX") == 0 && a.why() == 202);                                      // and not written through that
        a.d.end(f.key);
    }
    CHECK(a.d.rename(0, "disks", 0, "Other").res2 == 202 && a.d.rename(0, "DH1", 0, "Other").res2 == 202);
    for (auto &f : a.fs.files) CHECK(a.fs.text(f.first) == "image");
    CHECK(a.fs.files.size() == 5);
    CHECK(a.d.rename(0, "Free", 0, "Free2").res1 == 1 && a.d.del(0, "free.hdf").res1 == 1);                   // what is in no drive is a file like any other
    w[1].mounted = false; u[0].mounted = false;
    CHECK(a.d.del(0, "driver.adf").res1 == 1 && a.d.del(0, "Disks/Work.hdf").res1 == 1);                      // ejected
}
static void r4_folder_changed()
{
    App a;
    a.fs.dirs.insert("/usb0/other"); a.fs.dirs.insert("/usb0/other/B"); a.fs.dirs.insert("/usb0/share/A"); a.fs.put("/usb0/share/log", "old "); a.fs.put("/usb0/other/data", "precious");
    const uint32_t root = a.d.locate(0, "", -2).key;
    auto lock = a.d.locate(0, "A", -2);
    auto log = a.d.find(1004, 0, "log");
    share_set_folder(&g_ctx, "/usb0/other");
    CHECK(a.d.find(1005, 0, "Shared:data").res1 == 1);                                                        // Shared: is there at once, with the keys going on
    auto nl = a.d.locate(0, "B", -2);
    auto nf = a.d.find(1004, 0, "data");
    CHECK(nl.key != lock.key && nf.key != log.key);
    CHECK(a.put(log.key, "a line") == 0 && a.why() == 205 && a.fs.text("/usb0/other/data") == "precious" && a.fs.text("/usb0/share/log") == "old ");
    CHECK(a.d.del(lock.key, "").res1 == 0 && a.d.examine(lock.key).err == 211 && a.fs.dirs.count("/usb0/other/B"));
    CHECK(a.d.del(root, "data").res2 == 211 && a.d.locate(root, "", -2).res2 == 211 && a.d.examine(root).err == 211);        // a shell that stood in the old folder
    CHECK(a.d.end(log.key).res1 == 1 && a.d.free_lock(lock.key).res1 == 1 && a.d.examine(nl.key).name == "B");       // closing the old ones touches nothing new
    CHECK(a.d.locate(0, "MiSTer:data", -2).res1 == 1 && a.d.locate(0, "", -2).key != root);
}
static void r5_ftp()
{
    App a;
    for (const char *p : { "/FTP", "/FTP/nas", "/FTP/nas/d", "/nas", "/nas/work" }) a.fs.dirs.insert(p);
    a.fs.put("/FTP/nas/f", "server"); a.fs.put("/nas/work/f", "server");
    uint32_t ro = 1;
    a.d.info_ro(&ro);
    CHECK(ro == 0);
    share_set_folder(&g_ctx, "/FTP/nas");
    CHECK(a.d.find(1006, 0, "f").res2 == 214 && a.d.find(1006, 0, "new").res2 == 214 && a.d.find(1004, 0, "f").res2 == 214 && a.d.mkdir(0, "x").res2 == 214);
    CHECK(a.d.del(0, "f").res2 == 214 && a.d.rename(0, "f", 0, "g").res2 == 214 && a.d.del(0, "d").res2 == 214);
    auto f = a.d.find(1005, 0, "f");
    uint8_t b[6];
    CHECK(a.d.read(f.key, b, 6, &a.er) == 6 && !memcmp(b, "server", 6) && a.put(f.key, "XX") == 0 && a.why() == 214);
    a.d.info_ro(&ro);
    CHECK(ro == 1 && a.fs.saves == 0 && a.fs.text("/FTP/nas/f") == "server" && a.fs.files.size() == 2 && a.fs.dirs.count("/FTP/nas/d"));
    // a network drive is written like a stick; a look at a name that gets no answer is no absent file
    share_set_folder(&g_ctx, "/nas/work");
    a.fs.media["nas"] = false; a.fs.silent = true;
    CHECK(a.d.find(1004, 0, "f").res2 == 226 && a.d.find(1006, 0, "f").res2 == 226 && a.fs.text("/nas/work/f") == "server");
    a.fs.media["nas"] = true; a.fs.silent = false;
    f = a.d.find(1004, 0, "new");
    CHECK(f.res1 == 1 && a.put(f.key, "data") == 4 && a.d.end(f.key).res1 == 1 && a.fs.text("/nas/work/new") == "data");
}
static void r6_started()
{
    App a;
    a.fs.dirs.insert("/usb0/share/A");
    auto f = a.d.find(1006, 0, "f");
    auto l = a.d.locate(0, "A", -2);
    CHECK(a.put(f.key, "written") == 7);
    CHECK(a.d.started().res1 == 1);
    CHECK(a.fs.opens == a.fs.closes && a.fs.unsynced == 0 && a.fs.text("/usb0/share/f") == "written");
    CHECK(a.d.examine(l.key).err == 211 && a.put(f.key, "XX") == 0 && a.d.del(0, "A").res1 == 1 && a.d.del(0, "f").res1 == 1);     // nothing holds them any more
}
static void r7_close_says_it()
{
    App a;
    auto f = a.d.find(1006, 0, "f");
    CHECK(a.put(f.key, "data") == 4 && a.d.end(f.key).res1 == 1 && a.fs.unsynced == 0);
    f = a.d.find(1006, 0, "f");
    CHECK(a.put(f.key, "data") == 4);
    a.fs.sync_fails = true;
    auto r = a.d.end(f.key);
    CHECK(r.res1 == 0 && r.res2 == 221 && a.fs.opens == a.fs.closes);
    f = a.d.find(1006, 0, "g");
    CHECK(a.put(f.key, "data") == 4);
    a.fs.media["usb0"] = false;
    CHECK(a.d.end(f.key).res2 == 226);
}
static void r8_leaving()
{
    App a;
    char msg[200] = "";
    CHECK(!share_media_pending(&g_ctx) && share_media_flush(&g_ctx, msg, sizeof msg) == 0);
    auto f = a.d.find(1006, 0, "f");
    CHECK(a.put(f.key, "data") == 4 && share_media_pending(&g_ctx));
    CHECK(share_media_flush(&g_ctx, msg, sizeof msg) == 0 && !share_media_pending(&g_ctx) && a.fs.syncs == 1 && !msg[0]);
    CHECK(a.put(f.key, "more") == 4);                                                                         // the file is still open
    a.fs.sync_fails = true;
    CHECK(share_media_flush(&g_ctx, msg, sizeof msg) == 1 && strstr(msg, "(f)"));
    CHECK(share_media_flush(&g_ctx, msg, sizeof msg) == 0);                                                   // told once; a medium that is gone does not hold the core for good
    a.fs.sync_fails = false;
    CHECK(share_media_flush(&g_ctx, msg, sizeof msg) == 0 && !share_media_pending(&g_ctx) && a.d.end(f.key).res1 == 1 && a.fs.text("/usb0/share/f") == "datamore");
}
static void r9_delete_all()
{
    App a;
    a.fs.dirs.insert("/usb0/share/dir");
    for (int i = 0; i < 60; i++) { char b[64]; snprintf(b, sizeof b, "/usb0/share/dir/f%02d", i); a.fs.put(b, "x"); }
    for (const char *s : { "Sub1", "Sub2", "Sub1/x" }) { a.fs.dirs.insert(std::string("/usb0/share/dir/") + s); for (int i = 0; i < 5; i++) a.fs.put(std::string("/usb0/share/dir/") + s + "/g" + (char)('0' + i), "y"); }
    auto l = a.d.locate(0, "dir", -2);
    CHECK(a.names(l.key).size() == 62);
    a.delete_all(l.key);
    CHECK(a.fs.files.empty() && a.names(l.key).empty());
    a.d.free_lock(l.key);
    CHECK(a.d.del(0, "dir").res1 == 1);
    // the same with renames: every file gets its new name once
    a.fs.dirs.insert("/usb0/share/dir"); a.fs.dirs.insert("/usb0/share/done");
    for (int i = 0; i < 30; i++) { char b[64]; snprintf(b, sizeof b, "/usb0/share/dir/f%02d", i); a.fs.put(b, "x"); }
    l = a.d.locate(0, "dir", -2);
    auto e = a.d.examine(l.key);
    for (uint32_t k = e.disk_key; (e = a.d.examine_next(l.key, k)).ok; k = e.disk_key) CHECK(a.d.rename(l.key, e.name.c_str(), 0, ("done/" + e.name).c_str()).res1 == 1);
    CHECK(a.names(l.key).empty() && a.fs.files.size() == 30);
}
static void r10_names()
{
    App a;
    for (const char *n : { "plain", "a%2Ab", "50%20off.txt", "100%", "c%3ad", "e%2ff", "COM1.txt", "x.uaem", "CO%4d2", "\xC3\xA9t\xC3\xA9" }) a.fs.put(std::string("/usb0/share/") + n, n);
    auto v = a.names(0);
    CHECK(v == (std::vector<std::string>{ "COM2", "a*b", "plain", "\xE9t\xE9" }));
    for (auto &n : v) CHECK(a.d.locate(0, n.c_str(), -2).res1 == 1);                                          // what is listed is there
}
static void r12_old_file_and_hidden()
{
    App a;
    a.fs.put("/usb0/share/f", "hello world");
    auto f = a.d.find(1005, 0, "f"), g = a.d.find(1005, 0, "f");
    CHECK(a.d.seek(f.key, 6, -1).res1 == 0 && a.put(f.key, "there") == 5 && a.fs.text("/usb0/share/f") == "hello there");
    CHECK(a.put(g.key, "XX") == 0 && a.why() == 202);                                                         // the second writer
    CHECK(a.d.end(f.key).res1 == 1 && a.fs.unsynced == 0 && a.put(g.key, "J") == 1 && a.d.end(g.key).res1 == 1 && a.fs.text("/usb0/share/f") == "Jello there");
    a.fs.dirs.insert("/usb0/share/dir"); a.fs.put("/usb0/share/dir/.hid", "x"); a.fs.hidden.insert("/usb0/share/dir/.hid");
    CHECK(a.names(a.d.locate(0, "dir", -2).key).empty());
    a.d.started();
    CHECK(a.d.del(0, "dir").res2 == 216);
}
static void review()
{
    static const struct { const char *name; void (*run)(); } tests[] = {
        { "R1 a folder is not moved into itself", r1_into_itself }, { "R2 open files and locks", r2_open_files }, { "R3 mounted images", r3_mounted }, { "R4 another folder", r4_folder_changed },
        { "R5 an FTP host is read only, a network drive is not", r5_ftp }, { "R6 the Amiga started again", r6_started }, { "R7 close says it", r7_close_says_it }, { "R8 leaving the core", r8_leaving },
        { "R9 delete and rename all of a folder", r9_delete_all }, { "R10 names", r10_names }, { "R12 MODE_OLDFILE, hidden files", r12_old_file_and_hidden },
    };
    for (auto &t : tests) {
        const int f = g_fail, n = g_n;
        t.run();
        printf("%s %s (%d checks)\n", g_fail == f ? "PASS" : "FAIL", t.name, g_n - n);
    }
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
    FatFs fs;
    const Bytes want = host_file(adf), p = host_file(packed);
    CHECK(want.size() == 901120 && p.size() > 1000 && p.size() < 200000);
    const char *const d = "/usb0/share/d.adf", *const e = "/usb0/share/e.adf";
    auto make = [&](const Bytes &b, const char *to) { return share_disk_make(&fs, b.data(), (uint32_t)b.size(), to); };
    CHECK(make(p, d) && fs.files[d] == want && fs.opens == fs.closes);
    int saves = fs.saves;
    CHECK(make(p, d) && fs.files[d] == want && fs.saves == saves);         // it is there: not written again
    Bytes older = want;
    older[900000] ^= 1;
    fs.files[d] = older;
    CHECK(make(p, d) && fs.files[d] == want);                              // of an earlier version: written new
    CHECK(!make(Bytes(p.begin(), p.end() - 600), e) && !fs.files.count(e));
    CHECK(!make(Bytes(1000, 7), e) && !make(Bytes(), e) && !fs.files.count(e) && fs.opens == fs.closes);
    fs.ro = true;
    CHECK(make(p, d) && fs.files[d] == want);                              // a medium that takes no file holds it already
    fs.files[d] = older;
    CHECK(!make(p, d) && fs.files[d] == older && fs.opens == fs.closes);
}

int main(int argc, char **argv)
{
    test_all();
    review();
    if (argc == 3) test_disk(argv[1], argv[2]);
    if (g_fail) { printf("FAIL test_share: %d of %d\n", g_fail, g_n); return 1; }
    printf("PASS test_share (%d checks)\n", g_n);
    return 0;
}
