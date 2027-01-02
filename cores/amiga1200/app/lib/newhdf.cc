#include "newhdf.h"
#include "amiga_ffs.h"
#include "amiga_hdrom.h"
#include "newfile.h"
#include "ctx.h"
#include <stdio.h>
#include <string.h>

// ---- the layout -------------------------------------------------------------------------------------------------------------------------
bool nh_layout(uint32_t mb, bool old, NhLayout *l)
{
    if (mb < NH_MIN_MB || mb > (old ? NH_OLD_MAX_MB : NH_MAX_MB)) {
        return false;
    }
    l->old = old;
    l->cylinders = mb * 2048u / FFS_CYL_BLOCKS;                       // whole cylinders, rounded down
    l->bytes = l->cylinders * FFS_CYL_BLOCKS * FFS_BLOCK;
    const uint32_t cyls = l->cylinders - 1;
    l->nparts = old ? (cyls + NH_OLD_CYLS - 1) / NH_OLD_CYLS : 1;
    uint32_t at = 1;
    for (uint32_t i = 0; i < l->nparts; i++) {                         // of one size, up to a cylinder
        NhPart &p = l->part[i];
        p.first = at;
        p.cylinders = cyls / l->nparts + (i < cyls % l->nparts);
        at += p.cylinders;
        p.blocks = p.cylinders * FFS_CYL_BLOCKS;
        p.root = p.blocks / 2;
        p.nbm = (p.blocks - FFS_RESERVED + FFS_BM_BLOCKS - 1) / FFS_BM_BLOCKS;
        p.nbmx = p.nbm > FFS_BM_PER_ROOT ? (p.nbm - FFS_BM_PER_ROOT + FFS_BM_EXT_PTRS - 1) / FFS_BM_EXT_PTRS : 0;
    }
    return true;
}

static bool digit(char c) { return c >= '0' && c <= '9'; }
static char upper(char c) { return c >= 'a' && c <= 'z' ? (char)(c - 32) : c; }

// the word w[0 .. n) as a size: 1 yes, 0 it is no size, -1 it is one and out of range
static int parse_size(const char *w, int n, uint32_t *mb)
{
    if (n < 3 || upper(w[n - 1]) != 'B' || (upper(w[n - 2]) != 'M' && upper(w[n - 2]) != 'G')) {
        return 0;
    }
    uint32_t unit = upper(w[n - 2]) == 'G' ? 1024u : 1u;
    n -= 2;
    if (!digit(w[0])) {
        return 0;
    }
    uint32_t whole = 0, frac = 0, scale = 1;
    int i = 0;
    for (; i < n && digit(w[i]); i++) {
        whole = whole > 99999u ? whole : whole * 10 + (uint32_t)(w[i] - '0');
    }
    if (i < n && w[i] == '.') {
        for (i++; i < n && digit(w[i]); i++) {
            if (scale < 1000u) {
                frac = frac * 10 + (uint32_t)(w[i] - '0');
                scale *= 10;
            }
        }
    }
    if (i != n) {
        return 0;
    }
    uint32_t v = whole > 99999u ? 0xFFFFFFFFu : whole * unit + frac * unit / scale;
    if (v < NH_MIN_MB || v > NH_MAX_MB) {
        return v == 4096u && unit == 1024u ? (*mb = NH_MAX_MB, 1) : -1;   // "4GB" is the largest file FAT32 holds
    }
    *mb = v;
    return 1;
}

bool nh_parse(const char *text, char *name, int namelen, uint32_t *mb)
{
    int n = (int)strlen(text);
    while (n && text[n - 1] == ' ') n--;
    while (n && *text == ' ') { text++; n--; }
    int w = n;
    while (w && text[w - 1] != ' ') w--;
    *mb = 0;
    int rc = parse_size(text + w, n - w, mb);
    if (rc < 0) {
        return false;
    }
    if (rc) {
        n = w;
        while (n && text[n - 1] == ' ') n--;
    }
    if (n > namelen - 1) n = namelen - 1;
    memcpy(name, text, (size_t)n);
    name[n] = 0;
    return true;
}

// ---- the blocks --------------------------------------------------------------------------------------------------------------------------
static uint32_t part_meta(const NhPart &p) { return 2 + 1 + p.nbm + p.nbmx; }

uint32_t nh_meta_blocks(const NhLayout &l)
{
    uint32_t n = l.nparts + 1;
    for (uint32_t i = 0; i < l.nparts; i++) n += part_meta(l.part[i]);
    return n;
}

