// SPDX-License-Identifier: GPL-3.0-or-later
// T362: L:trxshare-handler, the file system of the shared folder of the TRX64 Amiga cores. The requests and the way they pass the window are MiSTer's (vendor/misterfs: MiSTerFileSystem.c by
// Alexey Melnikov after Niklas Ekstrom's a314 driver, and messages.h); this is that driver written again for a volume that comes and goes:
//   another machine    without the name "TRXSHARE" at $DD4400 nothing is ever written to the window and no request is made: SHARE: is an empty drive for good
//   no folder chosen   SHARE: is an empty drive, there is no volume and no icon; MiSTer: exists, and the application answers for it from its own memory (AmigaVision writes the crop table there)
//   a folder chosen    the volume Shared: is in the list of the system, and the Workbench hears of a disk that was put in; without a folder again it hears of a disk that was taken out
// MiSTer: is an assign to the root of SHARE:, made when nothing has that name yet; a program written for MiSTer finds it with and without a folder.
// Kickstart 1.3 and later. Where the calls of 2.0 are missing, amiga.h and doslist.h have the way of 1.3.
// The same file is a command too (T388): started from a shell or a startup file it puts SHARE: into the system's list and starts itself as its handler. That is how the systems without
// Devs/DOSDrivers get it (install.c). It always ends with return code 0: a startup file must not stop because of it.
#include "doslist.h"

enum { ACTION_CURRENT_VOLUME = 7, ACTION_LOCATE_OBJECT = 8, ACTION_FREE_LOCK = 15, ACTION_DELETE_OBJECT = 16, ACTION_RENAME_OBJECT = 17, ACTION_COPY_DIR = 19, ACTION_SET_PROTECT = 21,
       ACTION_CREATE_DIR = 22, ACTION_EXAMINE_OBJECT = 23, ACTION_EXAMINE_NEXT = 24, ACTION_DISK_INFO = 25, ACTION_INFO = 26, ACTION_FLUSH = 27, ACTION_SET_COMMENT = 28, ACTION_PARENT = 29, ACTION_INHIBIT = 31,
       ACTION_SET_DATE = 34, ACTION_SAME_LOCK = 40, ACTION_READ = 82, ACTION_WRITE = 87, ACTION_FINDUPDATE = 1004, ACTION_FINDINPUT = 1005, ACTION_FINDOUTPUT = 1006, ACTION_END = 1007,
       ACTION_SEEK = 1008, ACTION_IS_FILESYSTEM = 1027, ACTION_EXAMINE_FH = 1034,
       ACTION_TRX_STARTED = 0x54525831 };                       // no packet of AmigaDOS: tells the application that nobody holds a file or a lock of the time before; one that does not know it answers with an error
enum { ERROR_NO_FREE_STORE = 103, ERROR_OBJECT_NOT_FOUND = 205, ERROR_ACTION_NOT_KNOWN = 209, ERROR_NO_DISK = 226 };
enum { SHARED_LOCK = -2, ID_NO_DISK_PRESENT = -1, ID_WRITE_PROTECTED = 80, ID_VALIDATED = 82, ID_FFS_DISK = 0x444F5301, ID_OFS_DISK = 0x444F5300 };
enum { TR_ADDREQUEST = 9, UNIT_MICROHZ = 0, IND_WRITEEVENT = 11, IECLASS_DISKREMOVED = 0x0F, IECLASS_DISKINSERTED = 0x10 };
#define BLOCK 4096                                             // the data part of the window
#define LOOK_US 500000                                         // how often the folder's number is read,
#define RETRY_US 20000                                         // and how soon again when somebody else holds the list of the volumes

struct Handler {
    struct Env env;                                            // dos.library, for doslist.h
    int old;                                                   // Kickstart 1.3
    struct MsgPort *mine;
    struct IORequest *tick, *nap, *input;                      // the next look; the wait for an answer; the messages to the Workbench
    struct Volume *volume;
    int shown;                                                 // the folder's number whose volume is in the list, 0: none is
    int alias;                                                 // MiSTer: was looked for
    int told;                                                  // `input` was sent at least once
    struct { void *next; UBYTE cls, sub; UWORD code, qual; ULONG addr, secs, micro; } __attribute__((packed)) event;       // struct InputEvent
};

