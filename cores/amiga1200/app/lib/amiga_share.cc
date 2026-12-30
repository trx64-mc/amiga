// T362: the host side of MiSTer's Amiga file system driver on the SDK's file services. Port of Main_MiSTer support/minimig/minimig_share.cpp (GPL-3.0), see amiga_share.h.
// The driver's requests are 32-bit big endian words after a 4 byte size (messages.h); the answer goes back into the same bytes. Every request is answered, an error too.
// What differs from MiSTer's host: nothing is cached but one directory listing; locks and open files are bounded; a name leaves the shared folder never (no "..", the
// Amiga's "/" alone is the parent and stops at the root); without a folder the root is an empty one in memory; the crop table is taken from the writes (amiga_share.h); names are Latin-1 on the Amiga and UTF-8 on the medium by the folder disk's rule (FS-UAE's).
#include "amiga_share.h"
#include "ctx.h"
#include "winslot.h"
#include "sectors.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

extern int folderhd_aname_to_host(const uint8_t *an, int alen, char *out, int outlen);
extern int folderhd_host_to_aname(const char *host, uint8_t *out, int outmax);

enum {
    ACTION_LOCATE_OBJECT = 8, ACTION_FREE_LOCK = 15, ACTION_DELETE_OBJECT = 16, ACTION_RENAME_OBJECT = 17, ACTION_COPY_DIR = 19, ACTION_SET_PROTECT = 21,
    ACTION_CREATE_DIR = 22, ACTION_EXAMINE_OBJECT = 23, ACTION_EXAMINE_NEXT = 24, ACTION_DISK_INFO = 25, ACTION_INFO = 26, ACTION_SET_COMMENT = 28,
    ACTION_PARENT = 29, ACTION_SAME_LOCK = 40, ACTION_READ = 82, ACTION_WRITE = 87, ACTION_FINDUPDATE = 1004, ACTION_FINDINPUT = 1005,
    ACTION_FINDOUTPUT = 1006, ACTION_END = 1007, ACTION_SEEK = 1008, ACTION_EXAMINE_FH = 1034,
    ACTION_TRX_STARTED = 0x54525831,                         // ours, not AmigaDOS's: the driver has just been started
};
enum {
    ERR_NO_FREE_STORE = 103, ERR_BAD_NUMBER = 115, ERR_LINE_TOO_LONG = 120, ERR_ACTION_NOT_KNOWN = 209, ERR_OBJECT_IN_USE = 202, ERR_OBJECT_EXISTS = 203,
    ERR_DIR_NOT_FOUND = 204, ERR_OBJECT_NOT_FOUND = 205, ERR_INVALID_LOCK = 211, ERR_OBJECT_WRONG_TYPE = 212, ERR_DISK_WRITE_PROTECTED = 214,
    ERR_DIRECTORY_NOT_EMPTY = 216, ERR_SEEK_ERROR = 219, ERR_DISK_FULL = 221, ERR_DELETE_PROTECTED = 222, ERR_NO_DISK = 226, ERR_NO_MORE_ENTRIES = 232,
};
static const int32_t ST_FILE = -3, ST_USERDIR = 2, SHARED_LOCK = -2, OFFSET_BEGINNING = -1, OFFSET_CURRENT = 0, OFFSET_END = 1;
static const uint32_t KEY_BASE = 666;                       // the disk key of an examine, as MiSTer's host; the keys of the entries are above it (key_of)
static const uint32_t AMIGA_NAME_MAX = 106;                 // the driver copies a name into a FileInfoBlock of 108 bytes
static const uint32_t WIN_REQ = 4, WIN_MARK = 0x400, WIN_DATA = 0x1000;     // a request ends below 0x3F0: the mark is in nobody's way

static uint32_t rd32(const uint8_t *p) { return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3]; }
static void wr32(uint8_t *p, uint32_t v) { p[0] = (uint8_t)(v >> 24); p[1] = (uint8_t)(v >> 16); p[2] = (uint8_t)(v >> 8); p[3] = (uint8_t)v; }

// FAT date and time of an entry as the Amiga's: days since 1978-01-01, minutes since midnight, ticks (1/50 s) in the minute.
static int32_t days_civil(int y, int m, int d)
{
    y -= m <= 2;
    int era = (y >= 0 ? y : y - 399) / 400;
    int yoe = y - era * 400, doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1, doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    return era * 146097 + doe - 719468;
}
static void amiga_date(uint16_t fdate, uint16_t ftime, uint32_t out[3])
{
    out[0] = out[1] = out[2] = 0;
    if (!fdate) {
        return;
    }
    int days = days_civil(1980 + (fdate >> 9), (fdate >> 5) & 15, fdate & 31) - days_civil(1978, 1, 1);
    out[0] = days < 0 ? 0 : (uint32_t)days;
    out[1] = (uint32_t)((ftime >> 11) * 60 + ((ftime >> 5) & 63));
    out[2] = (uint32_t)((ftime & 31) * 2 * 50);
}

// The Workbench shows only what has an icon, and a file from a PC has none: a new folder's window would be empty. So the volume has an icon of its own whose window shows all files, as long as the folder
// has no Disk.info; one the Amiga saves (Snapshot) is a file in the folder and counts from then on.
static const uint8_t disk_info[] = {     // made by tools/share_disk.py icon
    0xE3, 0x10, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x2C, 0x00, 0x13, 0x00, 0x04, 0x00, 0x03, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x80, 0x00, 0x00, 0x00, 0x80, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x20, 0x00, 0x00, 0x50, 0x00, 0x28, 0x01, 0xA4, 0x00, 0x8C, 0xFF, 0xFF, 0x00, 0x00, 0x00, 0x00, 0x02, 0x40, 0x02, 0x7F,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x5A, 0x00, 0x28, 0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0x01, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x2C, 0x00, 0x12, 0x00, 0x02, 0x00, 0x00, 0x00, 0x01, 0x03, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x40, 0x00, 0x00, 0x00, 0x03, 0xFF, 0xC0, 0x00, 0x00, 0x00, 0x03, 0xFF, 0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02, 0x00, 0x03, 0xFF, 0xFF, 0xFF, 0xFE, 0x00, 0x03, 0xFF,
    0xFF, 0xFF, 0xFE, 0x00, 0x03, 0xFF, 0xFF, 0xFF, 0xFE, 0x00, 0x03, 0xFF, 0xFF, 0xFF, 0xFE, 0x00, 0x03, 0xFF, 0xFF, 0xFF, 0xFE, 0x00, 0x03, 0xFF, 0xFF, 0xFF, 0xFE, 0x00, 0x03, 0xFF, 0xFF, 0xFF,
    0xFE, 0x00, 0x03, 0xFF, 0xFF, 0xFF, 0xFE, 0x00, 0x03, 0xFF, 0xFF, 0xFF, 0xFE, 0x00, 0x03, 0xFF, 0xFF, 0xFF, 0xFE, 0x00, 0x07, 0xFF, 0xFF, 0xFF, 0xFE, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x07, 0xFF, 0x80, 0x00, 0x00, 0x00, 0x07, 0xFF, 0x80, 0x00, 0x00, 0x00, 0x07, 0xFF, 0x80, 0x00, 0x00, 0x00, 0x07, 0xFF,
    0xFF, 0xFF, 0xFC, 0x00, 0x07, 0xFF, 0xFF, 0xFF, 0xFC, 0x00, 0x07, 0xFF, 0xFF, 0xFF, 0xFC, 0x00, 0x07, 0xFF, 0xFF, 0xFF, 0xFC, 0x00, 0x07, 0xFF, 0xFF, 0xFF, 0xFC, 0x00, 0x07, 0xFF, 0xFF, 0xFF,
    0xFC, 0x00, 0x07, 0xFF, 0xFF, 0xFF, 0xFC, 0x00, 0x07, 0xFF, 0xFF, 0xFF, 0xFC, 0x00, 0x07, 0xFF, 0xFF, 0xFF, 0xFC, 0x00, 0x07, 0xFF, 0xFF, 0xFF, 0xFC, 0x00, 0x07, 0xFF, 0xFF, 0xFF, 0xFC, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02, 0x00, 0x01,
};

