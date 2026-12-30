// SPDX-License-Identifier: GPL-3.0-or-later
// T362, T388: the little of AmigaOS (exec, dos, intuition; Kickstart 1.3 and later, what is newer is marked) that the programs of the driver disk use: the structures as offsets are defined by the published includes, the calls
// by register. For m68k-linux-gnu-gcc -m68000 -mpcrel -ffreestanding: one position independent section, no data that is written, no startup code of a library.
#ifndef SHARE_AMIGA_H
#define SHARE_AMIGA_H
typedef unsigned char UBYTE; typedef unsigned short UWORD; typedef unsigned int ULONG; typedef int LONG;

struct Node { struct Node *succ, *pred; UBYTE type; signed char pri; char *name; } __attribute__((packed));
struct List { struct Node *head, *tail, *tailpred; UBYTE type, pad; } __attribute__((packed));
struct MsgPort { struct Node node; UBYTE flags, sigbit; void *task; struct List list; } __attribute__((packed));
struct Message { struct Node node; struct MsgPort *reply; UWORD len; } __attribute__((packed));
struct IORequest { struct Message msg; void *dev, *unit; UWORD cmd; UBYTE flags; signed char err; ULONG a, len; void *data; ULONG off; } __attribute__((packed));    // struct IOStdReq; a and len are a timerequest's seconds and microseconds
struct DosPacket { struct Message *link; struct MsgPort *port; LONG type, res1, res2, arg[7]; };
struct DeviceNode { LONG next, type; struct MsgPort *task; LONG lock, handler, stack, pri, startup, seg, gv, name; };
struct Volume { LONG next, type; struct MsgPort *task; LONG lock, days, minutes, ticks, locks, disk_type, unused, name; };              // struct DosList, a volume's or an assign's
struct FileLock { LONG link, key, access; struct MsgPort *task; LONG volume; };
struct InfoData { LONG errors, unit, state, blocks, used, bpb, type, volume, inuse; };

#define BPTR(p) ((LONG)((ULONG)(p) >> 2))
#define BADDR(b) ((void *)((ULONG)(b) << 2))
#define SysBase (*(void *volatile *)4)
#define LIB_VERSION(b) (*(UWORD *)((char *)(b) + 20))
#define MEMF 0x10001                     // MEMF_PUBLIC | MEMF_CLEAR

// a call: the library in a6 for its time (a6 can be the compiler's frame pointer), every register an argument can be in, the result in d0
#define LVO(base, off, D0, D1, D2, D3, A0, A1, A2, A3) ({ \
    ULONG t0_ = (ULONG)(D0), t1_ = (ULONG)(D1), t2_ = (ULONG)(D2), t3_ = (ULONG)(D3), t4_ = (ULONG)(A0), t5_ = (ULONG)(A1), t6_ = (ULONG)(A2), t7_ = (ULONG)(A3); void *b_ = (base); \
    register ULONG d0_ __asm__("d0") = t0_; register ULONG d1_ __asm__("d1") = t1_; register ULONG d2_ __asm__("d2") = t2_; register ULONG d3_ __asm__("d3") = t3_; \
    register ULONG a0_ __asm__("a0") = t4_; register ULONG a1_ __asm__("a1") = t5_; register ULONG a2_ __asm__("a2") = t6_; register ULONG a3_ __asm__("a3") = t7_; \
    __asm__ volatile("exg %[l],%%a6\n jsr %c[o](%%a6)\n exg %[l],%%a6" : "+r"(d0_), "+r"(d1_), "+r"(a0_), "+r"(a1_), [l] "+a"(b_) \
                     : "r"(d2_), "r"(d3_), "r"(a2_), "r"(a3_), [o] "i"(-(off)) : "cc", "memory"); \
    d0_; })