static int folder(void)                                        // -1 another machine, 0 no folder, else the folder's number
{
    const char *name = WINDOW_NAME;
    for (int i = 0; i < 8; i++) {
        if (WINDOW[i] != (UBYTE)name[i]) return -1;
    }
    return WINDOW[9];
}

static void answer(struct Handler *e, struct DosPacket *p, LONG r1, LONG r2)
{
    struct MsgPort *to = p->port;
    p->res1 = r1;
    p->res2 = r2;
    p->port = e->mine;
    PutMsg(to, p->link);
}

static void copy(void *to, const void *from, ULONG n)
{
    UBYTE *d = to;
    const UBYTE *s = from;
    if (!(((ULONG)d | (ULONG)s) & 1)) {
        ULONG *dl = (ULONG *)d;
        const ULONG *sl = (const ULONG *)s;
        for (; n >= 16; n -= 16) {
            *dl++ = *sl++; *dl++ = *sl++; *dl++ = *sl++; *dl++ = *sl++;
        }
        d = (UBYTE *)dl;
        s = (const UBYTE *)sl;
    }
    while (n--) *d++ = *s++;
}

// ---- one request ------------------------------------------------------------------------------------------------------------------------------------------------
#define REQ(at) (*(volatile LONG *)(WINDOW_REQ + (at)))

// The request of `len` bytes is in the window: ring the bell and wait for the answer. 0 or the error. Most answers are there in less than a millisecond; a slow medium must not hold the
// processor for the programs of a lower priority, so after a short look the wait is the timer's.
static LONG ask(struct Handler *e, LONG type, LONG len)
{
    REQ(0) = len;
    REQ(4) = type;
    __asm__ volatile("" : : : "memory");
    volatile UWORD *f = WINDOW_FLAG;
    f[1] = 0xA55A;
    UWORD n = f[0] + 1;
    n = (UWORD)((n + 77) << 8 | (n & 0xFF));
    f[0] = n;
    for (int i = 0; f[1] != n; i++) {
        if (i >= 500) {
            e->nap->cmd = TR_ADDREQUEST;
            e->nap->a = 0;
            e->nap->len = 2000;
            DoIO(e->nap);
        }
    }
    __asm__ volatile("" : : : "memory");
    if (REQ(4)) return 0;
    return REQ(8) ? REQ(8) : ERROR_OBJECT_NOT_FOUND;
}

static LONG key_of(LONG lock)
{
    return lock ? ((struct FileLock *)BADDR(lock))->key : 0;   // no lock and key 0 are the root
}
static LONG name_at(LONG at, LONG bstr)                         // a name goes into the request; the length of the request with it
{
    const UBYTE *s = BADDR(bstr);
    copy(WINDOW_REQ + at, s, *s + 1u);
    return at + 1 + *s;
}
static struct FileLock *new_lock(struct Handler *e, LONG key, LONG access)
{
    struct FileLock *l = AllocMem(sizeof(*l));
    if (l) {
        l->key = key;
        l->access = access;
        l->task = e->mine;
        l->volume = BPTR(e->volume);
    }
    return l;
}
static LONG lock_result(struct Handler *e, LONG access, LONG *err)      // the key of the answer as a lock
{
    const LONG key = REQ(12);
    struct FileLock *l = new_lock(e, key, access);
    if (!l) {
        REQ(8) = key;
        ask(e, ACTION_FREE_LOCK, 12);
        *err = ERROR_NO_FREE_STORE;
    }
    return BPTR(l);
}
static void fill_fib(LONG bptr)                                 // struct FileInfoBlock from the answer to an examine
{
    LONG *f = BADDR(bptr);
    const UBYTE *name = WINDOW_REQ + 40;
    f[0] = REQ(12);                                             // fib_DiskKey
    f[1] = f[30] = REQ(16);                                     // fib_DirEntryType, fib_EntryType
    copy(f + 2, name, *name + 1u);                              // fib_FileName
    ((UBYTE *)(f + 2))[*name + 1] = 0;
    f[29] = REQ(24);                                            // fib_Protection
    f[31] = REQ(20);                                            // fib_Size
    f[32] = (LONG)(((ULONG)REQ(20) + 511) >> 9);                // fib_NumBlocks
    f[33] = REQ(28);                                            // fib_Date
    f[34] = REQ(32);
    f[35] = REQ(36);
    f[36] = 0;                                                  // fib_Comment
}