static bool crop_file(const char *rel)                        // the names of Main_MiSTer's table: the core's name there is Amiga (AmigaVision) or Minimig
{
    return !strcasecmp(rel, "Amiga_vadjust.dat") || !strcasecmp(rel, "Minimig_vadjust.dat");
}

// Two paths compared as FAT does it: without regard to the case of A-Z and of Latin-1's letters (UTF-8 C3 80 .. C3 BE); every slash more than one counts as one.
static int next_folded(const char **p)
{
    int c = (uint8_t)*(*p)++;
    if (c == 0xC3 && **p) {
        int d = (uint8_t)*(*p)++;
        if (d >= 0xA0 && d <= 0xBE && d != 0xB7) d -= 0x20;
        return c << 8 | d;
    }
    return c >= 'a' && c <= 'z' ? c - 32 : c;
}
enum { APART = 0, BELOW = 1, SAME = 2 };
static int relation(const char *a, const char *b)            // what b is to a: the same, something below it, neither
{
    for (;;) {
        while (a[0] == '/' && (a[1] == '/' || !a[1])) a++;
        while (b[0] == '/' && (b[1] == '/' || !b[1])) b++;
        if (!*a) return !*b ? SAME : *b == '/' ? BELOW : APART;
        if (!*b || next_folded(&a) != next_folded(&b)) return APART;
    }
}
static void parent_of(const char *rel, char *par)            // both SHARE_REL_MAX
{
    snprintf(par, SHARE_REL_MAX, "%s", rel);
    char *s = strrchr(par, '/');
    if (s) *s = 0; else par[0] = 0;
}

// An entry's disk key comes from its name alone, and a listing is in the order of the keys. So the next entry is the one with the next key, also when others of the folder were deleted or renamed
// since, or when another folder was listed in between.
static uint32_t key_of(const char *name)
{
    uint32_t h = 2166136261u;
    for (; *name; name++) h = (h ^ (uint8_t)*name) * 16777619u;
    return KEY_BASE + 1 + h % (0x7FFFFFFEu - KEY_BASE);
}

// The name of the medium as the Amiga shows it, 0 for one it does not get to see: the Amiga's name has to lead back to the same file (a "%" that the folder disk's rule did not write does not), and
// ":" and "/" are no part of a name there.
static int shown_name(const char *host, uint8_t *an)         // AMIGA_NAME_MAX bytes
{
    char back[3 * 128];
    int l = folderhd_host_to_aname(host, an, (int)AMIGA_NAME_MAX);
    if (l <= 0 || l > (int)AMIGA_NAME_MAX || memchr(an, ':', (size_t)l) || memchr(an, '/', (size_t)l)) return 0;
    return folderhd_aname_to_host(an, l, back, sizeof(back)) > 0 && relation(host, back) == SAME ? l : 0;
}

Share::Share() : fs_(0), held_(0), held_ctx_(0), next_key_(1), next_fp_(1), note_(0), number_(0), crop_have_(false), crop_gen_(0), cap_key_(0), cap_len_(0), ents_(0), order_(0), nents_(0)
{
    root_[0] = list_rel_[0] = 0;
    memset(crop_, 0, sizeof(crop_));
    memset(&root_lock_, 0, sizeof(root_lock_));
    root_lock_.key = SHARE_ROOT_KEYS;
    root_lock_.mode = (uint8_t)SHARED_LOCK;
    locks_ = (Lock *)calloc(SHARE_MAX_LOCKS, sizeof(Lock));
    files_ = (File *)calloc(SHARE_MAX_FILES, sizeof(File));
}
Share::~Share()
{
    close_all();
    drop_listing();
    free(locks_);
    free(files_);
}

