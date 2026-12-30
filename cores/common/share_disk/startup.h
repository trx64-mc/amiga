// SPDX-License-Identifier: GPL-3.0-or-later
// T388: the lines of the shared folder's driver in a startup file, for the systems without Devs/DOSDrivers: put in, found, taken out. The file belongs to the person. It is never written in place:
// the new text goes into a file of its own, is read back and compared, and only then the two change names. Whatever fails before leaves the file as it was; the machine switched off between the
// two renames leaves it whole under its name with ".trx-old", and the next Install or Remove gives it its name back (startup_heal). A startup file the person made meanwhile is never taken for ours.
// Compiled by tests/share/test_startup.c too, on a file system in memory whose calls fail one after the other; so nothing here holds a pointer in a LONG.
#ifndef SHARE_STARTUP_H
#define SHARE_STARTUP_H

#define FILE_MAX 32768
#define STARTUP "SYS:S/Startup-Sequence"
#define USER    "SYS:S/User-Startup"
#define NEW_FILE "SYS:S/trxshare.new"
#define BLOCK_BEGIN ";BEGIN TRX64 shared folder"
#define BLOCK_END   ";END TRX64 shared folder"
// The form of Commodore's Installer. The question for the file keeps a startup file going when somebody deleted the driver by hand; the driver itself never answers with an error.
static const char block[] = BLOCK_BEGIN "\nIf EXISTS SYS:L/trxshare-handler\n  SYS:L/trxshare-handler\nEndIf\n" BLOCK_END "\n";
#define BLOCK_BYTES ((LONG)sizeof(block) - 1)
#define TEXT_MAX (FILE_MAX - BLOCK_BYTES - 2)                       // a longer startup file is not touched

struct Startup { const char *name, *old; };
static const char user_name[] = USER;
#define THE_STARTUP ((struct Startup){ STARTUP, STARTUP ".trx-old" })
#define THE_USER    ((struct Startup){ user_name, USER ".trx-old" })
enum { NO_BLOCK = -1, BROKEN_BLOCK = -2 };
enum { IS_LINK = -2, AT_OLD = -3 };                                  // startup_write, beside AmigaDOS's numbers: the name leads to another file; the file has its .trx-old name now
enum { HEALED, TWO_FILES, NOT_BACK };                               // startup_heal

static int is_letter(UBYTE c) { return (c | 0x20) >= 'a' && (c | 0x20) <= 'z'; }
static int word_at(const UBYTE *b, LONG at, LONG n, const char *w)  // in either case
{
    for (; *w; w++, at++) {
        if (at >= n || (b[at] != (UBYTE)*w && !(is_letter(b[at]) && (b[at] ^ (UBYTE)*w) == 0x20))) return 0;
    }
    return 1;
}
static LONG line_after(const UBYTE *b, LONG at, LONG n)
{
    while (at < n && b[at] != '\n') at++;
    return at < n ? at + 1 : n;
}
static LONG find_block(const UBYTE *b, LONG n, LONG *to)            // where the driver's lines begin; where they end in *to
{
    LONG from = NO_BLOCK;
    for (LONG at = 0, next; at < n; at = next) {
        next = line_after(b, at, n);
        if (word_at(b, at, n, BLOCK_BEGIN)) {
            if (from != NO_BLOCK) return BROKEN_BLOCK;
            from = at;
        } else if (word_at(b, at, n, BLOCK_END)) {
            if (from == NO_BLOCK) return BROKEN_BLOCK;
            *to = next;
            return from;
        }
    }
    return from == NO_BLOCK ? NO_BLOCK : BROKEN_BLOCK;
}
static inline int calls_user(const UBYTE *b, LONG n)                       // the startup sequence runs S:User-Startup, as those of 2.04 and later do
{
    for (LONG at = 0, next; at < n; at = next) {
        next = line_after(b, at, n);
        for (LONG i = at; i < next && b[i] != ';'; i++) {
            if (word_at(b, i, next, "User-Startup")) return 1;
        }
    }
    return 0;
}
static void put(UBYTE *to, const UBYTE *from, LONG n)
{
    while (n-- > 0) *to++ = *from++;
}
// The text with the driver's lines: at the top, where no Quit, EndCLI or If of the person's own keeps them from being run, but behind lines that begin with a dot (.key, .bra: Execute wants them first).
static inline LONG with_block(UBYTE *to, const UBYTE *b, LONG n)
{
    LONG at = 0;
    while (at < n && b[at] == '.') {
        const LONG next = line_after(b, at, n);
        if (b[next - 1] != '\n') return -1;                         // nothing but such lines, and the last one open: no file that does anything
        at = next;
    }
    put(to, b, at);
    put(to + at, (const UBYTE *)block, BLOCK_BYTES);
    put(to + at + BLOCK_BYTES, b + at, n - at);
    return n + BLOCK_BYTES;
}
static LONG without_block(UBYTE *to, const UBYTE *b, LONG n)        // the length; NO_BLOCK, BROKEN_BLOCK
{
    LONG end = 0;
    const LONG from = find_block(b, n, &end);
    if (from < 0) return from;
    put(to, b, from);
    put(to + from, b + end, n - end);
    return n - (end - from);
}

