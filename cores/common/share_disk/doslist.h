// SPDX-License-Identifier: GPL-3.0-or-later
// T388: the system's list of devices, volumes and assigns, on every Kickstart from 1.3 on, and SHARE: put into it. From 2.0 on the list has its calls and its lock. In 1.3 it is a chain
// (DosLibrary dl_Root +34, RootNode rn_Info +24, DosInfo di_DevInfo +4, dol_Next), and who reads or changes it holds the other tasks off for that time.
#ifndef SHARE_DOSLIST_H
#define SHARE_DOSLIST_H
#include "amiga.h"

static int same_name(const UBYTE *bstr, const char *name)        // a name of the list, in either case
{
    int i = 0;
    for (; i < bstr[0]; i++) {
        const UBYTE a = bstr[i + 1], b = (UBYTE)name[i];
        if (!b || (a != b && ((a ^ b) != 0x20 || (a | 0x20) < 'a' || (a | 0x20) > 'z'))) return 0;
    }
    return !name[i];
}
static LONG *list_head(struct Env *e)
{
    char *root = *(char **)((char *)e->dos + 34);
    return (LONG *)BADDR(*(LONG *)(root + 24)) + 1;
}

static ULONG list_lock(struct Env *e, ULONG flags, int wait)     // 0: somebody else has it, and `wait` is not asked for
{
    if (OLD_DOS) {
        Forbid();
        return 2;
    }
    const ULONG l = wait ? LockDosList(flags) : AttemptLockDosList(flags);
    return l <= 1 ? 0 : l;                                       // 0 or, before V39, 1
}
static void list_unlock(struct Env *e, ULONG flags)
{
    if (OLD_DOS) {
        Permit();
    } else {
        UnLockDosList(flags);
    }
}
// the calls below: between list_lock and list_unlock
static struct Volume *list_find(struct Env *e, ULONG l, const char *name, ULONG kinds)
{
    if (!OLD_DOS) return (struct Volume *)FindDosEntry(l, name, kinds);
    for (LONG n = *list_head(e); n;) {
        struct Volume *v = BADDR(n);
        const ULONG kind = v->type == DLT_DEVICE ? LDF_DEVICES : v->type == DLT_VOLUME ? LDF_VOLUMES : LDF_ASSIGNS;
        if (kind & kinds && same_name(BADDR(v->name), name)) return v;
        n = v->next;
    }
    return 0;
}
static int list_add(struct Env *e, struct Volume *v, const char *name)      // 0: the name is taken, by AmigaDOS's rule: two volumes may have it when their dates differ
{
    if (!OLD_DOS) return AddDosEntry(v) != 0;
    if (list_find(e, 0, name, LDF_DEVICES | LDF_ASSIGNS | (v->type == DLT_VOLUME ? 0 : LDF_VOLUMES))) return 0;
    struct Volume *o = v->type == DLT_VOLUME ? list_find(e, 0, name, LDF_VOLUMES) : 0;
    if (o && o->days == v->days && o->minutes == v->minutes && o->ticks == v->ticks) return 0;
    LONG *head = list_head(e);
    v->next = *head;
    *head = BPTR(v);
    return 1;
}
static inline void list_rem(struct Env *e, struct Volume *v)
{
    if (!OLD_DOS) {
        RemDosEntry(v);
        return;
    }
    for (LONG *at = list_head(e); *at; at = BADDR(*at)) {        // dol_Next is the first long word of an entry
        if (BADDR(*at) == (void *)v) {
            *at = v->next;
            v->next = 0;
            return;
        }
    }
}

// an entry that is not in the list yet; its name behind it in the same memory
#define ENTRY_BYTES (sizeof(struct Volume) + 32)
static struct Volume *list_make(struct Env *e, const char *name, LONG type)
{
    if (!OLD_DOS) return MakeDosEntry(name, type);
    struct Volume *v = AllocMem(ENTRY_BYTES);
    if (!v) return 0;
    UBYTE *b = (UBYTE *)(v + 1);
    v->type = type;
    v->name = BPTR(b);
    while (name[b[0]]) {
        b[b[0] + 1] = (UBYTE)name[b[0]];
        b[0]++;
    }
    return v;
}
static void list_free(struct Env *e, struct Volume *v)
{
    if (OLD_DOS) {
        FreeMem(v, ENTRY_BYTES);
    } else {
        FreeDosEntry(v);
    }
}

// SHARE: as C:Mount makes it from Devs/DOSDrivers/SHARE, and its handler started. The systems before 2.1 have no such drawer, and the C:Mount of 1.x and 2.0 differ in the words they know; this
// takes nothing but calls of the Kickstart. 1: SHARE: runs, 0: it does not.
static int mount_share(struct Env *e)
{
    const ULONG f = LDF_WRITE | LDF_DEVICES | LDF_VOLUMES | LDF_ASSIGNS;
    int ok = 1;
    struct Volume *v = list_make(e, "SHARE", DLT_DEVICE);
    UBYTE *file = AllocMem(24);
    if (v && file) {
        struct DeviceNode *d = (struct DeviceNode *)v;
        const char *name = HANDLER;
        while (name[file[0]]) {
            file[file[0] + 1] = (UBYTE)name[file[0]];
            file[0]++;
        }
        d->handler = BPTR(file);
        d->stack = 6000;
        d->pri = 5;
        d->gv = -1;                                              // the handler is no BCPL program
    }
    const ULONG l = list_lock(e, f, 1);
    if (!list_find(e, l, "SHARE", LDF_DEVICES)) {
        ok = v && file && list_add(e, v, "SHARE");
        if (ok) v = 0, file = 0;
    }
    list_unlock(e, f);
    if (v) list_free(e, v);
    if (file) FreeMem(file, 24);
    return ok && DeviceProc("SHARE:");
}
#endif