void Share::drop_listing()
{
    free(ents_);
    free(order_);
    ents_ = 0;
    order_ = 0;
    nents_ = 0;
}
bool Share::sync_file(File &f)
{
    if (f.dirty && f.f->sync()) {
        f.dirty = f.told = false;
    }
    return !f.dirty;
}
void Share::close_all()
{
    cap_key_ = 0;
    for (int i = 0; files_ && i < SHARE_MAX_FILES; i++) {
        if (files_[i].key && files_[i].f && fs_) {
            if (!sync_file(files_[i])) {
                printf("[share] %s could not be written back\n", files_[i].rel);
            }
            fs_->close(files_[i].f);
        }
        memset(&files_[i], 0, sizeof(File));
    }
    if (locks_) {
        memset(locks_, 0, SHARE_MAX_LOCKS * sizeof(Lock));
    }
}
void Share::reset()                                 // the keys go on counting: one that somebody still holds must never name something else
{
    close_all();
    drop_listing();
}
void Share::leave_root()
{
    reset();
    root_lock_.key = root_lock_.key == 0x7FFFFFFFu ? SHARE_ROOT_KEYS : root_lock_.key + 1;
    root_lock_.last_key = 0;
}
void Share::clear_root()
{
    if (root_[0]) leave_root();
    root_[0] = 0;
}
void Share::set_root(const char *folder)
{
    while (*folder == ' ') {
        folder++;
    }
    size_t n = strlen(folder);
    while (n > 1 && folder[n - 1] == '/') {
        n--;
    }
    if (folder[0] != '/' || n >= sizeof(root_)) {
        clear_root();
        return;
    }
    if (strlen(root_) == n && !memcmp(root_, folder, n)) {
        return;                                     // the same folder again (the settings are applied at every reset): what is open stays open
    }
    leave_root();                                   // a changed folder starts from nothing
    number_ = number_ == 255 ? 1 : number_ + 1;
    memcpy(root_, folder, n);                       // not looked at here: its medium may come later (a stick, a network drive); every request looks (ERR_NO_DISK)
    root_[n] = 0;
}
bool Share::pending() const
{
    for (int i = 0; files_ && i < SHARE_MAX_FILES; i++) {
        if (files_[i].dirty) return true;
    }
    return false;
}
int Share::flush(char *msg, int msglen)
{
    int bad = 0;
    for (int i = 0; files_ && i < SHARE_MAX_FILES; i++) {
        File &f = files_[i];
        if (f.key && !sync_file(f) && !f.told) {
            f.told = true;
            if (!bad++ && msg && msglen > 0) {
                snprintf(msg, (size_t)msglen, "Shared folder: a file could not be written back. Is its medium there? Do it again to go on without it. (%s)", f.rel);
            }
        }
    }
    return bad ? 1 : 0;
}
int Share::nlocks() const
{
    int n = 0;
    for (int i = 0; locks_ && i < SHARE_MAX_LOCKS; i++) n += locks_[i].key != 0;
    return n;
}
int Share::nfiles() const
{
    int n = 0;
    for (int i = 0; files_ && i < SHARE_MAX_FILES; i++) n += files_[i].key != 0;
    return n;
}
Share::Lock *Share::lock_of(uint32_t key)                       // 0 is the driver's "no lock", the root
{
    if (key == 0 || key == root_lock_.key) return &root_lock_;
    for (int i = 0; i < SHARE_MAX_LOCKS; i++) {
        if (locks_[i].key == key) return &locks_[i];
    }
    return 0;
}
Share::File *Share::file_of(uint32_t key)
{
    for (int i = 0; key && i < SHARE_MAX_FILES; i++) {
        if (files_[i].key == key) return &files_[i];
    }
    return 0;
}
Share::Lock *Share::add_lock(uint8_t mode, const char *rel, int *err)
{
    if (!rel[0]) return &root_lock_;
    for (int i = 0; i < SHARE_MAX_LOCKS; i++) {
        if (!locks_[i].key) {
            do {
                locks_[i].key = next_key_;
                next_key_ = next_key_ >= SHARE_ROOT_KEYS - 1 ? 1 : next_key_ + 1;
            } while (lock_of(locks_[i].key) != &locks_[i]);
            locks_[i].mode = mode;
            snprintf(locks_[i].rel, sizeof(locks_[i].rel), "%s", rel);
            return &locks_[i];
        }
    }
    *err = ERR_NO_FREE_STORE;
    return 0;
}
void Share::host_path(const char *rel, char *out, int n) const
{
    snprintf(out, n, "%s%s%s", root_, rel[0] ? "/" : "", rel);
}
bool Share::kind(const char *rel, bool *dir, uint64_t *size)
{
    char p[FS_PATH_MAX];
    uint64_t sz = 0;
    bool d = false;
    if (!root_[0]) {                                // no folder: the root and nothing in it
        if (rel[0]) return false;
        if (dir) *dir = true;
        if (size) *size = 0;
        return true;
    }
    host_path(rel, p, sizeof(p));
    if (!fs_->stat(p, &sz, &d)) return false;
    if (dir) *dir = d;
    if (size) *size = sz;
    return true;
}

// Nothing was found at a path: is it not there, or did the medium not answer? The root has to be there, and a network drive says how its last contact ended.
int Share::missing()
{
    bool d = false;
    if (!kind("", &d, 0) || !d) return ERR_NO_DISK;
    char name[32];
    MediumInfo m;
    size_t n = strcspn(root_ + (root_[0] == '/'), "/");
    if (!root_[0] || n >= sizeof(name)) return ERR_OBJECT_NOT_FOUND;
    memcpy(name, root_ + 1, n);
    name[n] = 0;
    return fs_->medium_info(name, &m) && !m.ready ? ERR_NO_DISK : ERR_OBJECT_NOT_FOUND;
}
// An FTP host (netfs.cc) takes a file whole when it is closed and does not say whether it arrived, and a file it does not name may be there all the same: nothing is written to one. A network drive
// (NFS, SMB) answers every write and every sync, and missing() tells its silence from an absent file: it is written like a stick.
bool Share::read_only()
{
    return root_[0] && ((!strncasecmp(root_, "/ftp", 4) && (!root_[4] || root_[4] == '/')) || !fs_->writable(root_));
}
bool Share::is_open(const char *rel, bool writers)
{
    for (int i = 0; i < SHARE_MAX_FILES; i++) {
        if (files_[i].key && (files_[i].wr || !writers) && relation(rel, files_[i].rel) != APART) return true;
    }
    return false;
}
bool Share::is_locked(const char *rel)
{
    for (int i = 0; i < SHARE_MAX_LOCKS; i++) {
        if (locks_[i].key && relation(rel, locks_[i].rel) != APART) return true;
    }
    return false;
}

bool Share::own_icon(const char *rel)
{
    bool d;
    return root_[0] && !strcasecmp(rel, "Disk.info") && !kind(rel, 0, 0) && kind("", &d, 0);
}

// The Amiga's name (BSTR bytes) below the lock `key` (0: the root) as a path of the shared folder, without ".." and without a way out: "a//b" (the empty part is the
// parent), "/x" (the parent), ":x" (from the root). What stands before a ":" is a name AmigaDOS has resolved already, a volume, a device or an assign: the lock that comes with it is
// where the rest begins. Latin-1 into UTF-8 by the folder disk's rule. 0 or an AmigaDOS error.
int Share::resolve(uint32_t key, const uint8_t *an, int alen, char *rel, bool *is_root)
{
    char cur[SHARE_REL_MAX];
    cur[0] = 0;
    Lock *l = lock_of(key);
    if (!l) return ERR_INVALID_LOCK;
    snprintf(cur, sizeof(cur), "%s", l->rel);
    int i = 0;
    for (int k = 0; k < alen; k++) {
        if (an[k] == ':') {
            if (k == 0) cur[0] = 0;
            i = k + 1;
            break;
        }
    }
    for (;;) {
        int j = i;
        while (j < alen && an[j] != '/') j++;
        const bool last = j == alen;
        if (j == i) {
            if (!last) {                                            // an empty part before a "/": the parent ("/x", "a//b"); a trailing "/" is nothing
                if (!cur[0]) return ERR_OBJECT_NOT_FOUND;           // above the root
                char *sl = strrchr(cur, '/');
                if (sl) *sl = 0; else cur[0] = 0;
            }
        } else {
            char seg[3 * 256 + 4];
            int n = folderhd_aname_to_host(an + i, j - i, seg, sizeof(seg));
            if (n <= 0) return ERR_OBJECT_NOT_FOUND;
            if (!strcmp(seg, ".") || !strcmp(seg, "..")) return ERR_OBJECT_NOT_FOUND;
            if (strlen(cur) + 1 + (size_t)n >= sizeof(cur) || strlen(root_) + strlen(cur) + 2 + (size_t)n >= FS_PATH_MAX) return ERR_LINE_TOO_LONG;
            if (cur[0]) strcat(cur, "/");
            strcat(cur, seg);
        }
        if (last) break;
        i = j + 1;
    }
    snprintf(rel, SHARE_REL_MAX, "%s", cur);
    if (is_root) *is_root = cur[0] == 0;
    return 0;
}

