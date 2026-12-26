// SPDX-License-Identifier: GPL-3.0-or-later
// T362: "Install" and "Remove" (-DREMOVE) of the driver disk, started by a double click or from a shell. They use nothing of the system disk but C:Mount.
// Install puts three files on SYS: and mounts the volume at once; Remove deletes exactly those. A SHARE of somebody else (MiSTer's own driver) is kept beside, as SYS:L/SHARE.old,
// and comes back with Remove. The mount entry is written last and deleted first, and a copy that breaks off takes back what it wrote: no entry is left without its handler.
#include "amiga.h"

#define HANDLER "SYS:L/trxshare-handler"
#define ENTRY   "SYS:Devs/DOSDrivers/SHARE"
#define ICON    "SYS:Devs/DOSDrivers/SHARE.info"
#define OLD_ENTRY "SYS:L/SHARE.old"
#define OLD_ICON  "SYS:L/SHARE.info.old"
#define FILE_MAX 32768
#define ERROR_OBJECT_NOT_FOUND 205

static LONG say(struct Env *e, const char *text, const char *gadgets, ULONG a, ULONG b)
{
    struct { ULONG size, flags; const char *title, *text, *gadgets; } es;
    ULONG args[2], idcmp = 0;
    es.size = 20;
    es.flags = 0;
    es.title = "Shared folder";
    es.text = text;
    es.gadgets = gadgets;
    args[0] = a;
    args[1] = b;
    return (LONG)LVO(e->intui, 588, 0, 0, 0, 0, 0, &es, &idcmp, args);
}

static LONG load(struct Env *e, const char *name, UBYTE *buf)      // the length, -1 when it cannot be read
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
static int ours(struct Env *e, UBYTE *buf)                         // the mount entry is ours when it names our handler
{
    LONG n = load(e, ENTRY, buf);
    for (LONG i = 0; i + 16 <= n; i++) {
        if (same(buf + i, (const UBYTE *)"trxshare-handler", 16)) return 1;
    }
    return 0;
}

#ifndef REMOVE
static int copy(struct Env *e, const char *from, const char *to, UBYTE *buf)     // 0, -1: said why not, -1 with the file half there; 1: the file was there already; 2: it was written and read back
{
    LONG n = load(e, from, buf), err = IoErr();
    if (n <= 0 || n >= FILE_MAX) {
        say(e, "This disk cannot be read:\n%s (error %ld).\n\nThe shared folder is not installed.", "OK", (ULONG)from, (ULONG)err);
        return 0;
    }
    if (load(e, to, buf + FILE_MAX) == n && same(buf, buf + FILE_MAX, n)) {
        return 1;                                                  // it is there already
    }
    LONG f = Open(to, MODE_NEW);
    err = IoErr();
    if (f) {
        LONG w = Write(f, buf, n);
        err = IoErr();
        if (!Close(f)) w = -1;
        if (w == n && load(e, to, buf + FILE_MAX) == n && same(buf, buf + FILE_MAX, n)) {
            return 2;
        }
    }
    say(e, "This file could not be written:\n%s (error %ld).\n\nIs the system disk full or write protected?\nThe shared folder is not installed.", "OK", (ULONG)to, (ULONG)err);
    return f ? -1 : 0;
}

static void take_back(struct Env *e, int renamed)
{
    DeleteFile(ENTRY);
    DeleteFile(ICON);
    if (renamed) {
        Rename(OLD_ENTRY, ENTRY);
        if (there(e, OLD_ICON)) Rename(OLD_ICON, ICON);
    }
    DeleteFile(HANDLER);
}

