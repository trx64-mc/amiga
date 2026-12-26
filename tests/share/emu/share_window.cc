// SPDX-License-Identifier: GPL-3.0-or-later
// T362: the window of cores/*/rtl amiga_share.v as FS-UAE's CPU sees it, and behind it the application's own service loop (amiga_share.cc share_poll) on a real folder of this machine.
//   SHARE_CTL    a file whose first line is the folder ("" or no file: no folder is chosen); it is read again while the machine runs, as the menu's row "Shared folder" changes it.
//                Beside it: <ctl>.log, a line per request, and <ctl>.crop, the crop table the application has (removed when there is none)
//   SHARE_OFF    set: another machine: every byte reads 0xFF, and a write does nothing but a line in the log
//   SHARE_DELAY  microseconds of the emulated machine until an answer is there (default 300)
#include "share_window.h"
#include "amiga_share.h"
#include "fakes.h"
#include "ctx.h"
#include "winslot.h"
#include "sectors.h"
#include <dirent.h>
#include <errno.h>
#include <stdio.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <time.h>
#include <unistd.h>

WinState &win_all(void) { static WinState s; return s; }          // no drive of the application is in use here
SecState &sec_all(void) { static SecState s; return s; }

struct PosixFs : CoreFs {
    struct F : CoreFile {
        FILE *f; bool w;
        uint64_t size() { fseeko(f, 0, SEEK_END); return (uint64_t)ftello(f); }
        bool writable() { return w; }
        bool read(uint64_t off, void *b, uint32_t n) { return !fseeko(f, (off_t)off, SEEK_SET) && fread(b, 1, n, f) == n; }
        bool write(uint64_t off, const void *b, uint32_t n) { return !fseeko(f, (off_t)off, SEEK_SET) && fwrite(b, 1, n, f) == n && !fflush(f); }
        bool sync() { return !fflush(f); }
    };
    int list(const char *dir, FsEntry *out, int max)
    {
        DIR *d = opendir(dir);
        if (!d) return -1;
        int n = 0;
        for (struct dirent *e; n < max && (e = readdir(d));) {
            struct stat s;
            std::string p = std::string(dir) + "/" + e->d_name;
            if (e->d_name[0] == '.' || ::stat(p.c_str(), &s)) continue;
            FsEntry &o = out[n++];
            memset(&o, 0, sizeof(o));
            snprintf(o.name, sizeof(o.name), "%s", e->d_name);
            o.dir = S_ISDIR(s.st_mode);
            o.size = o.dir ? 0 : (uint64_t)s.st_size;
            struct tm *t = localtime(&s.st_mtime);
            o.fdate = (uint16_t)((t->tm_year - 80) << 9 | (t->tm_mon + 1) << 5 | t->tm_mday);
            o.ftime = (uint16_t)(t->tm_hour << 11 | t->tm_min << 5 | t->tm_sec / 2);
        }
        closedir(d);
        return n;
    }
    // FAT and exFAT do not tell upper from lower case: a name is looked up part by part without its case
    static std::string real(const char *path)
    {
        std::string o;
        for (const char *p = path; *p;) {
            const char *e = strchr(p + 1, '/');
            std::string part(p + 1, e ? (size_t)(e - p - 1) : strlen(p + 1)), found = part;
            struct stat s;
            if (::stat((o + "/" + part).c_str(), &s)) {
                if (DIR *d = opendir(o.empty() ? "/" : o.c_str())) {
                    while (struct dirent *x = readdir(d)) if (!strcasecmp(x->d_name, part.c_str())) found = x->d_name;
                    closedir(d);
                }
            }
            o += "/" + found;
            if (!e) break;
            p = e;
        }
        return o;
    }
    bool stat(const char *path, uint64_t *size, bool *dir)
    {
        struct stat s;
        if (::stat(real(path).c_str(), &s)) return false;
        *dir = S_ISDIR(s.st_mode);
        *size = *dir ? 0 : (uint64_t)s.st_size;
        return true;
    }
    int load(const char *, void *, uint32_t) { return -1; }
    bool save(const char *path, const void *b, uint32_t n)
    {
        FILE *f = fopen(real(path).c_str(), "wb");
        if (!f) return false;
        bool ok = fwrite(b, 1, n, f) == n;
        return !fclose(f) && ok;
    }
    bool remove(const char *path) { return !::remove(real(path).c_str()); }
    CoreFile *open(const char *path, bool rw)
    {
        FILE *f = fopen(real(path).c_str(), rw ? "r+b" : "rb");
        if (!f) return 0;
        F *o = new F;
        o->f = f;
        o->w = rw;
        return o;
    }
    void close(CoreFile *f) { fclose(((F *)f)->f); delete (F *)f; }
    bool free_bytes(const char *path, uint64_t *out) { struct statvfs s; if (statvfs(path, &s)) return false; *out = (uint64_t)s.f_bavail * s.f_frsize; if (*out > (2ull << 30)) *out = 2ull << 30; return true; }
    bool writable(const char *path) { return !access(real(path).c_str(), W_OK); }
    bool mkdir(const char *path) { return !::mkdir(real(path).c_str(), 0777); }
    bool rename(const char *a, const char *b) { return !::rename(real(a).c_str(), real(b).c_str()); }
};