// exec
#define Forbid()              LVO(SysBase, 132, 0, 0, 0, 0, 0, 0, 0, 0)
#define Permit()              LVO(SysBase, 138, 0, 0, 0, 0, 0, 0, 0, 0)
#define AllocSignal()         ((signed char)LVO(SysBase, 330, -1, 0, 0, 0, 0, 0, 0, 0))
#define RawDoFmt(f, a, p, b)  LVO(SysBase, 522, 0, 0, 0, 0, f, a, p, b)
#define AllocMem(n)           ((void *)LVO(SysBase, 198, n, MEMF, 0, 0, 0, 0, 0, 0))
#define FreeMem(p, n)         LVO(SysBase, 210, n, 0, 0, 0, 0, p, 0, 0)
#define FindTask()            ((void *)LVO(SysBase, 294, 0, 0, 0, 0, 0, 0, 0, 0))
#define Wait(sigs)            LVO(SysBase, 318, sigs, 0, 0, 0, 0, 0, 0, 0)
#define PutMsg(port, m)       LVO(SysBase, 366, 0, 0, 0, 0, port, m, 0, 0)
#define GetMsg(port)          ((struct Message *)LVO(SysBase, 372, 0, 0, 0, 0, port, 0, 0, 0))
#define ReplyMsg(m)           LVO(SysBase, 378, 0, 0, 0, 0, 0, m, 0, 0)
#define WaitPort(port)        LVO(SysBase, 384, 0, 0, 0, 0, port, 0, 0, 0)
#define CloseLibrary(b)       LVO(SysBase, 414, 0, 0, 0, 0, 0, b, 0, 0)
#define OpenDevice(n, u, r)   LVO(SysBase, 444, u, 0, 0, 0, n, r, 0, 0)
#define CloseDevice(r)        LVO(SysBase, 450, 0, 0, 0, 0, 0, r, 0, 0)
#define DoIO(r)               LVO(SysBase, 456, 0, 0, 0, 0, 0, r, 0, 0)
#define SendIO(r)             LVO(SysBase, 462, 0, 0, 0, 0, 0, r, 0, 0)
#define WaitIO(r)             LVO(SysBase, 474, 0, 0, 0, 0, 0, r, 0, 0)
#define AbortIO(r)            LVO(SysBase, 480, 0, 0, 0, 0, 0, r, 0, 0)
#define OpenLibrary(n, v)     ((void *)LVO(SysBase, 552, v, 0, 0, 0, 0, n, 0, 0))
// CreateMsgPort and CreateIORequest are not in Kickstart 1.3
static inline struct MsgPort *make_port(void)
{
    struct MsgPort *p = AllocMem(sizeof(*p));
    const signed char s = p ? AllocSignal() : -1;
    if (s < 0) return 0;                       // only at the start of a handler that then ends: the few bytes are not worth a line
    p->node.type = 4;                          // NT_MSGPORT
    p->sigbit = (UBYTE)s;
    p->task = FindTask();
    p->list.head = (struct Node *)&p->list.tail;
    p->list.tailpred = (struct Node *)&p->list.head;
    return p;
}
static inline struct IORequest *make_request(struct MsgPort *reply)
{
    struct IORequest *r = AllocMem(sizeof(*r));
    if (!r) return 0;
    r->msg.node.type = 7;                      // NT_REPLYMSG: not in use
    r->msg.reply = reply;
    r->msg.len = sizeof(*r);
    return r;
}
// dos and intuition, through the program's Env
struct Env { void *dos, *intui; };
#define OLD_DOS (LIB_VERSION(e->dos) < 36)      // Kickstart 1.3 (34)
#define MODE_OLD 1005
#define MODE_NEW 1006
#define Open(n, m)      LVO(e->dos, 30, 0, n, m, 0, 0, 0, 0, 0)
#define Close(f)        LVO(e->dos, 36, 0, f, 0, 0, 0, 0, 0, 0)
#define Read(f, b, n)   ((LONG)LVO(e->dos, 42, 0, f, b, n, 0, 0, 0, 0))
#define Write(f, b, n)  ((LONG)LVO(e->dos, 48, 0, f, b, n, 0, 0, 0, 0))
#define DeleteFile(n)   LVO(e->dos, 72, 0, n, 0, 0, 0, 0, 0, 0)
#define Rename(a, b)    LVO(e->dos, 78, 0, a, b, 0, 0, 0, 0, 0)
#define Lock(n)         LVO(e->dos, 84, 0, n, -2, 0, 0, 0, 0, 0)
#define UnLock(l)       LVO(e->dos, 90, 0, l, 0, 0, 0, 0, 0, 0)
#define Examine(l, f)   LVO(e->dos, 102, 0, l, f, 0, 0, 0, 0, 0)
#define Info(l, i)      LVO(e->dos, 114, 0, l, i, 0, 0, 0, 0, 0)
#define CurrentDir(l)   LVO(e->dos, 126, 0, l, 0, 0, 0, 0, 0, 0)
#define IoErr()         ((LONG)LVO(e->dos, 132, 0, 0, 0, 0, 0, 0, 0, 0))
#define DateStamp(p)    LVO(e->dos, 192, 0, p, 0, 0, 0, 0, 0, 0)
#define DeviceProc(n)   LVO(e->dos, 174, 0, n, 0, 0, 0, 0, 0, 0)
#define SetComment(n, c) LVO(e->dos, 180, 0, n, c, 0, 0, 0, 0, 0)
#define SetProtection(n, m) LVO(e->dos, 186, 0, n, m, 0, 0, 0, 0, 0)
#define Delay(t)        LVO(e->dos, 198, 0, t, 0, 0, 0, 0, 0, 0)
// from here on Kickstart 2.0 and later; in 1.3 these places lie behind the end of the library's table
#define System(c)       LVO(e->dos, 606, 0, c, 0, 0, 0, 0, 0, 0)
#define LockDosList(f)  LVO(e->dos, 654, 0, f, 0, 0, 0, 0, 0, 0)
#define UnLockDosList(f) LVO(e->dos, 660, 0, f, 0, 0, 0, 0, 0, 0)
#define FindDosEntry(l, n, f) LVO(e->dos, 684, 0, l, n, f, 0, 0, 0, 0)
#define AttemptLockDosList(f) LVO(e->dos, 666, 0, f, 0, 0, 0, 0, 0, 0)
#define RemDosEntry(n)  LVO(e->dos, 672, 0, n, 0, 0, 0, 0, 0, 0)
#define AddDosEntry(n)  LVO(e->dos, 678, 0, n, 0, 0, 0, 0, 0, 0)
#define MakeDosEntry(n, t) ((struct Volume *)LVO(e->dos, 696, 0, n, t, 0, 0, 0, 0, 0))
#define FreeDosEntry(n) LVO(e->dos, 702, 0, n, 0, 0, 0, 0, 0, 0)
enum { LDF_READ = 1, LDF_WRITE = 2, LDF_DEVICES = 4, LDF_VOLUMES = 8, LDF_ASSIGNS = 16, DLT_DEVICE = 0, DLT_DIRECTORY = 1, DLT_VOLUME = 2 };

// The shared folder's window (cores/*/rtl amiga_share.v): the flag words, a request and its answer, 4 KB of data. And what the application writes into the part no request reaches
// (amiga_share.cc, share_mark): a name, a version, and a number that is 0 while no folder is chosen and changes with every other folder.
#define WINDOW_FLAG ((volatile UWORD *)0xDD4000)
#define WINDOW_REQ  ((UBYTE *)0xDD4004)
#define WINDOW_DATA ((UBYTE *)0xDD5000)
#define WINDOW ((volatile const UBYTE *)0xDD4400)
#define WINDOW_NAME "TRXSHARE"
#define HANDLER "SYS:L/trxshare-handler"      // our driver, on the system disk
#endif