static void run(struct Env *e, UBYTE *buf)
{
    if (LIB_VERSION(e->dos) < 38 || !there(e, "SYS:Devs/DOSDrivers")) {
        say(e, "This system disk has no drawer Devs/DOSDrivers.\nThe shared folder needs Workbench 2.1 or later.\n\nNothing was changed.", "OK", 0, 0);
        return;
    }
    int other = there(e, ENTRY) && !ours(e, buf);
    if (other && there(e, OLD_ENTRY)) {
        say(e, "Devs/DOSDrivers/SHARE belongs to another driver, and\nL/SHARE.old is there already. Please move one of\nthem away first.\n\nNothing was changed.", "OK", 0, 0);
        return;
    }
    if (!say(e, "This installs the driver of the shared folder.\nThree files are written on the system disk:\n\n"
                "    " HANDLER "\n    " ENTRY "\n    " ICON "\n\n%s"
                "The program Remove on this disk deletes them again.\n"
                "A copy of your hard disk image first is a good idea.", "Install|Cancel",
             (ULONG)(other ? "Another driver has a SHARE there. It is kept as\nSYS:L/SHARE.old, and Remove brings it back.\n\n" : ""), 0)) {
        return;
    }
    LONG dl = LockDosList(5);                                      // LDF_DEVICES | LDF_READ
    int mounted = FindDosEntry(dl, "SHARE", 4) != 0;
    UnLockDosList(5);
    const int fresh = copy(e, "Files/trxshare-handler", HANDLER, buf);
    if (fresh <= 0) {
        if (fresh && other) DeleteFile(HANDLER);                   // the entry is the other driver's
        else if (fresh) take_back(e, 0);
        return;
    }
    if (other) {
        if (!Rename(ENTRY, OLD_ENTRY)) {
            LONG err = IoErr();
            DeleteFile(HANDLER);
            say(e, "The other SHARE could not be kept (error %ld).\nThe shared folder is not installed.", "OK", (ULONG)err, 0);
            return;
        }
        Rename(ICON, OLD_ICON);
    }
    if (copy(e, "Files/SHARE.info", ICON, buf) <= 0 || copy(e, "Files/SHARE", ENTRY, buf) <= 0) {
        take_back(e, other);
        return;
    }
    if (mounted && (other || fresh == 2)) {
        say(e, "Installed.\n\nAn older driver is still running.\nPlease reset the Amiga.", "OK", 0, 0);
        return;
    }
    LONG rc = 0;
    if (!mounted) {
        rc = (LONG)System("C:Mount >NIL: " ENTRY);
    }
    int core = same(WINDOW, (const UBYTE *)WINDOW_NAME, 8), folder = core && WINDOW[9], ok = 0;
    for (int i = 0; folder && !ok && i < 10; i++) {                // the driver looks for the folder every half second
        ok = there(e, "Shared:");
        if (!ok) Delay(25);
    }
    if (rc) {
        say(e, "The files are installed, but C:Mount failed (%ld).\nPlease reset the Amiga and look for the volume\nShared.", "OK", (ULONG)rc, 0);
    } else if (ok) {
        say(e, "It works. The shared folder is the volume Shared\non the Workbench. It is there after every start.", "OK", 0, 0);
    } else if (folder) {
        say(e, "Installed, but the shared folder does not answer.\nIs its stick or network drive there? Look at\n\"Shared folder\" in the menu (F5).", "OK", 0, 0);
    } else if (core) {
        say(e, "Installed. No shared folder is chosen yet: pick one\nin the menu, F5, \"Shared folder\". The volume Shared\nthen comes by itself.", "OK", 0, 0);
    } else {
        say(e, "Installed. This machine has no shared folder, so\nthe driver does nothing.", "OK", 0, 0);
    }
}
#else
static int drop(struct Env *e, const char *name)
{
    if (DeleteFile(name)) return 1;
    LONG err = IoErr();
    if (err == ERROR_OBJECT_NOT_FOUND) return 1;
    say(e, "%s\ncould not be deleted (error %ld).", "OK", (ULONG)name, (ULONG)err);
    return 0;
}
static int back(struct Env *e, const char *from, const char *to)
{
    if (Rename(from, to)) return 1;
    LONG err = IoErr();
    say(e, "%s\ncould not be put back (error %ld).", "OK", (ULONG)from, (ULONG)err);
    return 0;
}
static void run(struct Env *e, UBYTE *buf)
{
    int entry = ours(e, buf);
    if (!entry && !there(e, HANDLER) && (there(e, ENTRY) || !there(e, OLD_ENTRY))) {
        say(e, "The driver of the shared folder is not installed\non this system disk. Nothing was changed.", "OK", 0, 0);
        return;
    }
    if (!say(e, "This deletes the driver of the shared folder from\nthe system disk:\n\n    " HANDLER "\n    " ENTRY "\n    " ICON, "Remove|Cancel", 0, 0)) {
        return;
    }
    // Each step looks at what is there, not at what the steps before it did: started again after a failure, it goes on where it stopped. The handler goes last, so there is something to start again for.
    int ok = !entry || drop(e, ENTRY);
    if (ok && !there(e, ENTRY)) {
        ok = drop(e, ICON) && (!there(e, OLD_ENTRY) || back(e, OLD_ENTRY, ENTRY));
    }
    if (ok && there(e, OLD_ICON) && there(e, ENTRY) && !there(e, ICON)) ok = back(e, OLD_ICON, ICON);
    if (ok) ok = drop(e, HANDLER);
    if (ok) {
        say(e, "Removed. The volume Shared is gone after\nthe next reset.", "OK", 0, 0);
    } else {
        say(e, "Not all of it could be removed.\nPlease start Remove again.", "OK", 0, 0);
    }
}
#endif

