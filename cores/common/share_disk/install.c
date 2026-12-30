// SPDX-License-Identifier: GPL-3.0-or-later
// T362, T388: "Install" and "Remove" (-DREMOVE) of the driver disk, started by a double click or from a shell, on Kickstart 1.3 and later. Both ways put the handler into SYS:L; how SHARE: gets
// into the system at every start is the system's own way:
//   Devs/DOSDrivers is there (Workbench 2.1 and later)   the mount entry SHARE and its icon go into it. C:Mount mounts it now, the system's startup does at every start. A SHARE of somebody else
//                                                        (MiSTer's own driver) is kept beside, as SYS:L/SHARE.old, and comes back with Remove
//   it is not (Workbench 1.3 and 2.0)                    five marked lines in a startup file start the handler as a command, which mounts itself (startup.h, doslist.h): in S:User-Startup where the
//                                                        startup sequence runs that, otherwise in S:Startup-Sequence. C:Mount and the person's mountlist are not used
// The entry or the lines are written last and taken out first, and a copy that breaks off takes back what it wrote: nothing is left that has no handler.
#include "amiga.h"
#ifndef REMOVE
#include "doslist.h"
#endif
#include "startup.h"

#define DRAWER  "SYS:Devs/DOSDrivers"
#define ENTRY   "SYS:Devs/DOSDrivers/SHARE"
#define ICON    "SYS:Devs/DOSDrivers/SHARE.info"
#define OLD_ENTRY "SYS:L/SHARE.old"
#define OLD_ICON  "SYS:L/SHARE.info.old"
#define ERROR_OBJECT_NOT_FOUND 205

// Kickstart 1.x has no EasyRequest: the same text in an AutoRequest, line by line
static LONG say_old(struct Env *e, const char *text, const char *gadgets, const ULONG *args)
{
    struct IntuiText { UBYTE front, back, mode, pad; UWORD left, top; const void *font; const char *text; struct IntuiText *next; } t[20];
    struct { const char *name; UWORD size; UBYTE style, flags; } topaz;
    static const UWORD putch[] = { 0x16C0, 0x4E75 };                // move.b d0,(a3)+   rts
    char body[800], gadget[2][10], *p = body;
    int lines = 0, longest = 0, g = 0, at = 0;
    RawDoFmt(text, args, putch, body);
    topaz.name = "topaz.font";
    topaz.size = 8;
    topaz.style = topaz.flags = 0;
    for (int i = 0; i < 20; i++) {
        t[i].front = t[i].mode = t[i].pad = 0;
        t[i].back = 1;
        t[i].left = 16;
        t[i].top = (UWORD)(8 + 9 * i);
        t[i].font = &topaz;
        t[i].next = 0;
    }
    for (;;) {                                                      // 18 lines at most, the last two are the gadgets'
        char *line = p;
        while (*p && *p != '\n') p++;
        const int end = !*p;
        *p = 0;
        t[lines].text = line;
        if (lines) t[lines - 1].next = &t[lines];
        if (p - line > longest) longest = (int)(p - line);
        lines++;
        if (end || lines == 18) break;
        p++;
    }
    for (; *gadgets; gadgets++) {                                   // "yes|no", or "no" alone
        if (*gadgets == '|') {
            gadget[g++][at] = 0;
            at = 0;
        } else {
            gadget[g][at++] = *gadgets;
        }
    }
    gadget[g][at] = 0;
    for (int i = 0; i <= g; i++) {
        t[18 + i].left = 6;
        t[18 + i].top = 3;
        t[18 + i].text = gadget[i];
    }
    return (LONG)LVO(e->intui, 348, 0, 0, longest * 8 + 48, 9 * lines + 44, 0, t, g ? &t[18] : 0, &t[18 + g]);       // AutoRequest
}

static LONG say(struct Env *e, const char *text, const char *gadgets, ULONG a, ULONG b)
{
    struct { ULONG size, flags; const char *title, *text, *gadgets; } es;
    ULONG args[2], idcmp = 0;
    args[0] = a;
    args[1] = b;
    if (LIB_VERSION(e->intui) < 36) return say_old(e, text, gadgets, args);
    es.size = 20;
    es.flags = 0;
    es.title = "Shared folder";
    es.text = text;
    es.gadgets = gadgets;
    return (LONG)LVO(e->intui, 588, 0, 0, 0, 0, 0, &es, &idcmp, args);
}