static void boot_block(uint8_t *boot, const NhPart &l, bool old)
{
    ffs_build_boot(boot, l.root);
    if (old) {
        uint32_t sum = 0;
        ffs_wr(boot, 0, FFS_DOSTYPE & ~0xFFu);
        ffs_wr(boot, 1, 0);
        for (int i = 0; i < 256; i++) {
            const uint32_t v = ffs_rd(boot, i);
            sum += v;
            if (sum < v) sum++;
        }
        ffs_wr(boot, 1, ~sum);
    }
}

// block k of a partition's metadata; its number in the partition
static uint32_t part_block(const NhPart &l, bool old, const char *vol, const uint8_t wall[6], uint32_t k, uint8_t *b)
{
    if (k < 2) {
        uint8_t boot[2 * FFS_BLOCK];
        boot_block(boot, l, old);
        memcpy(b, boot + k * FFS_BLOCK, FFS_BLOCK);
        return k;
    }
    k -= 2;
    if (k == 0) {
        uint32_t heads[FFS_HT], pages[FFS_BM_PER_ROOT];
        memset(heads, 0, sizeof(heads));
        int np = l.nbm < FFS_BM_PER_ROOT ? (int)l.nbm : FFS_BM_PER_ROOT;
        for (int i = 0; i < np; i++) pages[i] = l.root + 1 + (uint32_t)i;
        AmDate d;
        if (!ffs_date_from_civil(2000 + wall[0], wall[1], wall[2], wall[3], wall[4], wall[5], 0, &d)) {
            memset(&d, 0, sizeof(d));
        }
        ffs_build_root(b, vol, d, heads, 0xFFFFFFFFu, pages, np, l.nbmx ? l.root + 1 + l.nbm : 0);
        return l.root;
    }
    k--;
    if (k < l.nbm) {                                                   // bit i of page k is block 2 + k * 4064 + i, set = free
        uint32_t longs[FFS_BM_PER_BLOCK];
        const uint32_t used0 = l.root, used1 = l.root + 1 + l.nbm + l.nbmx;
        uint32_t blk = FFS_RESERVED + k * FFS_BM_BLOCKS;
        for (int i = 0; i < FFS_BM_PER_BLOCK; i++, blk += 32) {
            uint32_t v = 0xFFFFFFFFu;
            if (blk + 32 > l.blocks || (blk < used1 && blk + 32 > used0)) {
                v = 0;
                for (uint32_t j = 0; j < 32; j++) {
                    if (blk + j < l.blocks && (blk + j < used0 || blk + j >= used1)) v |= 1u << j;
                }
            }
            longs[i] = v;
        }
        ffs_build_bitmap(b, longs);
        return l.root + 1 + k;
    }
    k -= l.nbm;
    uint32_t ptrs[FFS_BM_EXT_PTRS];
    int n = 0;
    for (uint32_t i = FFS_BM_PER_ROOT + k * FFS_BM_EXT_PTRS; i < l.nbm && n < FFS_BM_EXT_PTRS; i++) ptrs[n++] = l.root + 1 + i;
    const uint32_t own = l.root + 1 + l.nbm + k;
    ffs_build_bm_ext(b, ptrs, n, k + 1 < l.nbmx ? own + 1 : 0);
    return own;
}

uint32_t nh_meta(const NhLayout &l, const char *vol, const uint8_t wall[6], uint32_t k, uint8_t *b)
{
    for (uint32_t i = 0; i < l.nparts; i++) {
        const NhPart &p = l.part[i];
        if (k < part_meta(p)) {
            char name[FFS_NAME_MAX + 1];
            if (i) snprintf(name, sizeof(name), "%.28s-%u", vol, (unsigned)i + 1);
            else snprintf(name, sizeof(name), "%s", vol);
            return p.first * FFS_CYL_BLOCKS + part_block(p, l.old, name, wall, k, b);
        }
        k -= part_meta(p);
    }
    if (k < l.nparts) {
        const NhPart &p = l.part[k];
        const char dev[4] = { 'D', 'H', (char)('0' + k), 0 };
        ffs_build_part(b, l.cylinders, dev);
        ffs_wr(b, 4, k + 1 < l.nparts ? k + 2 : 0xFFFFFFFFu);
        ffs_wr(b, 5, k == 0);                                          // DH0 boots
        const uint32_t n = l.old ? NH_OLD_SPLIT : 1;
        ffs_wr(b, 35, FFS_HEADS / n);
        ffs_wr(b, 41, p.first * n);
        ffs_wr(b, 42, (p.first + p.cylinders) * n - 1);
        if (l.old) ffs_wr(b, 48, FFS_DOSTYPE & ~0xFFu);
        ffs_seal(b, 2, 64);
        return 1 + k;
    }
    const uint32_t n = l.old ? NH_OLD_SPLIT : 1, cyls = l.cylinders * n;
    ffs_build_rdb(b, cyls);                                            // its block range of the RDB (33) stays: the first n cylinders
    ffs_wr(b, 18, FFS_HEADS / n);
    ffs_wr(b, 34, n);
    ffs_wr(b, 36, FFS_CYL_BLOCKS / n);
    memcpy(b + 42 * 4, "Blank disk      ", 16);                       // the product name; ffs_build_rdb names the folder disk
    ffs_wr(b, 2, 0);
    ffs_seal(b, 2, 64);
    return 0;
}

