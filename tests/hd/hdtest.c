// SPDX-License-Identifier: GPL-3.0-or-later
// T370: the Amiga's side of run.sh: a file of N bytes written and read back on every volume, SYS:result says what came out. Kickstart 1.2 and later, no C library.
#include <exec/execbase.h>
#include <dos/dos.h>
#include <dos/dosextens.h>
#include <proto/exec.h>
#include <proto/dos.h>

__asm__("\t.text\n\tjbra _start\n");       // the program begins at its first byte, and the compiler puts the strings there
#ifndef N
#define N 60000
#endif
static int test(struct DosLibrary *DOSBase, struct ExecBase *SysBase, const char *file, BPTR out);

int start(void)
{
    struct ExecBase *SysBase = *(struct ExecBase **)4;
    struct DosLibrary *DOSBase = (struct DosLibrary *)OpenLibrary((STRPTR)"dos.library", 0);
    static const char *const files[] = { "SYS:t.bin", "one:t.bin", "one-2:t.bin", "two:t.bin", 0 };
    if (!DOSBase) return 20;
    ((struct Process *)FindTask(0))->pr_WindowPtr = (APTR)-1;      // a volume that is not there: an error, no requester
    BPTR out = Open((STRPTR)"SYS:result", MODE_NEWFILE);
    if (!out) return 20;
    char v[] = "kickstart 00\n";
    v[10] = '0' + SysBase->LibNode.lib_Version / 10; v[11] = '0' + SysBase->LibNode.lib_Version % 10;
    Write(out, v, 13);
    for (int i = 0; files[i]; i++) test(DOSBase, SysBase, files[i], out);
    Write(out, (APTR)"end\n", 4);
    Close(out);
    Write(Output(), (APTR)"hdtest: end\n", 12);
    *(volatile UWORD *)0xDFF030 = 0xD0E5;                          // tb_l2.sv ends the run
    CloseLibrary((struct Library *)DOSBase);
    return 0;
}

static int test(struct DosLibrary *DOSBase, struct ExecBase *SysBase, const char *file, BPTR out)
{
    const LONG n = N;
    UBYTE *b = AllocMem(n, MEMF_PUBLIC);
    LONG i, ok = 0, l = 0;
    BPTR f;
    if (b && (f = Open((STRPTR)file, MODE_NEWFILE))) {
        for (i = 0; i < n; i++) b[i] = (UBYTE)(i * 7 + (i >> 8));
        ok = Write(f, b, n) == n;
        Close(f);
        for (i = 0; i < n; i++) b[i] = 0;
        if ((f = Open((STRPTR)file, MODE_OLDFILE))) {
            ok = ok && Read(f, b, n) == n;
            for (i = 0; i < n; i++) if (b[i] != (UBYTE)(i * 7 + (i >> 8))) ok = 0;
            Close(f);
        } else ok = 0;
    }
    if (b) FreeMem(b, n);
    while (file[l]) l++;
    Write(out, (APTR)(ok ? "PASS " : "FAIL "), 5);
    Write(out, (APTR)file, l);
    Write(out, (APTR)"\n", 1);
    return ok;
}
