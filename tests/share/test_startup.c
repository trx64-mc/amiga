// SPDX-License-Identifier: GPL-3.0-or-later
// T388: the driver's lines in a person's startup file (cores/common/share_disk/startup.h) on a file system in memory. Every call to it fails once, fails from there on, lies (a write that says it was
// complete and was not) or is the last one before the power goes; what must hold: an error leaves the file, its protection bits and its comment as they were, and after the power went the next
// Install or Remove finds the old file or the new one, whole. run.sh runs it, and then again with startup.h changed for the worse in one place at a time: each of those has to fail.
#include <setjmp.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
typedef unsigned char UBYTE; typedef unsigned short UWORD; typedef unsigned int ULONG; typedef int LONG;
struct Env { int none; };
enum { MODE_OLD = 1005, MODE_NEW = 1006 };

struct File { int used, locked; char name[80], comment[80], leads_to[80]; LONG prot, n; UBYTE b[40000]; };
static struct File fs[8];
static struct { int f, at; } hand[8];
static int old_dos, op, bad_op, checks, failed;
static enum { NONE, ONCE, ON, LIE, POWER } mode;
static LONG err_no;
static jmp_buf off;

static int hit(void)                                              // this call goes wrong
{
    op++;
    if (mode == POWER && op == bad_op) longjmp(off, 1);
    return (mode == ONCE && op == bad_op) || (mode == ON && op >= bad_op);
}
static int look(const char *n)
{
    for (int i = 0; i < 8; i++) if (fs[i].used && !strcasecmp(fs[i].name, n)) return i;
    err_no = 205;
    return -1;
}
static LONG no(LONG e) { err_no = e; return 0; }
static LONG f_open(const char *n, int m)
{
    int i = look(n);
    if (hit()) return no(m == MODE_NEW ? 221 : 205);
    if (i < 0) {
        if (m == MODE_OLD) return 0;
        for (i = 0; fs[i].used; i++) ;
        memset(&fs[i], 0, sizeof(fs[i]));
        fs[i].used = 1;
        strcpy(fs[i].name, n);
    }
    if (m == MODE_NEW) fs[i].n = 0;
    for (int h = 1; h < 8; h++) if (hand[h].f < 0) { hand[h].f = i; hand[h].at = 0; return h; }
    abort();
}
static LONG f_close(LONG h) { int bad = hit(); hand[h].f = -1; return old_dos || bad ? 0 : -1; }      // 1.3: no result, here always the one that looks like an error
static LONG f_read(LONG h, void *b, LONG n)
{
    struct File *f = &fs[hand[h].f];
    if (hit()) { err_no = 1; return -1; }
    if (n > f->n - hand[h].at) n = f->n - hand[h].at;
    memcpy(b, f->b + hand[h].at, (size_t)n);
    hand[h].at += n;
    return n;
}
static LONG f_write(LONG h, const void *b, LONG n)
{
    struct File *f = &fs[hand[h].f];
    if ((mode == POWER || mode == LIE) && op + 1 == bad_op) {      // half of it is on the disk
        memcpy(f->b, b, (size_t)n / 2);
        f->n = mode == LIE ? n : n / 2;
        if (mode == LIE) memset(f->b + n / 2, 0, (size_t)(n - n / 2));
    }
    if (hit()) { memcpy(f->b, b, (size_t)n / 3); f->n = n / 3; err_no = 221; return -1; }
    if (mode == LIE && op == bad_op) return n;
    memcpy(f->b, b, (size_t)n);
    f->n = n;
    return n;
}
static LONG f_delete(const char *n) { int i = look(n); if (hit()) return no(214); if (i < 0) return 0; if (fs[i].prot & 1) return no(222); fs[i].used = 0; return -1; }
static LONG f_rename(const char *a, const char *b)
{
    int i = look(a), j = look(b);
    if (hit()) return no(214);
    if (i < 0) return no(205);
    if (j >= 0 && j != i) return no(203);
    strcpy(fs[i].name, b);
    return -1;
}
static LONG f_lock(const char *n) { int i = look(n); return hit() ? no(202) : i < 0 ? no(205) : i + 1; }
static LONG f_examine(LONG l, void *fib)
{
    if (hit()) return no(103);
    char *p = fib;
    strcpy(p + 8, fs[l - 1].leads_to[0] ? fs[l - 1].leads_to : strchr(fs[l - 1].name, '/') + 1);
    memcpy(p + 116, &fs[l - 1].prot, 4);
    strcpy(p + 144, fs[l - 1].comment);
    return -1;
}
static LONG f_protect(const char *n, LONG p) { int i = look(n); if (hit() || i < 0) return no(214); fs[i].prot = p; return -1; }
static LONG f_comment(const char *n, const char *c) { int i = look(n); if (hit() || i < 0) return no(214); strcpy(fs[i].comment, c); return -1; }
#define OLD_DOS old_dos
#define Open(n, m) f_open(n, m)
#define Close(f) f_close(f)
#define Read(f, b, n) f_read(f, b, n)
#define Write(f, b, n) f_write(f, b, n)
#define DeleteFile(n) f_delete(n)
#define Rename(a, b) f_rename(a, b)
#define Lock(n) f_lock(n)
#define UnLock(l) ((void)(l))
#define Examine(l, f) f_examine(l, f)
#define IoErr() err_no
#define SetProtection(n, m) f_protect(n, m)
#define SetComment(n, c) f_comment(n, c)
#include "startup.h"