// The entries of the folder `rel` for the examine calls, those the Amiga can show (shown_name; the medium's listing cut none of the names).
int Share::list_dir(const char *rel)
{
    drop_listing();
    ents_ = (FsEntryShort *)malloc(sizeof(FsEntryShort) * SHARE_MAX_ENTRIES);
    order_ = (Order *)malloc(sizeof(Order) * SHARE_MAX_ENTRIES);
    char p[FS_PATH_MAX];
    host_path(rel, p, sizeof(p));
    int n = !ents_ || !order_ ? 0 : root_[0] ? fs_->list_short(p, ents_, SHARE_MAX_ENTRIES) : 0;
    if (!ents_ || !order_ || n < 0) {
        const int err = n < 0 ? missing() : ERR_NO_FREE_STORE;
        drop_listing();
        return err;
    }
    for (int i = 0; i < n; i++) {
        uint8_t an[AMIGA_NAME_MAX + 2];
        if (ents_[i].cut || !shown_name(ents_[i].name, an)) continue;
        order_[nents_].key = key_of(ents_[i].name);
        order_[nents_++].at = (uint16_t)i;
    }
    for (int gap = nents_ / 2; gap > 0; gap /= 2) {                 // Shell's sort: no recursion on the service task's stack
        for (int i = gap; i < nents_; i++) {
            const Order o = order_[i];
            int j = i;
            for (; j >= gap && after(order_[j - gap], o.key, ents_[o.at].name); j -= gap) order_[j] = order_[j - gap];
            order_[j] = o;
        }
    }
    snprintf(list_rel_, sizeof(list_rel_), "%s", rel);
    return 0;
}
bool Share::after(const Order &o, uint32_t key, const char *name) const     // two names with the same key are in the order of the names
{
    return o.key != key ? o.key > key : strcmp(ents_[o.at].name, name) > 0;
}
// `rel` was deleted or has another name now: it leaves the listing of its folder, and a listing of itself or of something below it goes.
void Share::forget_entry(const char *rel)
{
    if (!ents_) return;
    if (relation(rel, list_rel_) != APART) {
        drop_listing();
        return;
    }
    const char *s = strrchr(rel, '/');
    char par[SHARE_REL_MAX];
    parent_of(rel, par);
    if (relation(par, list_rel_) != SAME) return;
    for (int i = 0; i < nents_; i++) {
        if (relation(s ? s + 1 : rel, ents_[order_[i].at].name) == SAME) {
            memmove(&order_[i], &order_[i + 1], (size_t)(--nents_ - i) * sizeof(Order));
            return;
        }
    }
}

// The reply to examine: the entry in the layout of ExamineObjectResponse (+12 disk_key, +16 type, +20 size, +24 protection, +28 date[3], +40 the name as a BSTR).
static void fill_exam(uint8_t *rs, uint32_t disk_key, bool dir, uint64_t size, const uint32_t date[3], const char *host_name, uint32_t *rlen)
{
    uint8_t an[AMIGA_NAME_MAX + 2];
    int l = folderhd_host_to_aname(host_name, an, (int)AMIGA_NAME_MAX);
    if (l < 0 || l > (int)AMIGA_NAME_MAX) l = 0;
    wr32(rs + 12, disk_key);
    wr32(rs + 16, (uint32_t)(dir ? ST_USERDIR : ST_FILE));
    wr32(rs + 20, size > 0xFFFFFFFFull ? 0xFFFFFFFFu : (uint32_t)size);
    wr32(rs + 24, 0);
    wr32(rs + 28, date[0]);
    wr32(rs + 32, date[1]);
    wr32(rs + 36, date[2]);
    rs[40] = (uint8_t)l;
    memcpy(rs + 41, an, (size_t)l);
    *rlen = 41 + (uint32_t)l;
}
static const char *last_part(const char *rel)
{
    const char *s = strrchr(rel, '/');
    return s ? s + 1 : rel;
}