static LONG transfer(struct Handler *e, struct DosPacket *p, LONG *err)     // ACTION_READ, ACTION_WRITE
{
    UBYTE *mem = (UBYTE *)p->arg[1];
    LONG left = p->arg[2], done = 0;
    while (left > 0) {
        const LONG n = left > BLOCK ? BLOCK : left;
        if (p->type == ACTION_WRITE) copy(WINDOW_DATA, mem, n);
        REQ(8) = p->arg[0];
        REQ(12) = (LONG)WINDOW_DATA;
        REQ(16) = n;
        *err = ask(e, p->type, 20);
        if (*err) return -1;
        const LONG got = REQ(12);
        *err = REQ(8);                                          // the medium failed: success with an error, which MiSTer's own driver does not look at
        if (p->type == ACTION_READ) copy(mem, WINDOW_DATA, got);
        mem += got;
        done += got;
        left -= got;
        if (*err) return -1;
        if (got < n) break;
    }
    return done;
}

static void packet(struct Handler *e, struct DosPacket *p)
{
    LONG *a = p->arg, r1 = 0, err = 0, len;
    switch (p->type) {
    case ACTION_IS_FILESYSTEM: case ACTION_FLUSH: case ACTION_INHIBIT:
    case ACTION_SET_PROTECT: case ACTION_SET_COMMENT: case ACTION_SET_DATE:        // answered, not kept
        r1 = -1;
        break;
    case ACTION_CURRENT_VOLUME:
        r1 = e->shown ? BPTR(e->volume) : 0;
        break;
    case ACTION_DISK_INFO: case ACTION_INFO: {
        LONG *i = BADDR(a[p->type == ACTION_INFO]);
        for (int k = 0; k < 9; k++) i[k] = 0;
        struct InfoData *id = (struct InfoData *)i;
        id->state = ID_VALIDATED;
        id->bpb = 512;
        id->type = ID_NO_DISK_PRESENT;
        r1 = -1;
        if (e->shown || p->type == ACTION_INFO) {
            REQ(8) = REQ(12) = REQ(16) = REQ(24) = 0;
            if (!ask(e, p->type, 20)) {
                id->blocks = REQ(12);
                id->used = REQ(16);
                if (REQ(24)) id->state = ID_WRITE_PROTECTED;    // an application that does not say it leaves the 0
            }
            id->type = e->old ? ID_OFS_DISK : ID_FFS_DISK;      // the Workbench of 1.x knows the one, and what looks at it later wants the other
            id->volume = BPTR(e->volume);
            id->inuse = -1;
        }
        break;
    }
    case ACTION_LOCATE_OBJECT:
        REQ(8) = key_of(a[0]);
        REQ(12) = a[2];
        len = name_at(16, a[1]);
        err = ask(e, p->type, len);
        if (!err) r1 = lock_result(e, a[2], &err);
        break;
    case ACTION_FREE_LOCK:
        if (a[0]) {
            REQ(8) = key_of(a[0]);
            ask(e, p->type, 12);
            FreeMem(BADDR(a[0]), sizeof(struct FileLock));
        }
        r1 = -1;
        break;
    case ACTION_COPY_DIR: case ACTION_PARENT:
        if (!a[0]) break;                                       // the root: its copy and its parent are "no lock"
        REQ(8) = key_of(a[0]);
        err = ask(e, p->type, 12);
        if (!err && (REQ(12) || p->type == ACTION_COPY_DIR)) r1 = lock_result(e, SHARED_LOCK, &err);
        break;
    case ACTION_EXAMINE_OBJECT: case ACTION_EXAMINE_NEXT:
        REQ(8) = key_of(a[0]);
        REQ(12) = p->type == ACTION_EXAMINE_NEXT ? *(LONG *)BADDR(a[1]) : 0;
        err = ask(e, p->type, 16);
        goto examined;
    case ACTION_EXAMINE_FH:
        REQ(8) = a[0];
        err = ask(e, p->type, 12);
    examined:
        if (!err) {
            fill_fib(a[1]);
            r1 = -1;
        }
        break;
    case ACTION_FINDUPDATE: case ACTION_FINDINPUT: case ACTION_FINDOUTPUT:
        REQ(8) = key_of(a[1]);
        len = name_at(12, a[2]);
        err = ask(e, p->type, len);
        if (!err) {
            LONG *fh = BADDR(a[0]);                             // struct FileHandle: fh_Port 0 (no console), fh_Type our port, fh_Arg1 what comes back with every call
            fh[1] = 0;
            fh[2] = (LONG)e->mine;
            fh[9] = REQ(12);
            r1 = -1;
        }
        break;
    case ACTION_READ: case ACTION_WRITE:
        r1 = transfer(e, p, &err);
        break;
    case ACTION_SEEK:
        REQ(8) = a[0];
        REQ(12) = a[1];
        REQ(16) = a[2];
        err = ask(e, p->type, 20);
        r1 = err ? -1 : REQ(12);
        break;
    case ACTION_END:
        REQ(8) = a[0];
        err = ask(e, p->type, 12);
        if (!err) err = REQ(8);
        r1 = err ? 0 : -1;
        break;
    case ACTION_DELETE_OBJECT: case ACTION_CREATE_DIR:
        REQ(8) = key_of(a[0]);
        len = name_at(12, a[1]);
        err = ask(e, p->type, len);
        if (!err) r1 = p->type == ACTION_CREATE_DIR ? lock_result(e, SHARED_LOCK, &err) : -1;
        break;
    case ACTION_RENAME_OBJECT: {
        const UBYTE *from = BADDR(a[1]), *to = BADDR(a[3]);
        REQ(8) = key_of(a[0]);
        REQ(12) = key_of(a[2]);
        WINDOW_REQ[16] = *from;
        WINDOW_REQ[17] = *to;
        copy(WINDOW_REQ + 18, from + 1, *from);
        copy(WINDOW_REQ + 18 + *from, to + 1, *to);
        err = ask(e, p->type, 18 + *from + *to);
        r1 = err ? 0 : -1;
        break;
    }
    case ACTION_SAME_LOCK:
        REQ(8) = key_of(a[0]);
        REQ(12) = key_of(a[1]);
        r1 = ask(e, p->type, 16) ? 0 : -1;
        err = REQ(8);                                           // not an error here: LOCK_SAME_VOLUME or LOCK_DIFFERENT
        break;
    default:
        err = ERROR_ACTION_NOT_KNOWN;
        break;
    }
    answer(e, p, r1, err);
}