static struct Env env;
static UBYTE two[2 * FILE_MAX], a[FILE_MAX + 200], b[FILE_MAX + 200] __attribute__((aligned(8))), c[FILE_MAX + 200] __attribute__((aligned(8)));
#define CHECK(x, ...) do { checks++; if (!(x)) { if (failed++ < 12) { printf("FAIL %s:%d %s: ", __FILE__, __LINE__, #x); printf(__VA_ARGS__); printf("\n"); } } } while (0)

static void disk(void)
{
    memset(fs, 0, sizeof(fs));
    for (int i = 0; i < 8; i++) hand[i].f = -1;
    op = 0; mode = NONE;
}
static struct File *file(const char *n) { for (int i = 0; i < 8; i++) if (fs[i].used && !strcasecmp(fs[i].name, n)) return &fs[i]; return 0; }
static void make(int at, const char *n, const char *t, LONG prot, const char *comment)
{
    fs[at].used = 1; strcpy(fs[at].name, n); strcpy(fs[at].comment, comment); fs[at].prot = prot; fs[at].n = (LONG)strlen(t); memcpy(fs[at].b, t, strlen(t));
}
static int is(const struct File *f, const UBYTE *t, LONG n) { return f && f->n == n && !memcmp(f->b, t, (size_t)n); }
static int others(const char *n) { int k = 0; for (int i = 0; i < 8; i++) k += fs[i].used && strcasecmp(fs[i].name, n); return k; }

static const char w13[] = "c:SetPatch >NIL: ;patch system functions\nAddbuffers df0: 10\ncd c:\necho \"A500/A2000 Workbench disk\"\nBindDrivers\nresident CLI L:Shell-Seg SYSTEM pure add\nexecute s:StartupII\nLoadWB delay\nendcli >NIL:\n";
static const char w20[] = "C:SetPatch >NIL:\nFailAt 21\nMakeDir RAM:T RAM:Env\nIf EXISTS S:User-Startup\n  Execute S:User-Startup\nEndIf\nC:LoadWB\nEndCLI >NIL:\n";

static void text(void)
{
    static const char *const t[] = { w13, w20, "", "x", "Assign WORK: DH1:\nQuit", "a\r\nb\r\n", ".key dev/a\n.bra {\n.ket }\nMount {dev}\n", "\n\n", ";END of my own lines\n;BEGIN\necho ;BEGIN TRX64 shared folder\n" };
    for (unsigned i = 0; i < sizeof(t) / sizeof(*t); i++) {
        const LONG n = (LONG)strlen(t[i]), m = with_block(b, (const UBYTE *)t[i], n);
        LONG to = 0;
        CHECK(m == n + BLOCK_BYTES, "text %u", i);
        const LONG at = find_block(b, m, &to);
        CHECK(at == (i == 6 ? 25 : 0) && to - at == BLOCK_BYTES, "text %u at %d", i, at);
        CHECK(without_block(c, b, m) == n && !memcmp(c, t[i], (size_t)n), "text %u is not itself again", i);
        CHECK(without_block(c, (const UBYTE *)t[i], n) == NO_BLOCK, "text %u", i);
        CHECK(find_block(b, m - 20, &to) == BROKEN_BLOCK || i != 2, "text %u", i);
    }
    CHECK(with_block(b, (const UBYTE *)".key a", 6) < 0, "an open dot line");
    LONG to;
    static const char lost_end[] = "echo a\n" BLOCK_BEGIN "\necho b\n", lost_begin[] = "echo a\n" BLOCK_END "\n", two[] = BLOCK_BEGIN "\n" BLOCK_BEGIN "\n" BLOCK_END "\n", open_end[] = "echo a\n" BLOCK_BEGIN "\nx\n" BLOCK_END;
    CHECK(find_block((const UBYTE *)lost_end, sizeof(lost_end) - 1, &to) == BROKEN_BLOCK, "no END");
    CHECK(without_block(c, (const UBYTE *)lost_end, sizeof(lost_end) - 1) == BROKEN_BLOCK, "no END");
    CHECK(find_block((const UBYTE *)lost_begin, sizeof(lost_begin) - 1, &to) == BROKEN_BLOCK, "no BEGIN");
    CHECK(find_block((const UBYTE *)two, sizeof(two) - 1, &to) == BROKEN_BLOCK, "BEGIN twice");
    CHECK(without_block(c, (const UBYTE *)open_end, sizeof(open_end) - 1) == 7 && !memcmp(c, "echo a\n", 7), "END is the last line, without an end of line");
    CHECK(calls_user((const UBYTE *)w20, sizeof(w20) - 1) && !calls_user((const UBYTE *)w13, sizeof(w13) - 1), "who runs S:User-Startup");
    static const char off_line[] = "; Execute S:User-Startup\nLoadWB\n";
    CHECK(!calls_user((const UBYTE *)off_line, sizeof(off_line) - 1), "a comment runs nothing");
}