static int names_us(const UBYTE *b, LONG n)
{
    for (LONG i = 0; i + 16 <= n; i++) {
        if (same(b + i, (const UBYTE *)"trxshare-handler", 16)) return 1;
    }
    return 0;
}
static int ours(struct Env *e, UBYTE *buf)                         // the mount entry is ours when it names our handler
{
    return names_us(buf, load(e, ENTRY, buf));
}
static const char *file_name(struct Startup s)
{
    return s.name;
}
static void say_broken(struct Env *e, struct Startup s)
{
    say(e, "The driver's lines in\n%s\nare not whole: the line \";BEGIN TRX64 shared folder\"\nor \";END TRX64 shared folder\" is missing. Please take\nthem out with an editor (Ed), then start this again.\n\n"
           "Nothing was changed.", "OK", (ULONG)file_name(s), 0);
}
static int said(struct Env *e, struct Startup s, LONG err, const char *unchanged)      // the two errors of startup.h that are not AmigaDOS's
{
    if (err == IS_LINK) {
        say(e, "%s\nis a link to another file, and this program does not\nchange such a file. Please put the file itself in its\nplace, then start this again.%s", "OK", (ULONG)file_name(s), (ULONG)unchanged);
    } else if (err == AT_OLD) {
        say(e, "The change of\n%s\nbroke off, and the file could not get its name back.\nIt is whole, with another name:\n%s\n\n"
               "Please start this again, or rename it by hand,\nbefore you reset the Amiga.", "OK", (ULONG)file_name(s), (ULONG)s.old);
    }
    return err == IS_LINK || err == AT_OLD;
}
static int healed_one(struct Env *e, struct Startup s, UBYTE *buf)
{
    const int how = startup_heal(e, s, buf);
    const LONG err = IoErr();
    if (how == TWO_FILES) {
        say(e, "There are two startup files, and they differ:\n%s\n%s\nThe second is your file from before a change that\nbroke off. Please look at both, give the right one the\n"
               "first name and delete the other. Then start this again.\n\nNothing was changed.", "OK", (ULONG)file_name(s), (ULONG)s.old);
    } else if (how == NOT_BACK) {
        say(e, "Your startup file has the name\n%s\nsince a change that broke off, and could not get its\nown name back (error %ld). Please rename it by hand,\nwithout \".trx-old\", then start this again.", "OK", (ULONG)s.old, (ULONG)err);
    }
    return how == HEALED;
}
static int healed(struct Env *e, UBYTE *buf)                        // before anything else is written. 0: said why not
{
    return healed_one(e, THE_STARTUP, buf) && healed_one(e, THE_USER, buf);
}
// The driver's lines out of a startup file. 1: they are not there (any more), 0: said why not
static int take_out(struct Env *e, struct Startup s, UBYTE *buf)
{
    const LONG n = load(e, s.name, buf), m = without_block(buf + FILE_MAX, buf, n);
    if (m == NO_BLOCK) return 1;
    LONG err = m < 0 || n >= FILE_MAX ? -1 : startup_write(e, s, buf + FILE_MAX, m, buf + 2 * FILE_MAX);
    if (err && !said(e, s, err, "")) {
        say(e, "The driver's lines could not be taken out of\n%s (error %ld).\nThe file is as it was.", "OK", (ULONG)file_name(s), (ULONG)err);
    }
    return !err;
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
        if (!Close(f) && !OLD_DOS) w = -1;                          // no result in 1.3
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

enum { NOT_MOUNTED, OUR_DRIVER, ANOTHER_DRIVER };
static int mounted_now(struct Env *e)                               // whose SHARE: is in the system
{
    int who = NOT_MOUNTED;
    const ULONG l = list_lock(e, LDF_READ | LDF_DEVICES, 1);
    const struct DeviceNode *d = (struct DeviceNode *)list_find(e, l, "SHARE", LDF_DEVICES);
    if (d) {
        const UBYTE *h = d->handler ? BADDR(d->handler) : 0;
        who = h && names_us(h + 1, h[0]) ? OUR_DRIVER : ANOTHER_DRIVER;
    }
    list_unlock(e, LDF_READ | LDF_DEVICES);
    return who;
}

static void say_older(struct Env *e)
{
    say(e, "Installed.\n\nAn older driver is still running.\nPlease reset the Amiga.", "OK", 0, 0);
}
static void finish(struct Env *e, const char *trouble, ULONG a)     // the files are there and SHARE: was mounted, or `trouble`
{
    int core = same(WINDOW, (const UBYTE *)WINDOW_NAME, 8), folder = core && WINDOW[9], ok = 0;
    for (int i = 0; folder && !ok && i < 10; i++) {                // the driver looks for the folder every half second
        ok = there(e, "Shared:");
        if (!ok) Delay(25);
    }
    if (trouble) {
        say(e, trouble, "OK", a, 0);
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

static void run_drawer(struct Env *e, UBYTE *buf)                   // Workbench 2.1 and later
{
    if (!there(e, "C:Mount")) {
        say(e, "This system has no C:Mount, which starts the drivers in\nDevs/DOSDrivers. Please copy it from your Workbench disk\ninto the drawer C, then start Install again.\n\nNothing was changed.", "OK", 0, 0);
        return;
    }
    int other = there(e, ENTRY) && !ours(e, buf);
    if (other && there(e, OLD_ENTRY)) {
        say(e, "Devs/DOSDrivers/SHARE belongs to another driver, and\nL/SHARE.old is there already. Please move one of\nthem away first.\n\nNothing was changed.", "OK", 0, 0);
        return;
    }
    if (!healed(e, buf)) return;                                    // lines of an older system may have to go below
    if (!say(e, "This installs the driver of the shared folder.\nThree files are written on the system disk:\n\n"
                "    " HANDLER "\n    " ENTRY "\n    " ICON "\n\n%s"
                "The program Remove on this disk deletes them again.\n"
                "A copy of your hard disk image first is a good idea.", "Install|Cancel",
             (ULONG)(other ? "Another driver has a SHARE there. It is kept as\nSYS:L/SHARE.old, and Remove brings it back.\n\n" : ""), 0)) {
        return;
    }
    const int mounted = mounted_now(e) != NOT_MOUNTED;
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
    take_out(e, THE_STARTUP, buf);                                 // the system was an older one when the driver came: the entry takes the place of the lines
    take_out(e, THE_USER, buf);
    if (mounted && (other || fresh == 2)) {
        say_older(e);
        return;
    }
    const LONG rc = mounted ? 0 : (LONG)System("C:Mount >NIL: " ENTRY);
    finish(e, rc ? "The files are installed, but C:Mount failed (%ld).\nPlease reset the Amiga and look for the volume\nShared." : 0, (ULONG)rc);
}

static void run_startup(struct Env *e, UBYTE *buf)                  // Workbench 1.3 and 2.0
{
    struct InfoData *d = (struct InfoData *)buf;                    // at an address / 4
    LONG l = Lock("SYS:");
    const int known = l && Info(l, d);
    if (l) UnLock(l);
    const LONG blocks = d->blocks, room = d->blocks - d->used, state = d->state;
    if (known && blocks < 4000) {                                   // 1758 of a floppy disk, 3516 of one of high density; Create blank HDF begins at 10 MB
        say(e, "This Amiga was started from a floppy disk. The driver\nof the shared folder needs a hard disk with Workbench:\nput the hard disk image into HD0, reset the Amiga\nwithout a disk in DF0:, "
               "then start Install again.\n\nNothing was changed.", "OK", 0, 0);
        return;
    }
    if (known && state == 80) {
        say(e, "The system disk is write protected.\n\nNothing was changed.", "OK", 0, 0);
        return;
    }
    if (known && state == 81) {
        say(e, "The Amiga is still checking the system disk\n(validating). Please wait until the hard disk is\nquiet, then start Install again.\n\nNothing was changed.", "OK", 0, 0);
        return;
    }
    if (OLD_DOS && !(there(e, "C:If") && there(e, "C:EndIf"))) {   // part of the shell from 2.0 on
        say(e, "This system has no C:If and C:EndIf, which the startup\nfile needs. Please copy them from your Workbench disk\ninto the drawer C, then start Install again.\n\nNothing was changed.", "OK", 0, 0);
        return;
    }
    if (mounted_now(e) == ANOTHER_DRIVER) {
        say(e, "Another driver has the name SHARE: in this system.\nPlease take it out of your startup file and reset the\nAmiga, then start Install again.\n\nNothing was changed.", "OK", 0, 0);
        return;
    }
    if (!healed(e, buf)) return;
    struct Startup s = THE_STARTUP;
    LONG n = load(e, STARTUP, buf), to;
    if (n < 0) {
        say(e, "The file\n%s\ncannot be read (error %ld). Is this a system disk?\n\nNothing was changed.", "OK", (ULONG)STARTUP, (ULONG)IoErr());
        return;
    }
    LONG at = find_block(buf, n, &to);
    if (at == NO_BLOCK && calls_user(buf, n)) {
        s = THE_USER;
        n = there(e, s.name) ? load(e, s.name, buf) : 0;
        at = n < 0 ? NO_BLOCK : find_block(buf, n, &to);
    }
    if (at == BROKEN_BLOCK) {
        say_broken(e, s);
        return;
    }
    UBYTE *plain = buf + FILE_MAX, *text = buf + 2 * FILE_MAX;       // copy() uses the first two parts, `text` stays
    if (at >= 0 && to - at == BLOCK_BYTES && same(buf + at, (const UBYTE *)block, BLOCK_BYTES)) {
        to = 0;                                                     // the lines are there, wherever the person put them
    } else if (n >= 0 && n < TEXT_MAX) {
        LONG m = n;
        if (at >= 0) {                                              // lines of another version, or changed: new ones
            m = without_block(plain, buf, n);
            put(buf, plain, m);
        }
        to = with_block(text, buf, m);
    } else {
        to = -1;
    }
    if (to < 0) {
        say(e, "The file\n%s\ncannot be read, or it is too long to be changed\nby a program.\n\nNothing was changed.", "OK", (ULONG)file_name(s), 0);
        return;
    }
    const LONG no = to ? startup_refused(e, s, plain) : 0;
    if (said(e, s, no, "\n\nNothing was changed.")) return;
    if (no) {
        say(e, "%s\nis protected against changes. If you want the shared\nfolder, take the protection away (Protect), then\nstart Install again.\n\nNothing was changed.", "OK", (ULONG)file_name(s), 0);
        return;
    }
    const int had = there(e, HANDLER);
    const LONG need = 28 + (to >> 8);                               // blocks of 512 bytes (or more): the driver, the new startup file while the old one is still there, and what a drawer may take
    if (known && room < need) {
        say(e, "There is too little room on the system disk: %ld KB\nmust be free. Please delete something, then start\nInstall again.\n\nNothing was changed.", "OK", (ULONG)(need / 2), 0);
        return;
    }
    if (!say(e, "This installs the driver of the shared folder on the\nsystem disk. It writes a file, and five lines at the\ntop of a startup file:\n\n    " HANDLER "\n    %s\n\n"
                "The program Remove on this disk takes both out again.\nA copy of your hard disk image first is a good idea.", "Install|Cancel", (ULONG)file_name(s), 0)) {
        return;
    }
    const int mounted = mounted_now(e) != NOT_MOUNTED;
    const int fresh = copy(e, "Files/trxshare-handler", HANDLER, buf);
    if (fresh <= 0) {
        if (fresh) DeleteFile(HANDLER);
        return;
    }
    if (to) {
        const LONG err = startup_write(e, s, text, to, buf);
        if (err) {
            if (!had) DeleteFile(HANDLER);
            if (said(e, s, err, "")) return;
            say(e, "%s\ncould not be changed (error %ld).\nIs the system disk full or write protected?\nThe file is as it was, and the shared folder is not\ninstalled.", "OK", (ULONG)file_name(s), (ULONG)err);
            return;
        }
    }
    if (mounted && fresh == 2) {
        say_older(e);
        return;
    }
    finish(e, mount_share(e) ? 0 : "The files are installed, but the driver did not start.\nPlease reset the Amiga and look for the volume\nShared.", 0);
}

static void run(struct Env *e, UBYTE *buf)
{
    if (!OLD_DOS && there(e, DRAWER)) {
        run_drawer(e, buf);
    } else {
        run_startup(e, buf);
    }
}
#else
static LONG block_in(struct Env *e, struct Startup s, UBYTE *buf)  // the driver's lines are in it: their place, or NO_BLOCK, BROKEN_BLOCK
{
    LONG to;
    return find_block(buf, load(e, s.name, buf), &to);
}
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
    if (!healed(e, buf)) return;
    const int drawer = there(e, DRAWER), entry = drawer && ours(e, buf);
    const LONG in_startup = block_in(e, THE_STARTUP, buf), in_user = block_in(e, THE_USER, buf);
    if (in_startup == BROKEN_BLOCK || in_user == BROKEN_BLOCK) {
        say_broken(e, in_startup == BROKEN_BLOCK ? THE_STARTUP : THE_USER);
        return;
    }
    if (!entry && in_startup < 0 && in_user < 0 && !there(e, HANDLER) && (there(e, ENTRY) || !there(e, OLD_ENTRY))) {
        say(e, "The driver of the shared folder is not installed\non this system disk. Nothing was changed.", "OK", 0, 0);
        return;
    }
    if (!say(e, "This takes the driver of the shared folder out of\nthe system disk:\n\n    " HANDLER "\n%s%s", "Remove|Cancel",
             (ULONG)(entry ? "    " ENTRY "\n    " ICON "\n" : ""),
             (ULONG)(in_startup < 0 ? in_user < 0 ? "" : "    its five lines in " USER "\n"
                                    : in_user < 0 ? "    its five lines in " STARTUP "\n" : "    its lines in " STARTUP "\n    and in " USER "\n"))) {
        return;
    }
    // Each step looks at what is there, not at what the steps before it did: started again after a failure, it goes on where it stopped. The handler goes last, so there is something to start again for.
    int ok = !entry || drop(e, ENTRY);
    if (drawer) {
        if (ok && !there(e, ENTRY)) {
            ok = drop(e, ICON) && (!there(e, OLD_ENTRY) || back(e, OLD_ENTRY, ENTRY));
        }
        if (ok && there(e, OLD_ICON) && there(e, ENTRY) && !there(e, ICON)) ok = back(e, OLD_ICON, ICON);
    }
    if (ok) ok = take_out(e, THE_STARTUP, buf) && take_out(e, THE_USER, buf);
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
    e->dos = OpenLibrary("dos.library", 34);
    e->intui = OpenLibrary("intuition.library", 0);
    if (e->dos && e->intui) {
        LONG old = 0;
        if (wb) {                                                   // struct WBStartup: sm_ArgList +36, its first entry's lock: the drawer of this program
            old = CurrentDir(**(LONG **)((char *)wb + 36));
        }
        LONG win = *(LONG *)(me + 184);
        *(LONG *)(me + 184) = -1;                                   // no system requester: a missing volume is an answer here
        UBYTE *buf = AllocMem(3 * FILE_MAX);
        if (buf) {
            run(e, buf);
            FreeMem(buf, 3 * FILE_MAX);
        } else {
            say(e, "Not enough memory. Please close some programs.", "OK", 0, 0);
        }
        *(LONG *)(me + 184) = win;
        if (wb) CurrentDir(old);
    } else if (e->intui) {
        say(e, "The shared folder needs Kickstart 1.3 and\nWorkbench 1.3, or later ones.\n\nNothing was changed.", "OK", 0, 0);
    }
    if (e->intui) CloseLibrary(e->intui);
    if (e->dos) CloseLibrary(e->dos);
    if (wb) {
        Forbid();                                                   // the Workbench unloads this program when it has the answer
        ReplyMsg(wb);
    }
    return 0;
}