__attribute__((section(".entry"))) int entry(void)
{
    char *me = FindTask();                                          // struct Process: pr_MsgPort +92, pr_CLI +172, pr_WindowPtr +184
    struct Message *wb = 0;
    if (!*(LONG *)(me + 172)) {
        WaitPort((struct MsgPort *)(me + 92));
        wb = GetMsg((struct MsgPort *)(me + 92));
    }
    struct Env env, *e = &env;
    e->dos = OpenLibrary("dos.library", 37);
    e->intui = OpenLibrary("intuition.library", 37);
    if (e->dos && e->intui) {
        LONG old = 0;
        if (wb) {                                                   // struct WBStartup: sm_ArgList +36, its first entry's lock: the drawer of this program
            old = CurrentDir(**(LONG **)((char *)wb + 36));
        }
        LONG win = *(LONG *)(me + 184);
        *(LONG *)(me + 184) = -1;                                   // no system requester: a missing volume is an answer here
        UBYTE *buf = AllocMem(2 * FILE_MAX);
        if (buf) {
            run(e, buf);
            FreeMem(buf, 2 * FILE_MAX);
        } else {
            say(e, "Not enough memory. Please close some programs.", "OK", 0, 0);
        }
        *(LONG *)(me + 184) = win;
        if (wb) CurrentDir(old);
    }
    if (!e->dos && (e->intui = OpenLibrary("intuition.library", 0)) != 0) {     // Kickstart 1.x has no EasyRequest
        struct { UBYTE front, back, mode, pad; UWORD left, top; void *font; const char *text; void *next; } line, ok;
        line.front = ok.front = 0;
        line.back = ok.back = 1;
        line.mode = ok.mode = 0;
        line.left = 16;
        line.top = 12;
        ok.left = 6;
        ok.top = 3;
        line.font = ok.font = line.next = ok.next = 0;
        line.text = "The shared folder needs Workbench 2.1 or later.";
        ok.text = "OK";
        LVO(e->intui, 348, 0, 0, 540, 60, 0, &line, 0, &ok);        // AutoRequest
    }
    if (e->intui) CloseLibrary(e->intui);
    if (e->dos) CloseLibrary(e->dos);
    if (wb) {
        Forbid();                                                   // the Workbench unloads this program when it has the answer
        ReplyMsg(wb);
    }
    return 0;
}