// ---- the operation -----------------------------------------------------------------------------------------------------------------------
// One at a time, in steps (CoreCtx::job_step, the pattern of newdisk.cc): the file is made, grows to its size, then takes the metadata blocks. An error, a cancel or another create removes
// what is there of an unfinished file.
static struct {
    CoreFs *fs;
    CoreFile *f;                       // null: no create is going
    NhLayout l;
    uint32_t grown, meta;
    uint8_t wall[6];
    char vol[31], full[260], key[260];
} g_nh;

static void nh_drop()
{
    if (g_nh.f) {
        g_nh.fs->close(g_nh.f);
        g_nh.fs->remove(g_nh.full);
        g_nh.f = 0;
    }
    g_nh.key[0] = 0;
}

static int nh_fail(OpOut &o, const char *why)
{
    snprintf(o.msg, o.msglen, "Cannot write %s (%s).", g_nh.full, why);
    nh_drop();
    return OPE_FAILED;
}

static bool old_kickstart(CoreCtx *c)
{
    const int v = c->io ? hdrom_kick_version(c) : 0;
    return v && v < 36;
}

static int nh_begin(CoreCtx *c, const char *path, OpOut &o)
{
    if (!c->fs) {
        snprintf(o.msg, o.msglen, "Cannot create an image: no medium.");
        return OPE_FAILED;
    }
    const char *slash = strrchr(path, '/');
    const char *text = slash ? slash + 1 : path;
    char name[100], target[260];
    uint32_t mb;
    const bool old = old_kickstart(c);
    if (!nh_parse(text, name, sizeof(name), &mb) || !nh_layout(mb ? mb : old ? NH_OLD_DEF_MB : NH_DEF_MB, old, &g_nh.l)) {
        if (old) {
            snprintf(o.msg, o.msglen, "With Kickstart 1.x the size can be %uMB to %uMB, in partitions of %uMB.", (unsigned)NH_MIN_MB, (unsigned)NH_OLD_MAX_MB, (unsigned)NH_OLD_DEF_MB);
        } else {
            snprintf(o.msg, o.msglen, "The size can be %uMB to %uMB.", (unsigned)NH_MIN_MB, (unsigned)NH_MAX_MB);
        }
        return OPE_FAILED;
    }
    const int dl = slash ? (int)(slash + 1 - path) : 0;
    if (dl + (int)strlen(name) + 1 > (int)sizeof(target)) {
        snprintf(o.msg, o.msglen, "The name is too long.");
        return OPE_FAILED;
    }
    char dir[260];                                                     // the folder, not the file: the medium answers only for what is there
    snprintf(dir, sizeof(dir), "%s", dl ? path : c->media_dir);
    if (dl) {
        dir[dl > 1 ? dl - 1 : 1] = 0;
    }
    memcpy(target, path, (size_t)dl);
    strcpy(target + dl, name);
    uint64_t room;
    const char *where = dir;
    if (where[0] && c->fs->free_bytes(where, &room) && room < (uint64_t)g_nh.l.bytes + 65536u) {
        snprintf(o.msg, o.msglen, "Not enough free space: %uMB are needed, %uMB are free.", (unsigned)(g_nh.l.bytes / NH_MB + 1), (unsigned)(room / NH_MB));
        return OPE_FAILED;
    }
    uint8_t zero[FFS_BLOCK];
    memset(zero, 0, sizeof(zero));
    if (nf_write_new(c->fs, c->media_dir, target, "blank", ".hdf", zero, sizeof(zero), g_nh.full, sizeof(g_nh.full), o.msg, o.msglen)) {
        return OPE_FAILED;                                             // the name exists, or the medium takes nothing: nothing was written
    }
    g_nh.fs = c->fs;
    g_nh.f = c->fs->open(g_nh.full, true);
    if (!g_nh.f || !g_nh.f->writable()) {
        if (!g_nh.f) c->fs->remove(g_nh.full);
        return nh_fail(o, "it cannot be opened for writing");
    }
    const char *b = nf_base(g_nh.full);                                // the volume is called as the file
    int vl = (int)strlen(b) - 4;
    if (vl > (int)sizeof(g_nh.vol) - 1) vl = (int)sizeof(g_nh.vol) - 1;
    memcpy(g_nh.vol, b, (size_t)vl);
    g_nh.vol[vl] = 0;
    if (!c->io || !c->io->wall_time(g_nh.wall)) {
        memset(g_nh.wall, 0, sizeof(g_nh.wall));                       // no clock: month 0 is no date, the volume gets the Amiga's day 0
    }
    g_nh.grown = 0;
    g_nh.meta = 0;
    snprintf(g_nh.key, sizeof(g_nh.key), "%s", path);
    return OPE_OK;
}