enum { R_WIN = 0x2000, R_STATUS = 0x1E0, R_ACK = 0x1E1, R_REPLY = 0x1E2, R_MACHINE = 0xA8, RESET = 0x20 };
static const ShareSpec spec = { R_WIN, R_STATUS, R_ACK, R_REPLY, R_MACHINE, RESET };
struct Io : FakeIo {
    uint8_t w[0x2000];
    bool bell, machine_reset;
    unsigned long long now, due;                             // an answer is given: word 0 comes to word 1 at `due`
    bool given;
    Io() : bell(false), machine_reset(false), now(0), due(0), given(false) { memset(w, 0, sizeof(w)); }
    uint8_t rd(uint32_t r)
    {
        if (r >= R_WIN) return w[r - R_WIN];
        return r == R_STATUS ? bell : r == R_MACHINE ? (machine_reset ? RESET : 0) : 0;
    }
    void wr(uint32_t r, uint8_t v);
};
static Io io;
static CoreCtx ctx;
static PosixFs fs;
static std::string ctl;
static FILE *logf;
static bool off;

void Io::wr(uint32_t r, uint8_t v)
{
    static unsigned long long delay = getenv("SHARE_DELAY") ? strtoull(getenv("SHARE_DELAY"), 0, 10) : 300;
    if (r >= R_WIN) w[r - R_WIN] = v;
    if (r == R_ACK) bell = false;
    if (r == R_REPLY) { given = true; due = now + delay; }
}

static uint32_t be(const uint8_t *p) { return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3]; }
static std::string name_at(int at) { return std::string((char *)&io.w[4 + at + 1], io.w[4 + at]); }

static void poll_app(void)
{
    static time_t seen;
    static std::string folder = "?";
    if (seen != time(0)) {                                   // the row "Shared folder"
        seen = time(0);
        char line[500] = "";
        if (FILE *f = fopen(ctl.c_str(), "r")) {
            if (!fgets(line, sizeof(line), f)) line[0] = 0;
            fclose(f);
        }
        line[strcspn(line, "\n")] = 0;
        if (folder != line) {
            folder = line;
            fprintf(logf, "folder \"%s\"\n", line);
            share_set_folder(&ctx, line);
        }
    }
    const bool asked = io.bell;
    if (asked) {
        const uint32_t type = be(&io.w[8]), a = be(&io.w[12]), b = be(&io.w[16]), c = be(&io.w[20]);
        std::string n = type == 8 ? name_at(16) : type == 1004 || type == 1005 || type == 1006 || type == 16 || type == 22 ? name_at(12) : "";
        fprintf(logf, "%llu: %u %08x %08x %08x \"%s\"", io.now, type, a, b, c, n.c_str());
    }
    share_poll(&ctx, spec);
    if (asked) fprintf(logf, " -> %u %d %08x\n", be(&io.w[8]), (int)be(&io.w[12]), be(&io.w[16]));
    fflush(logf);
    static uint32_t crop_gen = 0;
    uint32_t gen;
    const uint8_t *t = share_crop_table(&ctx, &gen);
    if (gen != crop_gen) {
        crop_gen = gen;
        if (t) {
            if (FILE *f = fopen((ctl + ".crop").c_str(), "wb")) { fwrite(t, 1, SHARE_CROP_BYTES, f); fclose(f); }
        } else {
            unlink((ctl + ".crop").c_str());
        }
    }
}

bool share_window_on(void)
{
    static int on = -1;
    if (on < 0) {
        on = getenv("SHARE_CTL") != 0;
        off = getenv("SHARE_OFF") != 0;
        if (on) {
            ctl = getenv("SHARE_CTL");
            logf = fopen((ctl + ".log").c_str(), "a");
            memset(&ctx, 0, sizeof(ctx));
            ctx.io = &io;
            ctx.fs = &fs;
        }
    }
    return on != 0;
}

unsigned share_window_rd(unsigned off, unsigned long long us)
{
    if (::off) return 0xFF;
    io.now = us;
    if (off >= 0x400 && off < 0x40A) poll_app();
    if (io.given && us >= io.due) {
        io.given = false;
        io.w[2] = io.w[0];
        io.w[3] = io.w[1];
    }
    return io.w[off];
}

void share_window_wr(unsigned off, unsigned v, unsigned long long us)
{
    if (::off) {
        fprintf(logf, "write %03x %02x\n", off, v);
        fflush(logf);
        return;
    }
    io.now = us;
    io.w[off] = (uint8_t)v;
    if (off == 1) {                                          // the low byte of the word at 0: the write is complete
        io.bell = true;
        poll_app();
    }
}

void share_window_reset(int hard)
{
    if (!share_window_on() || off) return;
    if (!hard) {                                             // a reset the Amiga makes itself: nothing in the gateware tells the application
        fprintf(logf, "warm reset\n");
        fflush(logf);
        return;
    }
    io.machine_reset = true;
    poll_app();
    io.machine_reset = false;
    poll_app();
    fprintf(logf, "reset\n");
}
