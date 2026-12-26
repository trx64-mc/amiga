// The Amiga side of the shared folder as MiSTer's driver does it, for the host test: the requests are built as extra/MiSTerFileSystem.c builds them (the same fields, the same
// sizes, the same flag protocol of write_req_and_wait_for_res, the read and write loops of its action_read / action_write), with the layouts of extra/messages.h, read with
// `long` as 32 bit (the 68000's). Nothing here is the handler's code.
#ifndef DRIVER_MODEL_H
#define DRIVER_MODEL_H
#include <stdint.h>
#include <string.h>
#define long int
#include "messages.h"
#undef long
#include "amiga_share.h"
#include <stdio.h>
#include <stdlib.h>
#include <vector>
#include <string>

struct Window : ShareWin {                       // the 8 KB: bytes as the Amiga's CPU sees them (big endian words, the byte at an even address is the high byte)
    uint8_t m[8192];
    int reads = 0, writes = 0;
    Window() { memset(m, 0, sizeof m); }
    void read(uint32_t off, void *b, uint32_t n) { memcpy(b, m + off, n); reads += (int)n; }
    void write(uint32_t off, const void *b, uint32_t n) { memcpy(m + off, b, n); writes += (int)n; }
};
static uint32_t be(const uint8_t *p) { return ((uint32_t)p[0] << 24) | (p[1] << 16) | (p[2] << 8) | p[3]; }
static void putbe(uint8_t *p, uint32_t v) { p[0] = v >> 24; p[1] = v >> 16; p[2] = v >> 8; p[3] = (uint8_t)v; }

