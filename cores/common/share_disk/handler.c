// SPDX-License-Identifier: GPL-3.0-or-later
// T362: L:trxshare-handler, the shared folder of the TRX64 Amiga cores. The file holds this program and, behind it, MiSTer's file system driver, unchanged (vendor/misterfs, NOTICE there).
// MiSTer's driver writes to the window at $DD4000 and waits for the answer for ever; in a machine without that window (another emulator, a real Amiga) the first question to the
// volume would hang the system. So this program runs first and only reads: "TRXSHARE" at $DD4400 is written there by the core's application, and the byte behind the version is 1
// while a folder is set. Without the name it is an empty drive for good. With the name and no folder it looks again every two seconds. With a folder MiSTer's driver takes over: it
// adds the volume Shared: and never returns. Nothing here waits for the core.
#include "amiga.h"

#define LOOK_S 2
enum { ACTION_DISK_INFO = 25, ACTION_INFO = 26, ACTION_IS_FILESYSTEM = 1027, ERROR_NO_DISK = 226, ERROR_ACTION_NOT_KNOWN = 209, ID_NO_DISK_PRESENT = -1, ID_VALIDATED = 82 };
enum { TR_ADDREQUEST = 9, IND_WRITEEVENT = 11, IECLASS_DISKINSERTED = 0x10 };

extern const LONG mister_driver[];                             // its BCPL segment: the length in longs, then the entry; the program that packs the file puts it behind this one

static int here(void)                                          // 0 another machine, 1 this one without a folder, 2 with one
{
    const char *name = WINDOW_NAME;
    for (int i = 0; i < 8; i++) {
        if (WINDOW[i] != (UBYTE)name[i]) return 0;
    }
    return WINDOW[9] == 1 ? 2 : 1;
}
static void answer(struct DosPacket *p, struct MsgPort *mine, LONG r1, LONG r2)
{
    struct MsgPort *to = p->port;
    p->res1 = r1;
    p->res2 = r2;
    p->port = mine;
    PutMsg(to, p->link);
}
static void empty_drive(struct DosPacket *p, struct MsgPort *mine)
{
    if (p->type == ACTION_IS_FILESYSTEM) {
        answer(p, mine, -1, 0);
    } else if (p->type == ACTION_DISK_INFO) {
        struct InfoData *i = BADDR(p->arg[0]);
        i->errors = i->unit = i->blocks = i->used = i->volume = i->inuse = 0;
        i->state = ID_VALIDATED;
        i->bpb = 512;
        i->type = ID_NO_DISK_PRESENT;
        answer(p, mine, -1, 0);
    } else {
        answer(p, mine, 0, ERROR_NO_DISK);
    }
}

// A process of its own, started when the volume comes: it may wait for the list of dos.library, which a handler must not. The Workbench looks for new volumes when a disk is put in: tell
// it so. And MiSTer: becomes another name of the volume for programs written for MiSTer (AmigaVision asks for it), when nothing has that name: an assign that is resolved at its first use.
static void helper(void)
{
    struct Env env, *e = &env;
    struct MsgPort *port = CreateMsgPort();
    struct IORequest *r = port ? CreateIORequest(port, sizeof(*r)) : 0;
    struct { void *next; UBYTE cls, rest[17]; } ev;
    e->dos = OpenLibrary("dos.library", 37);
    if (e->dos) {
        LONG l = LockDosList(29);                              // LDF_READ | LDF_DEVICES | LDF_VOLUMES | LDF_ASSIGNS
        LONG taken = FindDosEntry(l, "MiSTer", 28);
        UnLockDosList(29);
        if (!taken) AssignLate("MiSTer", "Shared:");
    }
    if (r && !OpenDevice("input.device", 0, r)) {
        for (unsigned i = 0; i < sizeof(ev); i++) ((UBYTE *)&ev)[i] = 0;
        ev.cls = IECLASS_DISKINSERTED;
        r->cmd = IND_WRITEEVENT;
        r->data = &ev;
        r->len = 22;                                           // struct InputEvent
        DoIO(r);
        CloseDevice(r);
    }
}
static void start_helper(void)
{
    struct Env env, *e = &env;
    ULONG tags[11];
    e->dos = OpenLibrary("dos.library", 37);
    if (!e->dos) return;
    tags[0] = 0x800003EB; tags[1] = (ULONG)helper;             // NP_Entry
    tags[2] = 0x800003F3; tags[3] = 4096;                      // NP_StackSize
    tags[4] = 0x800003F4; tags[5] = (ULONG)"trxshare";         // NP_Name
    tags[6] = 0x800003F5; tags[7] = 4;                         // NP_Priority: below the handler's 5, above the shell's
    tags[8] = 0x800003F7; tags[9] = (ULONG)-1;                 // NP_WindowPtr: no requester
    tags[10] = 0;
    CreateNewProc(tags);
}

static void take_over(LONG name, struct DeviceNode *node) __attribute__((noreturn));
static void take_over(LONG name, struct DeviceNode *node)
{
    struct { struct Message m; struct DosPacket p; } __attribute__((aligned(4))) *s = AllocMem(sizeof(*s));
    struct MsgPort *port = CreateMsgPort();                    // where MiSTer's driver answers its start: nobody reads it
    s->m.node.name = (char *)&s->p;
    s->p.link = &s->m;
    s->p.port = port;
    s->p.arg[0] = name;
    s->p.arg[1] = 0;
    s->p.arg[2] = BPTR(node);
    start_helper();                                            // it has the lower priority: it runs when the volume is there
    register LONG d1 __asm__("d1") = BPTR(&s->p);
    register const LONG *a0 __asm__("a0") = mister_driver + 1;
    __asm__ volatile("lea 0f(%%pc),%%a6\n jmp (%%a0)\n0:" : : "r"(d1), "r"(a0) : "memory");
    __builtin_unreachable();
}

__attribute__((section(".entry"))) void entry(void)
{
    struct { UBYTE x[92]; struct MsgPort port; } __attribute__((packed)) *me = FindTask();     // struct Process: pr_MsgPort behind the task
    WaitPort(&me->port);
    struct DosPacket *start = (struct DosPacket *)GetMsg(&me->port)->node.name;
    LONG name = start->arg[0];
    struct DeviceNode *node = BADDR(start->arg[2]);
    struct MsgPort *mine = CreateMsgPort(), *tport = CreateMsgPort();
    struct IORequest *t = tport ? CreateIORequest(tport, sizeof(*t)) : 0;
    if (!mine || !t) {
        answer(start, &me->port, 0, 103);                       // ERROR_NO_FREE_STORE
        return;
    }
    node->task = mine;                                          // one process for all, now and later
    answer(start, mine, -1, 0);
    int look = here() != 0 && !OpenDevice("timer.device", 1, t);     // UNIT_VBLANK
    int asked = 0;
    for (;;) {
        for (struct Message *m; (m = GetMsg(mine)) != 0;) {
            empty_drive((struct DosPacket *)m->node.name, mine);
        }
        if (here() == 2) {
            if (asked) {
                AbortIO(t);
                WaitIO(t);
            }
            for (struct Message *m; (m = GetMsg(mine)) != 0;) {
                empty_drive((struct DosPacket *)m->node.name, mine);
            }
            take_over(name, node);
        }
        if (look && !asked) {
            t->cmd = TR_ADDREQUEST;
            t->a = LOOK_S;
            t->len = 0;
            SendIO(t);
            asked = 1;
        }
        Wait(1u << mine->sigbit | (look ? 1u << tport->sigbit : 0));
        if (asked && GetMsg(tport)) {
            asked = 0;
        }
    }
}
