#include "amiga_hdrom.h"
#include "instfiles.h"
#include "io.h"
#include <stdio.h>
#include <string.h>

int hdrom_kick_version(CoreCtx *c)
{
    uint8_t h[16];
    c->io->ddr_read(HDROM_KICK, h, sizeof(h));
    return h[0] == 0x11 && (h[1] == 0x11 || h[1] == 0x14) ? h[12] << 8 | h[13] : 0;
}

static bool kick_has_driver(CoreCtx *c)
{
    static const char name[] = "scsi.device";
    const uint32_t over = sizeof(name) - 2;                            // what a name across two pieces needs of the first
    static uint8_t b[4096 + sizeof(name)];
    memset(b, 0, over);
    for (uint32_t o = 0; o < HDROM_KICK_SIZE; o += 4096) {
        c->io->ddr_read(HDROM_KICK + o, b + over, 4096);
        for (uint32_t i = 0; i < 4096; i++) {
            if (b[i] == 's' && !memcmp(b + i, name, sizeof(name) - 1)) {
                return true;
            }
        }
        memmove(b, b + 4096, over);
    }
    return false;
}

// the driver's bytes and zeros up to the end of the place; what the memory took is read back
static bool put(CoreCtx *c, const uint8_t *rom, uint32_t n)
{
    uint8_t want[1024], back[1024];
    for (uint32_t o = 0; o < HDROM_SIZE; o += sizeof(want)) {
        const uint32_t have = o >= n ? 0 : n - o < sizeof(want) ? n - o : (uint32_t)sizeof(want);
        memset(want, 0, sizeof(want));
        if (have) {
            memcpy(want, rom + o, have);
        }
        c->io->ddr_write(HDROM_AT + o, want, sizeof(want));
        c->io->ddr_read(HDROM_AT + o, back, sizeof(back));
        if (memcmp(back, want, sizeof(want))) {
            return false;
        }
    }
    return true;
}

HdRom hdrom_load(CoreCtx *c)
{
    static uint8_t rom[HDROM_SIZE];
    static int len;                                                    // read once: a reset finds it also when the stick with the .cor is gone
    if (kick_has_driver(c)) {
        put(c, rom, 0);
        printf("[amiga] hard disks: the Kickstart has its own driver\n");
        return HDROM_NOT_NEEDED;
    }
    const int v = hdrom_kick_version(c);
    if (v && v < 34) {                                                 // the driver opens expansion.library 34
        put(c, rom, 0);
        printf("[amiga] hard disks: none with Kickstart %d (1.3 or later)\n", v);
        return HDROM_TOO_OLD;
    }
    if (len <= 0) {
        len = core_file_from_cor(c, HDROM_FILE, rom, sizeof(rom));     // the .cor's SHA-256 is checked
    }
    if (len > 0 && put(c, rom, (uint32_t)len)) {
        printf("[amiga] hard disks: lide.device at $F00000 (Kickstart %d has no driver)\n", v);
        return HDROM_DRIVER;
    }
    put(c, rom, 0);
    printf("[amiga] hard disks: NO DRIVER: Kickstart %d has none, and %s of the .cor %s\n", v, HDROM_FILE,
           len > 0 ? "was not taken by the memory" : len == -1 ? "is missing" : "is damaged");
    return HDROM_MISSING;
}