// one change of `name` from `from` to `to` (0: there is no such file; "": it is empty), every call going wrong in turn
static void change(struct Startup s, const char *name, const char *from, const UBYTE *to, LONG n)
{
    for (int m = ONCE; m <= POWER; m++) {
        int steps = 1 << 20;
        for (int k = 1; k <= steps; k++) {
            disk();
            if (from) make(3, name, from, 0x40, "mine");
            make(5, "SYS:S/another", "another", 0, "");
            int dark = 0;
            LONG err = 0;
            mode = m; bad_op = k;
            if (!setjmp(off)) err = startup_write(&env, s, to, n, c); else dark = 1;
            const int through = op < k;
            mode = NONE;
            for (int i = 0; i < 8; i++) hand[i].f = -1;
            const int gone = !n && s.name == user_name;
            struct File *f = file(name);
#define IS_OLD (from ? is(f, (const UBYTE *)from, (LONG)strlen(from)) && f->prot == 0x40 && !strcmp(f->comment, "mine") : !f)
#define IS_NEW (gone ? !f : is(f, to, n) && f->prot == (from ? 0x40 : 0) && !strcmp(f->comment, from ? "mine" : "") && !strcmp(f->name, name))
            if (!dark) CHECK((err == AT_OLD) == (from && !gone && !f && file(s.old)), "mode %d call %d: error %d, and the old name is there or not", m, k, err);
            if (!dark && err) {
                if (m == ON) {                                     // the disk takes nothing any more, the way back neither: heal it as after the power went
                    CHECK(startup_heal(&env, s, two) == HEALED, "mode %d call %d", m, k);
                    f = file(name);
                }
                CHECK(IS_OLD, "mode %d call %d: error %d and the file is another", m, k, err);
                if (m == ONCE || m == LIE) CHECK(others(name) == 1, "mode %d call %d: something is left", m, k);
            } else if (!dark) {
                CHECK(IS_NEW, "mode %d call %d: no error and not the new file", m, k);
            }
            CHECK(startup_heal(&env, s, two) == HEALED, "mode %d call %d", m, k);
            f = file(name);
            CHECK(IS_OLD || IS_NEW, "mode %d call %d: neither the old file nor the new one", m, k);
            CHECK(others(name) == 1 && file("SYS:S/another"), "mode %d call %d: something is left after the next start", m, k);
            if (through) { CHECK(!dark && !err && IS_NEW, "mode %d: nothing went wrong, and yet", m); break; }
        }
    }
}