static LONG load(struct Env *e, const char *name, UBYTE *buf)      // the length, -1 when it cannot be read; a longer file: FILE_MAX
{
    LONG f = Open(name, MODE_OLD), n = -1;
    if (f) {
        n = Read(f, buf, FILE_MAX);
        Close(f);
    }
    return n;
}
static int same(volatile const UBYTE *a, const UBYTE *b, LONG n)
{
    while (n-- > 0) {
        if (*a++ != *b++) return 0;
    }
    return 1;
}
static int there(struct Env *e, const char *name)
{
    LONG l = Lock(name);
    if (l) UnLock(l);
    return l != 0;
}
// Writes `n` bytes and reads them back into `check`: 0 or the error. In 1.3 Close has no result, so that is read back everywhere.
static LONG save(struct Env *e, const char *name, const UBYTE *b, LONG n, UBYTE *check)
{
    const LONG f = Open(name, MODE_NEW);
    if (!f) return IoErr() ? IoErr() : -1;
    LONG err = Write(f, b, n) == n ? 0 : IoErr() ? IoErr() : -1;
    const LONG closed = Close(f);
    if (!err && !OLD_DOS && !closed) err = IoErr() ? IoErr() : -1;
    if (!err && (load(e, name, check) != n || !same(b, check, n))) err = -1;
    return err;
}

static LONG load_plain(struct Env *e, const char *name, UBYTE *buf)      // the text without the driver's lines, if it has them whole
{
    const LONG n = load(e, name, buf), m = n > 0 ? without_block(buf, buf, n) : NO_BLOCK;
    return m < 0 || n >= FILE_MAX ? n : m;
}
// What a change that broke off left behind. `two`: 2 * FILE_MAX bytes. TWO_FILES: both names are there with different texts, and both stay: the person has to say which one it is.
static int startup_heal(struct Env *e, struct Startup s, UBYTE *two)
{
    if (there(e, NEW_FILE)) DeleteFile(NEW_FILE);
    if (!there(e, s.old)) return HEALED;
    if (!there(e, s.name)) return Rename(s.old, s.name) ? HEALED : NOT_BACK;
    const LONG n = load_plain(e, s.name, two), old = load_plain(e, s.old, two + FILE_MAX);
    if (n < 0 || n >= FILE_MAX || n != old || !same(two, two + FILE_MAX, n)) return TWO_FILES;
    DeleteFile(s.old);
    return HEALED;
}
struct Fib { LONG key, type; char name[108]; LONG prot, entry, size, blocks, date[3]; char comment[80], rest[36]; };      // struct FileInfoBlock; at an address / 4
static LONG refused(const struct Fib *fib, struct Startup s)        // a file that is not changed: IS_LINK, or AmigaDOS's number for one that is protected against deleting or writing; else 0
{
    const char *want = s.name + 6;                                  // behind SYS:S/
    LONG n = 0;
    while (want[n]) n++;
    if (fib->name[n] || !word_at((const UBYTE *)fib->name, 0, n, want)) return IS_LINK;
    return fib->prot & 1 ? 222 : fib->prot & 4 ? 223 : 0;
}
static inline LONG startup_refused(struct Env *e, struct Startup s, UBYTE *room)       // the same before the person is asked
{
    const LONG l = Lock(s.name), why = l && Examine(l, room) ? refused((struct Fib *)room, s) : 0;
    if (l) UnLock(l);
    return why;
}
// `n` bytes become the startup file, with its protection bits and its comment; a User-Startup that would be empty goes. 0 or the error; an error: the file is as it was, but with
// AT_OLD, where it is whole under s.old.
static LONG startup_write(struct Env *e, struct Startup s, const UBYTE *b, LONG n, UBYTE *check)
{
    struct Fib *fib = (struct Fib *)check;
    char name[116], comment[80];
    LONG err = 0, had = 0, prot = 0;
    const LONG l = Lock(s.name);
    if (l) {
        had = Examine(l, fib);
        if (!had) err = IoErr() ? IoErr() : -1;
        UnLock(l);
        if (!had) return err;
        err = refused(fib, s);
        if (err) return err;
        prot = fib->prot;
        put((UBYTE *)comment, (UBYTE *)fib->comment, sizeof(comment));
        comment[sizeof(comment) - 1] = 0;
        put((UBYTE *)name, (const UBYTE *)"SYS:S/", 6);             // it keeps its own upper and lower case
        put((UBYTE *)name + 6, (UBYTE *)fib->name, sizeof(fib->name));
        name[sizeof(name) - 1] = 0;
    } else if (IoErr() != 205) {                                    // anything but "object not found": somebody has it
        return IoErr() ? IoErr() : -1;
    }
    if (n || s.name != user_name) {
        err = save(e, NEW_FILE, b, n, check);
        if (!err && had && prot && !SetProtection(NEW_FILE, prot)) err = IoErr() ? IoErr() : -1;
        if (!err && had && comment[0] && !SetComment(NEW_FILE, comment)) err = IoErr() ? IoErr() : -1;
        if (!err && had && !Rename(s.name, s.old)) err = IoErr() ? IoErr() : -1;
        if (!err && !Rename(NEW_FILE, had ? name : s.name)) {
            err = IoErr() ? IoErr() : -1;
            if (had && !Rename(s.old, name)) err = AT_OLD;
        }
        if (err) {
            DeleteFile(NEW_FILE);
        } else if (had) {
            DeleteFile(s.old);                                      // a failure leaves a file too many, and the next start of this program takes it away
        }
    } else if (had && !DeleteFile(s.name)) {
        err = IoErr() ? IoErr() : -1;
    }
    return err;
}
#endif