static int asks_nobody(LONG type)                                // the packets every drive gets, one without a disk too: an error here is a requester on the Workbench
{
    return type == ACTION_IS_FILESYSTEM || type == ACTION_FLUSH || type == ACTION_INHIBIT || type == ACTION_CURRENT_VOLUME || type == ACTION_DISK_INFO;
}

// ---- the volume --------------------------------------------------------------------------------------------------------------------------------------------------
static void tell_workbench(struct Handler *e, UBYTE cls)        // as trackdisk's disk change does: the Workbench looks at every drive then
{
    if (!e->input) return;
    if (e->told) WaitIO(e->input);
    for (unsigned i = 0; i < sizeof(e->event); i++) ((UBYTE *)&e->event)[i] = 0;
    e->event.cls = cls;
    e->input->cmd = IND_WRITEEVENT;
    e->input->data = &e->event;
    e->input->len = sizeof(e->event);
    SendIO(e->input);
    e->told = 1;
}

static void date_now(struct Env *e, struct Volume *v)
{
    DateStamp(&v->days);
}

// The list of the system follows the folder. False when somebody else has the list: a file system must not wait for it, because who has it may be waiting for the file system.
static int follow(struct Handler *e)
{
    const ULONG all = LDF_WRITE | LDF_DEVICES | LDF_VOLUMES | LDF_ASSIGNS;
    int want = folder();
    if (want < 0) want = 0;
    if (want == e->shown && e->alias) return 1;
    const ULONG l = list_lock(&e->env, all, 0);
    if (!l) return 0;
    UBYTE cls = 0;
    if (!e->alias) {
        e->alias = 1;
        if (!list_find(&e->env, l, "MiSTer", LDF_DEVICES | LDF_VOLUMES | LDF_ASSIGNS)) {
            struct FileLock *root = new_lock(e, 0, SHARED_LOCK);
            struct Volume *n = root ? list_make(&e->env, "MiSTer", DLT_DIRECTORY) : 0;
            if (n) {
                n->task = e->mine;
                n->lock = BPTR(root);
                list_add(&e->env, n, "MiSTer");
            }
        }
    }
    if (e->shown && want != e->shown) {                         // another folder: the disk goes now and comes with the next look
        list_rem(&e->env, e->volume);
        e->shown = 0;
        cls = IECLASS_DISKREMOVED;
    } else if (want && !e->shown) {
        date_now(&e->env, e->volume);
        if (list_add(&e->env, e->volume, "Shared")) {           // refused while an assign or a device has the name: asked again with every look
            e->shown = want;
            cls = IECLASS_DISKINSERTED;
        }
    }
    list_unlock(&e->env, all);
    if (cls) tell_workbench(e, cls);
    return 1;
}
static LONG command(void)                                        // started from a shell or a startup file
{
    struct Env env, *e = &env;
    if (folder() < 0) return 0;                                  // another machine: nothing is loaded, nothing is in the list
    e->dos = OpenLibrary("dos.library", 34);
    if (e->dos) {
        mount_share(e);
        CloseLibrary(e->dos);
    }
    return 0;
}