int Share::do_request(uint32_t type, const uint8_t *rq, uint32_t sz, uint8_t *rs, uint32_t *rlen, ShareWin &w)
{
    int err = 0;
    static char rel[SHARE_REL_MAX], path[FS_PATH_MAX], rel2[SHARE_REL_MAX], path2[FS_PATH_MAX];      // static as serve()'s buffers
    bool dir = false;
    uint64_t size = 0;
    // the BSTR at `off` of the request (length byte, bytes); false when it does not fit in the request
    auto bstr = [&](uint32_t off, const uint8_t **p, int *n) -> bool {
        if (off + 1 > sz) return false;
        *n = rq[off];
        *p = rq + off + 1;
        return off + 1 + (uint32_t)*n <= sz;
    };
    auto held = [&](const char *p) -> bool { return root_[0] && held_ && held_(held_ctx_, p); };             // the image of a drive that is in use, or a folder it lies in
    switch (type) {
    case ACTION_TRX_STARTED:                                         // the Amiga started again, and by itself: nobody holds what was open before
        reset();
        return 0;
    case ACTION_LOCATE_OBJECT: {
        const uint8_t *an; int al;
        if (sz < 17 || !bstr(16, &an, &al)) return ERR_BAD_NUMBER;
        if ((err = resolve(rd32(rq + 8), an, al, rel, 0)) != 0) return err;
        if (!kind(rel, &dir, 0) && !own_icon(rel)) return missing();
        Lock *l = add_lock((uint8_t)rd32(rq + 12), rel, &err);
        if (!l) return err;
        wr32(rs + 12, l->key);
        *rlen = 16;
        return 0;
    }
    case ACTION_FREE_LOCK: {
        if (sz < 12) return ERR_BAD_NUMBER;
        uint32_t k = rd32(rq + 8);
        if (Lock *l = lock_of(k)) {
            if (k && ents_ && relation(list_rel_, l->rel) == SAME) drop_listing();
            if (l != &root_lock_) memset(l, 0, sizeof(*l));
        }
        return 0;
    }
    case ACTION_COPY_DIR: {
        if (sz < 12) return ERR_BAD_NUMBER;
        Lock *l = lock_of(rd32(rq + 8));
        if (!l) return ERR_OBJECT_NOT_FOUND;
        snprintf(rel, sizeof(rel), "%s", l->rel);
        Lock *n = add_lock(l->mode, rel, &err);
        if (!n) return err;
        wr32(rs + 12, n->key);
        *rlen = 16;
        return 0;
    }
    case ACTION_PARENT: {
        if (sz < 12) return ERR_BAD_NUMBER;
        Lock *l = lock_of(rd32(rq + 8));
        if (!l) return ERR_OBJECT_NOT_FOUND;
        wr32(rs + 12, 0);
        *rlen = 16;
        if (l->rel[0]) {
            parent_of(l->rel, rel);
            Lock *n = add_lock((uint8_t)SHARED_LOCK, rel, &err);
            if (!n) return err;
            wr32(rs + 12, n->key);
        }
        return 0;
    }
    case ACTION_EXAMINE_OBJECT: {
        if (sz < 12) return ERR_BAD_NUMBER;
        uint32_t k = rd32(rq + 8);
        Lock *l = lock_of(k);
        if (!l) return ERR_INVALID_LOCK;
        const char *r = l->rel;
        if (!kind(r, &dir, &size)) {
            if (!own_icon(r)) return missing();
            size = sizeof(disk_info);
        }
        uint32_t date[3] = { 0, 0, 0 };
        if (dir && (err = list_dir(r)) != 0) return err;
        fill_exam(rs, KEY_BASE, dir, dir ? 0 : size, date, r[0] ? last_part(r) : "Shared", rlen);
        return 0;
    }
    case ACTION_EXAMINE_NEXT: {
        if (sz < 16) return ERR_BAD_NUMBER;
        uint32_t k = rd32(rq + 8), dk = rd32(rq + 12);
        Lock *l = lock_of(k);
        if (!l) return ERR_INVALID_LOCK;
        if (dk < KEY_BASE) return ERR_NO_MORE_ENTRIES;
        if (!ents_ || relation(list_rel_, l->rel) != SAME) {        // another directory was listed in between (or a reset): this one again
            if ((err = list_dir(l->rel)) != 0) return err;
        }
        int i = 0;
        while (i < nents_ && !(l->last_key == dk ? after(order_[i], dk, l->last) : order_[i].key > dk)) i++;
        if (i == nents_) {
            drop_listing();                                         // the end of the listing frees it
            return ERR_NO_MORE_ENTRIES;
        }
        const FsEntryShort &e = ents_[order_[i].at];
        l->last_key = order_[i].key;
        snprintf(l->last, sizeof(l->last), "%s", e.name);
        uint32_t date[3];
        amiga_date(e.fdate, e.ftime, date);
        fill_exam(rs, order_[i].key, e.dir, e.dir ? 0 : e.size, date, e.name, rlen);
        return 0;
    }
    case ACTION_EXAMINE_FH: {
        if (sz < 12) return ERR_BAD_NUMBER;
        File *f = file_of(rd32(rq + 8));
        if (!f) return ERR_OBJECT_NOT_FOUND;
        uint32_t date[3] = { 0, 0, 0 };
        fill_exam(rs, KEY_BASE, false, f->size, date, last_part(f->rel), rlen);
        return 0;
    }
    case ACTION_FINDINPUT: case ACTION_FINDOUTPUT: case ACTION_FINDUPDATE: {
        const uint8_t *an; int al;
        if (sz < 13 || !bstr(12, &an, &al)) return ERR_BAD_NUMBER;
        bool root;
        if ((err = resolve(rd32(rq + 8), an, al, rel, &root)) != 0) return err;
        if (root) return ERR_OBJECT_WRONG_TYPE;
        bool exists = kind(rel, &dir, &size);
        if (exists && dir) return ERR_OBJECT_WRONG_TYPE;
        const bool icon = type == ACTION_FINDINPUT && own_icon(rel), wr = type != ACTION_FINDINPUT, crop = wr && crop_file(rel), ro = wr && read_only();
        if (ro && !crop) return ERR_DISK_WRITE_PROTECTED;
        if (!exists && !icon && !(ro && crop)) {
            err = missing();
            if (!wr || (err == ERR_NO_DISK && !crop)) return err;
        }
        host_path(rel, path, sizeof(path));
        if (wr && root_[0] && (is_open(rel, type == ACTION_FINDUPDATE) || held(path))) return ERR_OBJECT_IN_USE;
        File *f = 0;
        for (int i = 0; i < SHARE_MAX_FILES && !f; i++) if (!files_[i].key) f = &files_[i];
        if (!f) return ERR_NO_FREE_STORE;
        CoreFile *cf = 0;                                           // null: the file is written into nothing (no folder; the crop table when the medium does not take it)
        if (root_[0] && !ro && (type == ACTION_FINDOUTPUT || (type == ACTION_FINDUPDATE && !exists))) {
            if (!fs_->save(path, "", 0) && !crop) {                 // a new empty file (FINDOUTPUT: the old one is replaced); the parent folder has to be there
                bool pd = false;
                parent_of(rel, rel2);
                return kind(rel2, &pd, 0) && pd ? ERR_DISK_WRITE_PROTECTED : ERR_DIR_NOT_FOUND;
            }
        }
        if (root_[0] && !ro && !icon) {
            cf = fs_->open(path, wr);
            if (!cf && !crop) return missing();
            if (cf && wr && !cf->writable()) {
                fs_->close(cf);
                cf = 0;
                if (!crop) return ERR_DISK_WRITE_PROTECTED;
            }
        }
        do {
            f->key = next_fp_;
            next_fp_ = next_fp_ >= 0x7FFFFFFFu ? 1 : next_fp_ + 1;
        } while (file_of(f->key) != f);
        f->f = cf;
        f->pos = 0;
        f->size = cf ? cf->size() : icon ? sizeof(disk_info) : 0;
        f->icon = icon;
        f->wr = wr;
        snprintf(f->rel, sizeof(f->rel), "%s", rel);
        if (crop) capture(*f, type == ACTION_FINDUPDATE);
        wr32(rs + 12, f->key);
        *rlen = 16;
        return 0;
    }
    case ACTION_READ: {
        if (sz < 20) return ERR_BAD_NUMBER;
        uint32_t want = rd32(rq + 16), got = 0;
        if (want > SHARE_BUF) want = SHARE_BUF;
        File *f = file_of(rd32(rq + 8));
        // MiSTer's driver never replies to its caller after an answer without success: a failed read is a read of fewer bytes, and the error stands beside it for a driver that looks
        if (f && (f->f || f->icon) && f->pos < f->size) {
            uint64_t left = f->size - f->pos;
            uint32_t n = left < want ? (uint32_t)left : want;
            uint8_t *buf = (uint8_t *)rs + 64;                      // the reply is short; the data goes to the window from the work area behind it
            if (f->icon) memcpy(buf, disk_info + f->pos, n);
            if (f->icon || f->f->read(f->pos, buf, n)) {
                w.write(WIN_DATA, buf, n);
                f->pos += n;
                got = n;
            } else {
                printf("[share] read of %s at %u failed\n", f->rel, (unsigned)f->pos);
                note_ = (uint32_t)(missing() == ERR_NO_DISK ? ERR_NO_DISK : ERR_SEEK_ERROR);
            }
        }
        wr32(rs + 12, got);
        *rlen = 16;
        return 0;
    }
    case ACTION_WRITE: {
        if (sz < 20) return ERR_BAD_NUMBER;
        uint32_t want = rd32(rq + 16), put = 0;
        if (want > SHARE_BUF) want = SHARE_BUF;
        File *f = file_of(rd32(rq + 8));
        if (f && !f->wr && want) note_ = (uint32_t)make_writer(*f);   // AmigaDOS writes through a file opened with MODE_OLDFILE too
        if (f && f->wr && want) {
            uint8_t *buf = (uint8_t *)rs + 64;
            w.read(WIN_DATA, buf, want);
            if (f->key == cap_key_ && f->pos < SHARE_CROP_BYTES) {   // the crop table on its way to the medium
                const uint32_t at = (uint32_t)f->pos, n = want < SHARE_CROP_BYTES - at ? want : SHARE_CROP_BYTES - at;
                if (at > cap_len_) memset(cap_ + cap_len_, 0, at - cap_len_);
                memcpy(cap_ + at, buf, n);
                if (at + n > cap_len_) cap_len_ = at + n;
            }
            if (!f->f || f->f->write(f->pos, buf, want)) {
                f->dirty = f->f != 0;
                f->pos += want;
                if (f->pos > f->size) f->size = f->pos;
                put = want;
            } else {
                printf("[share] write of %s at %u failed\n", f->rel, (unsigned)f->pos);
                f->dirty = true;                                     // a part of it may be in the file
                note_ = (uint32_t)(missing() == ERR_NO_DISK ? ERR_NO_DISK : ERR_DISK_FULL);
            }
        } else if (!f) {
            note_ = (uint32_t)ERR_OBJECT_NOT_FOUND;
        }
        wr32(rs + 12, put);
        *rlen = 16;
        return 0;
    }
    case ACTION_SEEK: {
        if (sz < 20) return ERR_BAD_NUMBER;
        File *f = file_of(rd32(rq + 8));
        if (!f) return ERR_OBJECT_NOT_FOUND;
        int64_t off = (int32_t)rd32(rq + 12), base = 0;
        int32_t mode = (int32_t)rd32(rq + 16);
        if (mode == OFFSET_CURRENT) base = (int64_t)f->pos;
        else if (mode == OFFSET_END) base = (int64_t)f->size;
        else (void)OFFSET_BEGINNING;
        int64_t np = base + off;
        if (np < 0 || np > 0x7FFFFFFFll) return ERR_SEEK_ERROR;
        wr32(rs + 12, (uint32_t)f->pos);
        f->pos = (uint64_t)np;
        *rlen = 16;
        return 0;
    }
    case ACTION_END: {
        if (sz < 12) return ERR_BAD_NUMBER;
        if (File *f = file_of(rd32(rq + 8))) {
            if (f->key == cap_key_) {                                    // the table is complete; a shorter one is none
                cap_key_ = 0;
                crop_have_ = cap_len_ == SHARE_CROP_BYTES;
                memcpy(crop_, cap_, sizeof(crop_));
                crop_gen_++;
            }
            if (!sync_file(*f)) {                                        // the program hears of it, and the file is closed all the same: it does not ask again
                printf("[share] %s could not be written back\n", f->rel);
                err = missing() == ERR_NO_DISK ? ERR_NO_DISK : ERR_DISK_FULL;
            }
            if (f->f) fs_->close(f->f);
            memset(f, 0, sizeof(*f));
        }
        return err;
    }
    case ACTION_DELETE_OBJECT: {
        const uint8_t *an; int al;
        if (sz < 13 || !bstr(12, &an, &al)) return ERR_BAD_NUMBER;
        bool root;
        if ((err = resolve(rd32(rq + 8), an, al, rel, &root)) != 0) return err;
        if (root) return ERR_DELETE_PROTECTED;
        if (read_only()) return ERR_DISK_WRITE_PROTECTED;
        if (!kind(rel, &dir, &size)) return missing();
        host_path(rel, path, sizeof(path));
        if (is_locked(rel) || is_open(rel, false) || held(path)) return ERR_OBJECT_IN_USE;
        if (dir) {
            FsEntry one;
            if (fs_->list(path, &one, 1) > 0) return ERR_DIRECTORY_NOT_EMPTY;
        }
        if (!fs_->remove(path)) {                                    // a folder that looks empty and does not go holds what the medium's listing leaves out, hidden files
            return missing() == ERR_NO_DISK ? ERR_NO_DISK : !fs_->writable(path) ? ERR_DISK_WRITE_PROTECTED : dir ? ERR_DIRECTORY_NOT_EMPTY : ERR_DELETE_PROTECTED;
        }
        forget_entry(rel);
        if (crop_file(rel)) {
            crop_have_ = false;
            crop_gen_++;
        }
        return 0;
    }
    case ACTION_RENAME_OBJECT: {
        if (sz < 18) return ERR_BAD_NUMBER;
        uint32_t nl = rq[16], nn = rq[17];
        if (18 + nl + nn > sz) return ERR_BAD_NUMBER;
        if ((err = resolve(rd32(rq + 8), rq + 18, (int)nl, rel, 0)) != 0) return err;
        if (read_only()) return ERR_DISK_WRITE_PROTECTED;
        if (!kind(rel, &dir, &size)) return missing();
        if ((err = resolve(rd32(rq + 12), rq + 18 + nl, (int)nn, rel2, 0)) != 0) return err;
        if (!rel[0] || !rel2[0]) return ERR_OBJECT_WRONG_TYPE;
        if (!strcmp(rel, rel2)) return 0;                           // the same name: nothing to do
        const int to = relation(rel, rel2);
        if (to == BELOW) return ERR_OBJECT_IN_USE;                  // a folder into itself: FatFs would do it, and the tree would hang on nothing
        if (to == APART && kind(rel2, 0, 0)) return ERR_OBJECT_EXISTS;
        host_path(rel, path, sizeof(path));
        host_path(rel2, path2, sizeof(path2));
        if (is_open(rel, false) || held(path)) return ERR_OBJECT_IN_USE;
        const size_t cut = strlen(rel), len = strlen(rel2);
        for (int i = 0; i < SHARE_MAX_LOCKS; i++) {
            if (locks_[i].key && relation(rel, locks_[i].rel) != APART && len + strlen(locks_[i].rel) - cut >= SHARE_REL_MAX) return ERR_LINE_TOO_LONG;
        }
        if (!(to == SAME ? rename_case(path, path2) : fs_->rename(path, path2))) {
            return missing() == ERR_NO_DISK ? ERR_NO_DISK : fs_->writable(path) ? ERR_DIR_NOT_FOUND : ERR_DISK_WRITE_PROTECTED;
        }
        forget_entry(rel);
        for (int i = 0; i < SHARE_MAX_LOCKS; i++) {                 // the locks of the renamed object and of what is below it follow
            if (locks_[i].key && relation(rel, locks_[i].rel) != APART) {
                snprintf(path, sizeof(path), "%s%s", rel2, locks_[i].rel + cut);
                snprintf(locks_[i].rel, sizeof(locks_[i].rel), "%s", path);
            }
        }
        return 0;
    }
    case ACTION_CREATE_DIR: {
        const uint8_t *an; int al;
        if (sz < 13 || !bstr(12, &an, &al)) return ERR_BAD_NUMBER;
        bool root;
        if ((err = resolve(rd32(rq + 8), an, al, rel, &root)) != 0) return err;
        if (read_only()) return ERR_DISK_WRITE_PROTECTED;
        if (root || kind(rel, 0, 0)) return ERR_OBJECT_EXISTS;
        bool pd = false;
        parent_of(rel, rel2);
        if (!kind(rel2, &pd, 0) || !pd) return missing() == ERR_NO_DISK ? ERR_NO_DISK : ERR_DIR_NOT_FOUND;
        host_path(rel, path, sizeof(path));
        Lock *l = add_lock((uint8_t)SHARED_LOCK, rel, &err);
        if (!l) return err;
        if (!root_[0] || !fs_->mkdir(path)) {
            memset(l, 0, sizeof(*l));
            return ERR_DISK_WRITE_PROTECTED;
        }
        wr32(rs + 12, l->key);
        *rlen = 16;
        return 0;
    }
    case ACTION_DISK_INFO: case ACTION_INFO: {
        uint64_t freeb = 0;
        uint32_t total = 10, used = 1;                               // as MiSTer's host when the medium cannot say, and when there is none
        if (root_[0] && fs_->free_bytes(root_, &freeb)) {
            // the medium says what is free, not its size: the disk shows that much, all of it free; less than 2 GB, because the Amiga's programs count the bytes in 31 bits
            total = freeb > 0x7FFFFFFFull ? 0x7FFFFFFFu / 512 : (uint32_t)(freeb / 512);
            used = 0;
        }
        wr32(rs + 12, total);
        wr32(rs + 16, used);
        wr32(rs + 20, 0);
        wr32(rs + 24, read_only());                                  // beyond MiSTer's answer: the driver says "write protected" for it
        *rlen = 28;
        return 0;
    }
    case ACTION_SET_PROTECT: case ACTION_SET_COMMENT:
        return 0;                                                    // answered, not stored (as MiSTer's)
    case ACTION_SAME_LOCK: {
        if (sz < 16) return ERR_BAD_NUMBER;
        Lock *a = lock_of(rd32(rq + 8)), *b = lock_of(rd32(rq + 12));
        if (!a || !b) return -1;                                     // LOCK_DIFFERENT
        return relation(a->rel, b->rel) == SAME ? 0 : 1;                  // LOCK_SAME: success; LOCK_SAME_VOLUME 1: the driver reads success 0 and the code as its answer
    }
    default:
        return ERR_ACTION_NOT_KNOWN;
    }
}