// one step; 0 more to do, 1 done, -1 failed (o.msg says why)
static int nh_step(OpOut &o)
{
    uint8_t b[FFS_BLOCK];
    if (g_nh.grown < g_nh.l.bytes) {
        uint32_t left = g_nh.l.bytes - g_nh.grown;
        g_nh.grown += left > NH_STEP_BYTES ? NH_STEP_BYTES : left;
        memset(b, 0, sizeof(b));
        if (!g_nh.f->write(g_nh.grown - FFS_BLOCK, b, FFS_BLOCK)) {
            nh_fail(o, "read-only medium, full, or gone");
            return -1;
        }
        return 0;
    }
    if (!g_nh.meta && g_nh.f->size() < g_nh.l.bytes) {                 // FatFs stops a seek short on a full medium
        nh_fail(o, "the medium is full");
        return -1;
    }
    const uint32_t n = nh_meta_blocks(g_nh.l);
    for (uint32_t i = 0; i < NH_STEP_BLOCKS && g_nh.meta < n; i++, g_nh.meta++) {
        uint32_t at = nh_meta(g_nh.l, g_nh.vol, g_nh.wall, g_nh.meta, b);
        if (!g_nh.f->write((uint64_t)at * FFS_BLOCK, b, FFS_BLOCK)) {
            nh_fail(o, "read-only medium, full, or gone");
            return -1;
        }
    }
    if (g_nh.meta < n) {
        return 0;
    }
    if (!g_nh.f->sync()) {
        nh_fail(o, "the medium did not take the last sector");
        return -1;
    }
    g_nh.fs->close(g_nh.f);
    g_nh.f = 0;
    g_nh.key[0] = 0;
    return 1;
}

static int op_create_hdf(CoreCtx *c, const OpArgs &a, OpOut &o)
{
    const bool going = g_nh.f && !strcmp(g_nh.key, a.s(0));
    if (going && c->job_cancel) {
        nh_drop();
        c->job_cancel = false;
        snprintf(o.msg, o.msglen, "Cancelled: nothing was written.");
        return OPE_OK;
    }
    int rc = 0;
    if (!going || !c->job_step) {
        nh_drop();
        c->job_cancel = false;
        if (nh_begin(c, a.s(0), o)) {
            return OPE_FAILED;
        }
    } else {
        rc = nh_step(o);
    }
    while (!c->job_step && rc == 0) {
        rc = nh_step(o);
    }
    if (rc < 0) {
        return OPE_FAILED;
    }
    snprintf(c->job_path, sizeof(c->job_path), "%s", g_nh.full);
    if (rc == 0) {
        c->job_pct = (int)((uint64_t)g_nh.grown * 50 / g_nh.l.bytes + (uint64_t)g_nh.meta * 49 / nh_meta_blocks(g_nh.l));
        o.more = true;
        o.msg[0] = 0;
        return OPE_OK;
    }
    c->job_pct = 100;
    char parts[48] = "";
    if (g_nh.l.old) {
        snprintf(parts, sizeof(parts), g_nh.l.nparts > 1 ? ", old file system, DH0 to DH%u" : ", old file system", (unsigned)g_nh.l.nparts - 1);
    }
    snprintf(o.msg, o.msglen, "Created %s (%uMB%s).", g_nh.full, (unsigned)(g_nh.l.bytes / NH_MB), parts);
    snprintf(c->notice, sizeof(c->notice), "%s", o.msg);
    c->notice_pending = true;
    return OPE_OK;
}

// What the prompt starts with: a free name and the default size
static const char *state_suggest_hdf(CoreCtx *c)
{
    static char buf[48];
    if (!c->fs) {
        return 0;
    }
    char n[40];
    nf_suggest(c->fs, c->media_dir, "blank", ".hdf", n, sizeof(n));
    snprintf(buf, sizeof(buf), "%s %uMB", n, (unsigned)(old_kickstart(c) ? NH_OLD_DEF_MB : NH_DEF_MB));
    return buf;
}

static const ArgSpec hdf_args[] = { ARG_STRING("path", 255) };

void newhdf_register(OpRegistry &r)
{
    r.add_op("amiga.create_hdf", hdf_args, 1, op_create_hdf);
    r.add_state("amiga.suggest.hdf", state_suggest_hdf);
}