struct Driver {
    Window win;
    Share *sh = 0;
    void (*via)(Window &) = 0;                    // who answers in place of `sh`: the application's service
    int bells = 0;
    uint8_t *req() { return win.m + 4; }
    uint8_t *data() { return win.m + 0x1000; }
    // the Amiga's write_req_and_wait_for_res: the length, A55A at +2, the counter at +0 (n = ((p0 + 1 + 77) << 8) | ((p0 + 1) & 0xFF)); the "hardware": the bell, the host serves,
    // the reply register copies the word at +0 to +2; the wait loop of the driver ends when the word at +2 is the one it wrote
    void call(int len)
    {
        putbe(win.m + 4, (uint32_t)len);
        win.m[2] = 0xA5; win.m[3] = 0x5A;
        uint16_t p0 = (uint16_t)((win.m[0] << 8) | win.m[1]);
        uint16_t n = (uint16_t)(p0 + 1);
        n = (uint16_t)(((n + 77) << 8) | (n & 0xFF));
        win.m[0] = n >> 8; win.m[1] = (uint8_t)n;
        bells++;
        if (via) via(win); else sh->serve(win);
        win.m[2] = win.m[0]; win.m[3] = win.m[1];
        uint16_t p1 = (uint16_t)((win.m[2] << 8) | win.m[3]);
        if (p1 != n) { fprintf(stderr, "the driver would wait for ever\n"); abort(); }
    }
    // ---- the actions, as MiSTerFileSystem.c: result = DOSTRUE/DOSFALSE (Res1), err = Res2
    struct R { int32_t res1 = 0; int32_t res2 = 0; uint32_t key = 0; };
    static void bstr(uint8_t *dst, const char *s) { int n = (int)strlen(s); dst[0] = (uint8_t)n; memcpy(dst + 1, s, (size_t)n); }
    static uint32_t resp_ok(const uint8_t *r) { return be(r + 4); }
    static int32_t resp_err(const uint8_t *r) { return (int32_t)be(r + 8); }
    R locate(uint32_t parent, const char *name, int32_t mode)
    {
        LocateObjectRequest *q = (LocateObjectRequest *)req();
        putbe((uint8_t *)&q->type, ACTION_LOCATE); putbe((uint8_t *)&q->key, parent); putbe((uint8_t *)&q->mode, (uint32_t)mode);
        bstr((uint8_t *)q->name, name);
        call((int)sizeof(LocateObjectRequest) + (int)strlen(name));
        R r; r.res1 = resp_ok(req()) ? 1 : 0; r.res2 = resp_err(req()); r.key = be(req() + 12); return r;
    }
    static const uint32_t ACTION_LOCATE = 8;
    R simple_key(uint32_t type, uint32_t key, size_t sz)
    {
        uint8_t *q = req(); putbe(q + 4, type); putbe(q + 8, key); call((int)sz);
        R r; r.res1 = resp_ok(req()) ? 1 : 0; r.res2 = resp_err(req()); r.key = be(req() + 12); return r;
    }
    R free_lock(uint32_t key) { return simple_key(15, key, sizeof(FreeLockRequest)); }
    R copy_dir(uint32_t key) { return simple_key(19, key, sizeof(CopyDirRequest)); }
    R parent(uint32_t key) { return simple_key(29, key, sizeof(ParentRequest)); }
    R end(uint32_t fh) { return simple_key(1007, fh, sizeof(EndRequest)); }
    struct Ex { bool ok; int32_t err; std::string name; int32_t type; uint32_t size; uint32_t disk_key; uint32_t date[3]; };
    Ex fill_ex(const uint8_t *r)
    {
        Ex e; e.ok = resp_ok(r) != 0; e.err = resp_err(r); e.disk_key = be(r + 12); e.type = (int32_t)be(r + 16); e.size = be(r + 20);
        e.date[0] = be(r + 28); e.date[1] = be(r + 32); e.date[2] = be(r + 36);
        if (e.ok) e.name.assign((const char *)r + 41, r[40]);
        return e;
    }
    Ex examine(uint32_t key) { uint8_t *q = req(); putbe(q + 4, 23); putbe(q + 8, key); call((int)sizeof(ExamineObjectRequest)); return fill_ex(req()); }
    Ex examine_next(uint32_t key, uint32_t disk_key) { uint8_t *q = req(); putbe(q + 4, 24); putbe(q + 8, key); putbe(q + 12, disk_key); call((int)sizeof(ExamineNextRequest)); return fill_ex(req()); }
    Ex examine_fh(uint32_t fh) { uint8_t *q = req(); putbe(q + 4, 1034); putbe(q + 8, fh); call((int)sizeof(ExamineFhRequest)); return fill_ex(req()); }
    R find(uint32_t type, uint32_t key, const char *name)
    {
        uint8_t *q = req(); putbe(q + 4, type); putbe(q + 8, key); bstr(q + 12, name);
        call((int)sizeof(FindXxxRequest) + (int)strlen(name));
        R r; r.res1 = resp_ok(req()) ? 1 : 0; r.res2 = resp_err(req()); r.key = be(req() + 12); return r;
    }
    // action_read: chunks of 4096, `length` until it is all read or the host gives less; the data is read from the window after each answer
    int32_t read(uint32_t fh, uint8_t *dst, int length, int32_t *err)
    {
        int total = 0; *err = 0;
        while (length) {
            int to = length > 4096 ? 4096 : length;
            uint8_t *q = req(); putbe(q + 4, 82); putbe(q + 8, fh); putbe(q + 12, 0xDD5000); putbe(q + 16, (uint32_t)to);
            call((int)sizeof(ReadRequest));
            if (!resp_ok(req())) { *err = resp_err(req()); return -2; }       // the real driver never answers its caller here: the test counts it as a hang
            int actual = (int)be(req() + 12);
            if (actual) { memcpy(dst, data(), (size_t)actual); dst += actual; total += actual; length -= actual; }
            if (actual < to) break;
        }
        return total;
    }
    int32_t write(uint32_t fh, const uint8_t *src, int length, int32_t *err)
    {
        int total = 0; *err = 0;
        while (length) {
            int to = length > 4096 ? 4096 : length;
            memcpy(data(), src, (size_t)to);
            uint8_t *q = req(); putbe(q + 4, 87); putbe(q + 8, fh); putbe(q + 12, 0xDD5000); putbe(q + 16, (uint32_t)to);
            call((int)sizeof(WriteRequest));
            if (!resp_ok(req())) { *err = resp_err(req()); return -2; }
            int actual = (int)be(req() + 12);
            if (actual) { src += actual; total += actual; length -= actual; }
            if (actual < to) break;
        }
        return total;
    }
    R seek(uint32_t fh, int32_t pos, int32_t mode)
    {
        uint8_t *q = req(); putbe(q + 4, 1008); putbe(q + 8, fh); putbe(q + 12, (uint32_t)pos); putbe(q + 16, (uint32_t)mode); call((int)sizeof(SeekRequest));
        R r; r.res1 = resp_ok(req()) ? (int32_t)be(req() + 12) : -1; r.res2 = resp_err(req()); return r;
    }
    R del(uint32_t key, const char *name)
    {
        uint8_t *q = req(); putbe(q + 4, 16); putbe(q + 8, key); bstr(q + 12, name); call((int)sizeof(DeleteObjectRequest) + (int)strlen(name));
        R r; r.res1 = resp_ok(req()) ? 1 : 0; r.res2 = resp_err(req()); return r;
    }
    R rename(uint32_t key, const char *name, uint32_t target, const char *nn)
    {
        RenameObjectRequest *q = (RenameObjectRequest *)req();
        putbe((uint8_t *)&q->type, 17); putbe((uint8_t *)&q->key, key); putbe((uint8_t *)&q->target_dir, target);
        q->name_len = (unsigned char)strlen(name); q->new_name_len = (unsigned char)strlen(nn);
        unsigned char *p = &(q->new_name_len) + 1;
        memcpy(p, name, strlen(name)); p += strlen(name); memcpy(p, nn, strlen(nn));
        call((int)sizeof(RenameObjectRequest) + (int)strlen(name) + (int)strlen(nn));
        R r; r.res1 = resp_ok(req()) ? 1 : 0; r.res2 = resp_err(req()); return r;
    }
    R mkdir(uint32_t key, const char *name)
    {
        uint8_t *q = req(); putbe(q + 4, 22); putbe(q + 8, key); bstr(q + 12, name); call((int)sizeof(CreateDirRequest) + (int)strlen(name));
        R r; r.res1 = resp_ok(req()) ? 1 : 0; r.res2 = resp_err(req()); r.key = be(req() + 12); return r;
    }
    R same(uint32_t a, uint32_t b)
    {
        uint8_t *q = req(); putbe(q + 4, 40); putbe(q + 8, a); putbe(q + 12, b); call((int)sizeof(SameLockRequest));
        R r; r.res1 = resp_ok(req()) ? 1 : 0; r.res2 = resp_err(req()); return r;
    }
    void info(uint32_t *total, uint32_t *used)
    {
        uint8_t *q = req(); putbe(q + 4, 25); putbe(q + 8, 0); putbe(q + 12, 0); putbe(q + 16, 0); call((int)sizeof(DiskInfoRequest));
        *total = be(req() + 12); *used = be(req() + 16);
    }
    // what our own driver asks beyond MiSTer's (handler.c): its start, and the word behind the answer to a disk info
    R started() { return raw(0x54525831, 8); }
    void info_ro(uint32_t *ro) { uint32_t t, u; putbe(req() + 24, 0); info(&t, &u); *ro = be(req() + 24); }
    R raw(uint32_t type, size_t sz) { uint8_t *q = req(); putbe(q + 4, type); call((int)sz); R r; r.res1 = resp_ok(req()) ? 1 : 0; r.res2 = resp_err(req()); return r; }
};
#endif