// A new name that differs from the old one in its case only: for the medium it is there already, so it goes by way of a third one.
bool Share::rename_case(const char *path, const char *path2)
{
    char tmp[FS_PATH_MAX];
    const char *s = strrchr(path, '/');
    const int n = (int)(s - path) + 1;
    for (unsigned i = 0; i < 100; i++) {
        uint64_t size;
        bool d;
        if (n + 14 > (int)sizeof(tmp)) return false;
        memcpy(tmp, path, (size_t)n);
        snprintf(tmp + n, sizeof(tmp) - (size_t)n, "trxren%02u.tmp", i);
        if (fs_->stat(tmp, &size, &d)) continue;
        if (!fs_->rename(path, tmp)) return false;
        if (fs_->rename(tmp, path2)) return true;
        if (!fs_->rename(tmp, path)) printf("[share] %s is now %s\n", path, tmp);
        return false;
    }
    return false;
}
void Share::capture(const File &f, bool update)              // the crop table on its way to the medium; an update changes the one that is there
{
    cap_key_ = f.key;
    cap_len_ = update && crop_have_ ? SHARE_CROP_BYTES : 0;
    memcpy(cap_, crop_, sizeof(cap_));
}
// The first write through a file that was opened for reading: the rules of FINDUPDATE, then the file is opened again to be written. 0 or the error; it is still open for reading then.
int Share::make_writer(File &f)
{
    static char path[FS_PATH_MAX];
    if (f.icon || !f.f || read_only()) return ERR_DISK_WRITE_PROTECTED;
    host_path(f.rel, path, sizeof(path));
    if (is_open(f.rel, true) || (held_ && held_(held_ctx_, path))) return ERR_OBJECT_IN_USE;
    CoreFile *n = fs_->open(path, true);
    if (!n) return missing();
    if (!n->writable()) {
        fs_->close(n);
        return ERR_DISK_WRITE_PROTECTED;
    }
    fs_->close(f.f);
    f.f = n;
    f.size = n->size();
    f.wr = true;
    if (crop_file(f.rel)) capture(f, true);
    return 0;
}

