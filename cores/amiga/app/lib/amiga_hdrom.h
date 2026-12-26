// T370: the hard disk driver for a Kickstart without one (1.3, 2.04; 1.2 is too old for it). The gateware shows 64 KB of the DDR2 window at $F00000, where exec looks for resident modules; what is there is written
// here before every release of the machine: lide.device (vendor/lide, a file of the .cor's record 8), or zeros. The same file in cores/amiga/app/lib and cores/amiga1200/app/lib.
#ifndef AMIGA_HDROM_H
#define AMIGA_HDROM_H

#include "ctx.h"

#define HDROM_FILE "hd-driver/lide.rom"      // in record 8 (cores/<id>/install_stage.py)
#define HDROM_KICK 0x780000u                 // the Kickstart in the DDR2 window, 512 KB (AM_W_ROM; 256 KB twice)
#define HDROM_KICK_SIZE 0x80000u
#define HDROM_AT   0x800000u                 // the Amiga's $F00000
#define HDROM_SIZE 0x10000u

enum HdRom { HDROM_DRIVER, HDROM_NOT_NEEDED, HDROM_MISSING, HDROM_TOO_OLD };   // MISSING: the Kickstart needs the driver and the .cor does not give it; TOO_OLD: 1.2 and before; both: zeros

HdRom hdrom_load(CoreCtx *c);
// The major version of the Kickstart in the window (34 = 1.3, 37 = 2.04); 0: there is none
int hdrom_kick_version(CoreCtx *c);

#endif