__attribute__((section(".entry"))) LONG entry(void)
{
    struct { UBYTE x[92]; struct MsgPort port; } __attribute__((packed)) *me = FindTask();     // struct Process: pr_MsgPort behind the task
    if (*(LONG *)((char *)me + 172)) return command();          // pr_CLI: AmigaDOS starts a handler without one
    struct Handler h, *e = &h;
    for (unsigned i = 0; i < sizeof(h); i++) ((UBYTE *)e)[i] = 0;
    WaitPort(&me->port);
    struct DosPacket *start = (struct DosPacket *)GetMsg(&me->port)->node.name;
    struct DeviceNode *node = BADDR(start->arg[2]);
    struct MsgPort *tport = make_port(), *nport = make_port(), *iport = make_port();
    e->mine = make_port();
    e->env.dos = OpenLibrary("dos.library", 34);
    if (tport && nport && iport) {
        e->tick = make_request(tport);
        e->nap = make_request(nport);
        e->input = make_request(iport);
    }
    if (e->env.dos) {
        e->old = LIB_VERSION(e->env.dos) < 36;
        e->volume = list_make(&e->env, "Shared", DLT_VOLUME);
    }
    if (!e->mine || !e->tick || !e->nap || !e->input || !e->volume) {
        e->mine = &me->port;
        answer(e, start, 0, ERROR_NO_FREE_STORE);
        return 0;
    }
    e->volume->task = e->mine;
    e->volume->disk_type = e->old ? ID_OFS_DISK : ID_FFS_DISK;
    node->task = e->mine;                                       // one process for all, now and later
    const int here = folder() >= 0 && !OpenDevice("timer.device", UNIT_MICROHZ, e->tick) && !OpenDevice("timer.device", UNIT_MICROHZ, e->nap);
    if (here && OpenDevice("input.device", 0, e->input)) e->input = 0;
    if (here) ask(e, ACTION_TRX_STARTED, 8);
    answer(e, start, -1, 0);
    int asked = 0;
    for (;;) {
        for (struct Message *m; (m = GetMsg(e->mine)) != 0;) {
            struct DosPacket *p = (struct DosPacket *)m->node.name;
            if (here || asks_nobody(p->type)) {
                packet(e, p);
            } else {
                answer(e, p, 0, ERROR_NO_DISK);
            }
        }
        if (here) {
            const int free = follow(e);
            if (!asked) {
                e->tick->cmd = TR_ADDREQUEST;
                e->tick->a = 0;
                e->tick->len = free ? LOOK_US : RETRY_US;
                SendIO(e->tick);
                asked = 1;
            }
        }
        Wait(1u << e->mine->sigbit | 1u << tport->sigbit);
        if (asked && GetMsg(tport)) asked = 0;
    }
}