void Share::serve(ShareWin &w)
{
    static uint8_t rq[SHARE_REQ_MAX + 8];                           // static: the service task's stack is small; one request is served at a time (the poll holds the core lock)
    static uint8_t rs[64 + SHARE_BUF + 16];
    uint8_t h[4];
    w.read(WIN_REQ, h, 4);
    uint32_t sz = rd32(h);
    memset(rs, 0, 64);
    uint32_t rlen = 12;
    int err;
    note_ = 0;
    if (sz < 8 || sz > SHARE_REQ_MAX) {
        err = ERR_BAD_NUMBER;                                        // a bad packet is answered with an error, not left to the driver's wait
    } else {
        memcpy(rq, h, 4);
        w.read(WIN_REQ + 4, rq + 4, sz - 4);
        rq[sz] = 0;
        err = fs_ ? do_request(rd32(rq + 4), rq, sz, rs, &rlen, w) : ERR_NO_DISK;
    }
    wr32(rs + 4, err ? 0 : 1);
    wr32(rs + 8, err ? (uint32_t)err : note_);
    w.write(WIN_REQ, rs, rlen);
}

// ---- the application's side ---------------------------------------------------------------------------------------------------------------------------------------
namespace {
class CoreWin : public ShareWin {
public:
    CoreWin(CoreIo *io, uint32_t win) : io_(io), win_(win) { }
    void read(uint32_t off, void *buf, uint32_t n) { for (uint32_t i = 0; i < n; i++) ((uint8_t *)buf)[i] = io_->rd(win_ + off + i); }
    void write(uint32_t off, const void *buf, uint32_t n) { for (uint32_t i = 0; i < n; i++) io_->wr(win_ + off + i, ((const uint8_t *)buf)[i]); }
private:
    CoreIo *io_;
    uint32_t win_;
};
Share *g_share;
bool g_in_reset;

// A slot keeps the path of its image (`spec`), but not for one that is mounted read only (win_mount_ro) and not for a path its 200 bytes do not hold: then the name it shows has to do,
// "Work.hdf" or "Work.hdf (read only)", a long one shortened as winslot.cc and sectors.cc do it.
bool is_named(const char *path, const char *shown, size_t cap)
{
    static const char *const suffix[] = { "", " (read only)" };
    char s[64];
    for (int i = 0; i < 2; i++) {
        fs_short_name(s, cap - strlen(suffix[i]), last_part(path));
        strcat(s, suffix[i]);
        if (relation(s, shown) == SAME) return true;
    }
    return false;
}
// `path` is the image of a drive or a folder the image lies in; for a folder mounted as a hard disk also everything in the folder.
bool is_mounted(void *ctx, const char *path)
{
    CoreCtx *c = (CoreCtx *)ctx;
    bool unknown = false;                                    // an image that can be written, and nobody knows in which folder it is
    for (int i = 0; i < WIN_SLOTS_MAX; i++) {
        const WinSlot &w = win_all().slot[i];
        if (!w.mounted) continue;
        if (w.spec[0] ? relation(path, w.spec) != APART : is_named(path, w.name, sizeof(w.name))) return true;
        unknown = unknown || (!w.spec[0] && w.writable);
    }
    for (int i = 0; i < SEC_UNITS_MAX; i++) {
        const SecUnit &u = sec_all().unit[i];
        if (!u.mounted) continue;
        if (u.folder) {
            char dir[sizeof(u.spec)];
            snprintf(dir, sizeof(dir), "%s", strncmp(u.spec, "folder ", 7) ? "" : u.spec + 7);
            char *size = strrchr(dir, ',');
            if (size && !strcmp(size + strlen(size) - 3, " GB")) *size = 0;
            if (!dir[0] || relation(path, dir) != APART || relation(dir, path) != APART) return true;
            continue;
        }
        if (u.spec[0] ? relation(path, u.spec) != APART : is_named(path, u.name, sizeof(u.name))) return true;
        unknown = unknown || !u.spec[0];
    }
    uint64_t size;
    bool dir = false;
    return unknown && c->fs->stat(path, &size, &dir) && dir;
}
Share &share_of(CoreCtx *c)
{
    if (!g_share) {
        g_share = new Share();
    }
    g_share->bind(c->fs, is_mounted, c);
    return *g_share;
}
}