// the power went between the two renames, the person wrote a startup file of their own, and then started Install or Remove
static void two_files(void)
{
    static const char own[] = "LoadWB\nEndCLI >NIL:\n", lost_end[] = "echo a\n" BLOCK_BEGIN "\necho b\n";
    static const struct { const char *now, *old; int block_now, block_old, how; } t[] = {
        { own, w13, 0, 0, TWO_FILES }, { own, w13, 0, 1, TWO_FILES }, { own, w13, 1, 0, TWO_FILES }, { "", w13, 0, 0, TWO_FILES }, { own, "", 0, 0, TWO_FILES }, { lost_end, "echo a\n", 0, 0, TWO_FILES },
        { w13, w13, 0, 0, HEALED }, { w13, w13, 1, 0, HEALED }, { w13, w13, 0, 1, HEALED }, { w13, w13, 1, 1, HEALED },
    };
    for (unsigned i = 0; i < sizeof(t) / sizeof(*t); i++) {
        for (int user = 0; user < 2; user++) {
            const struct Startup s = user ? THE_USER : THE_STARTUP;
            disk();
            make(0, s.name, t[i].now, 0x40, "new");
            make(1, s.old, t[i].old, 0x10, "old");
            for (int k = 0; k < 2; k++) {
                if (!(k ? t[i].block_old : t[i].block_now)) continue;
                const LONG n = with_block(b, fs[k].b, fs[k].n);
                memcpy(fs[k].b, b, (size_t)n);
                fs[k].n = n;
            }
            static struct File was[2];
            memcpy(was, fs, sizeof(was));
            CHECK(startup_heal(&env, s, two) == t[i].how, "two files %u", i);
            CHECK(!memcmp(&fs[0], &was[0], sizeof(was[0])), "two files %u: the file the system runs is another", i);
            CHECK(t[i].how == HEALED ? !file(s.old) : !memcmp(&fs[1], &was[1], sizeof(was[1])), "two files %u: the old one", i);
        }
    }
    disk();                                                         // too long to be compared: both stay
    make(0, STARTUP, "", 0, ""); make(1, STARTUP ".trx-old", "", 0, "");
    fs[0].n = fs[1].n = FILE_MAX + 10;
    CHECK(startup_heal(&env, THE_STARTUP, two) == TWO_FILES && file(STARTUP ".trx-old"), "two long files");
    disk();                                                         // the old name cannot be given back
    make(1, STARTUP ".trx-old", w13, 0, "");
    mode = ONCE; bad_op = 4;                                        // Lock of the new file, of the old one, of the startup file, Rename
    CHECK(startup_heal(&env, THE_STARTUP, two) == NOT_BACK && file(STARTUP ".trx-old"), "a rename that fails");
}
static void a_link(void)
{
    disk();
    make(0, STARTUP, w13, 0, "");
    strcpy(fs[0].leads_to, "MyStartup");
    CHECK(startup_refused(&env, THE_STARTUP, c) == IS_LINK, "a link, before the question");
    CHECK(startup_write(&env, THE_STARTUP, (const UBYTE *)"x", 1, c) == IS_LINK && is(file(STARTUP), (const UBYTE *)w13, sizeof(w13) - 1) && others(STARTUP) == 0, "a link");
    strcpy(fs[0].leads_to, "Startup-Sequence2");
    CHECK(startup_refused(&env, THE_STARTUP, c) == IS_LINK, "a longer name");
    strcpy(fs[0].leads_to, "STARTUP-sequence");
    CHECK(startup_refused(&env, THE_STARTUP, c) == 0, "the same name in another case");
}

int main(void)
{
    text();
    two_files();
    a_link();
    for (old_dos = 0; old_dos < 2; old_dos++) {
        LONG n = with_block(b, (const UBYTE *)w13, sizeof(w13) - 1);
        memcpy(a, b, (size_t)n);
        change(THE_STARTUP, "SYS:S/startup-sequence", w13, a, n);                                  // Install, and the file keeps its small letters
        change(THE_STARTUP, STARTUP, (const char *)a, (const UBYTE *)w13, sizeof(w13) - 1);         // Remove
        n = with_block(b, (const UBYTE *)"", 0);
        memset(a, 0, sizeof(a));
        memcpy(a, b, (size_t)n);
        change(THE_USER, USER, 0, a, n);                                                          // no User-Startup yet
        change(THE_USER, USER, (const char *)a, (const UBYTE *)"", 0);                              // and none again
        for (LONG p = 1; p <= 4; p += 3) {
            disk();
            make(0, STARTUP, w13, p, "");
            CHECK(startup_refused(&env, THE_STARTUP, c) == (p == 1 ? 222 : 223), "protected %d, before the question", p);
            CHECK(startup_write(&env, THE_STARTUP, a, n, c) == (p == 1 ? 222 : 223) && is(file(STARTUP), (const UBYTE *)w13, sizeof(w13) - 1), "protected %d", p);
        }
    }
    printf("test_startup: %d checks, %d failed\n", checks, failed);
    return failed != 0;
}