// What the driver on the Amiga looks at before it asks anything: the name (without it the machine is another one), a version, the folder's number last.
static void share_mark(CoreCtx *c, const ShareSpec &s, uint8_t number)
{
    static const char mark[] = "TRXSHARE\1";
    const uint32_t at = s.win + WIN_MARK;
    if (c->io->rd(at + 9) == number && c->io->rd(at + 8) == 1) {
        return;
    }
    for (uint32_t i = 0; i < 9; i++) {
        c->io->wr(at + i, (uint8_t)mark[i]);
    }
    c->io->wr(at + 9, number);
}

bool share_poll(CoreCtx *c, const ShareSpec &s)
{
    Share &sh = share_of(c);
    share_mark(c, s, sh.number());
    const bool rst = (c->io->rd(s.machine_status) & s.reset_mask) != 0;
    if (rst && !g_in_reset) {
        sh.reset();                                                  // the Amiga was reset: its driver starts again, nothing it had open is
    }
    g_in_reset = rst;
    if (!(c->io->rd(s.status) & 1)) {
        return false;
    }
    c->io->wr(s.ack, 1);                                             // before the request is read: the bell of the next one is a new one
    CoreWin w(c->io, s.win);
    sh.serve(w);
    c->io->wr(s.reply, 0);                                           // the answer is complete; the driver's wait ends on this word
    return true;
}

void share_set_folder(CoreCtx *c, const char *folder)
{
    share_of(c).set_root(folder);
}
const uint8_t *share_crop_table(CoreCtx *c, uint32_t *gen)
{
    return share_of(c).crop_table(gen);
}
void share_reset(CoreCtx *c)
{
    share_of(c).reset();
}
int share_media_flush(CoreCtx *c, char *msg, int msglen)
{
    return share_of(c).flush(msg, msglen);
}
bool share_media_pending(CoreCtx *c)
{
    return share_of(c).pending();
}

bool share_disk_part(const uint8_t *pk, uint32_t n, uint32_t off, uint8_t *buf, uint32_t len)
{
    enum { BLOCK = 512, REC = 2 + BLOCK };
    memset(buf, 0, len);
    if (n < 10 || memcmp(pk, "TRXDISK1", 8)) return false;
    for (uint32_t at = 8; at + 2 <= n; at += REC) {
        const uint32_t block = pk[at] << 8 | pk[at + 1], to = block * BLOCK;
        if (block == 0xFFFF) return true;
        if (at + REC > n || to >= SHARE_DISK_BYTES) return false;
        if (to >= off && to < off + len) memcpy(buf + to - off, pk + at + 2, BLOCK);
    }
    return false;                                        // it breaks off
}

bool share_disk_make(CoreFs *fs, const uint8_t *pk, uint32_t n, const char *adf)
{
    enum { CHUNK = 16384 };
    uint8_t *want = (uint8_t *)malloc(2 * CHUNK), *have = want + CHUNK;
    bool ok = want && share_disk_part(pk, n, 0, want, CHUNK);
    CoreFile *f = ok ? fs->open(adf, false) : 0;
    bool same = f && f->size() == SHARE_DISK_BYTES;
    for (uint32_t o = 0; same && o < SHARE_DISK_BYTES; o += CHUNK) {
        share_disk_part(pk, n, o, want, CHUNK);
        same = f->read(o, have, CHUNK) && !memcmp(want, have, CHUNK);
    }
    if (f) fs->close(f);
    if (ok && !same) {
        const bool made = fs->save(adf, "", 0);
        f = made ? fs->open(adf, true) : 0;
        ok = f != 0;
        for (uint32_t o = 0; ok && o < SHARE_DISK_BYTES; o += CHUNK) {
            share_disk_part(pk, n, o, want, CHUNK);
            ok = f->write(o, want, CHUNK);
        }
        ok = ok && f->sync();
        if (f) fs->close(f);
        if (!ok && made) fs->remove(adf);                // no half a disk
    }
    free(want);
    return ok;
}
