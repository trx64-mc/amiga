// The Amiga 1200 (amiga1200) descriptor (T213.3 P1): the A1200's own copy of the shared amiga.cc (T104 5.5), the A1200's record only. Everything the
// machines do is a record the base serves - the Kickstart as a rom_set (romset.h), DF0-DF3 as window slots with a dirty log (winslot.h),
// HD0, HD1 and HD2 as a sector server (sectors.h), the mouse as a sink (mousesink.h), the settings as bits of register bytes (regset.h). What is in
// this file is the machine's register map and values; the only code is the hold/release sequence and the names of the state values.
#include "hk_defaults.h"
#include "ctx.h"
#include "memops.h"
#include "cores.h"
#include "boot.h"
#include "engines.h"
#include "winslot.h"
#include "newdisk.h"
#include "newhdf.h"
#include "amiga_hdrom.h"
#include "amiga_share.h"
#include "instfiles.h"
#include "amiga_crop.h"
#include "corefolder.h"
#include "coredlg.h"
#include "picture.h"
#include "video.h"
#include "videomode.h"
#include "amiga1200_regs.h"
#include "amiga1200_keys.h"
#include "rawkeys.h"
#include "pad.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// ---- the override list: the fields of the machine that are not common (T104 5.5), and its identity ------------------------------------
struct AmigaVariant {
    const char *core_id;                                   // core.toml id (start.cc matches the hand-over's id with it before it looks at the name)
    const char *cor_name, *title, *short_title, *store;   // identity; the store is the .cfg section
    const char *auto_label;                                // ADR-0056: which Kickstart Auto looks for
    uint16_t want;
    int nchipset;                                          // OCS ECS (AGA)
    const char *const *chipset_names;
    int chipset_def;
    int nfast;                                             // None 2M 4M (5.5M, 32M Zorro III)
    const char *const *fast_names;
    int chip_def, slow_def;
    bool fbwin;                                            // the gateware has the display window and the crop window registers (T97 5.10)
    bool rgb32;                                            // T136: 32-bit pixels, buffers at DDR2 0x4000000, 2 MB apart (the A1200 build's pixel layer)
    bool led_load;                                         // T159: the setting "LED Load Indicator" (case LED 1 = the gateware's drive activity: motor + hard disk)
    bool usbkeys;                                          // T141: the gateware has RAWKEY (the A1200 build: its own copy cores/amiga1200/rtl/amiga_input.v): a USB keyboard types into the machine
};

static const char *const chipset_a1200[] = { "OCS", "ECS", "AGA" };
static const char *const fast_a1200[]    = { "None", "2M", "4M", "5.5M", "32M (Zorro III)" };   // T138: the last is FAST_CFG 4, no Zorro II cards

// T162 D3: the state block of the bug report (reads without side effects only; the debug-log POP register is left out on purpose)
static const ReportReg report_regs[] = {
    { "FEAT", AM_FEAT, 1 }, { "CTRL (b0 hold, b1 video off)", AM_CTRL, 1 }, { "MEM_CFG (chip, slow)", AM_MEM_CFG, 1 },
    { "FAST_CFG", AM_FAST_CFG, 1 }, { "CPU_CFG", AM_CPU_CFG, 1 }, { "CHIPSET_CFG", AM_CHIPSET_CFG, 1 },
    { "FLOPPY_CFG", AM_FLOPPY_CFG, 1 }, { "IDE_CFG", AM_IDE_CFG, 1 }, { "JOY_CFG", AM_JOY_CFG, 1 },
    { "RTC_EN", AM_RTC_EN, 1 }, { "RTC_STAT (b0 loaded)", AM_RTC_STAT, 1 },
    { "STATUS (b6 paused)", AM_STATUS, 1 }, { "FB_LATEST", AM_FB_LATEST, 1 }, { "FRAME_SEQ", AM_FRAME_SEQ, 1 },
    { "MBOX_STATUS", AM_MBOX_STATUS, 1 }, { "DLOG_STATUS", AM_DLOG_STATUS, 1 },
};

static const AmigaVariant variants[1] = {
    { "amiga1200", "Amiga 1200 (AGA, 68020)", "Amiga 1200", "A1200", "Amiga 1200 Settings", "Auto (3.1 first)", KS_VER_31, 3, chipset_a1200, 2, 5, fast_a1200, 3, 0, true, true, true, true },
};

// ---- the common record ---------------------------------------------------------------------------------------------------------------
static const char *const chip_names[]   = { "512K", "1M", "1.5M", "2M" };
static const char *const slow_names[]   = { "None", "512K", "1M", "1.5M" };
static const char *const floppy_names[] = { "1", "2", "3", "4" };
static const char *const no_yes[]       = { "No", "Yes" };
static const char *const joy_names[]   = { "Normal", "Swapped" };
static const char *const lace_names[]  = { "Off", "Weave", "Weave + motion fix" };   // T270 D12
static const uint8_t lace_bytes[]       = { 0x00, 0x01, 0x03 };                     // value -> LACE_CFG (b0 weave, b1 motion fix)
static const char *const led_names[]   = { "On", "Off" };
static const char *const rtc_names[]   = { "Off", "On" };
static const char *const pad2_names[]  = { "Off", "On" };
static const char *const pad2_type_names[] = { "Joystick 1 button", "Joystick 2 buttons", "CD32 gamepad" };
// T190: the USB driver's sensitivity 1 .. 16 (8 = 1:1) and acceleration, as Gideon's items offer them (u64_config.cc CFG_MOUSE_SENSITIVITY 1 .. 16 default 8, CFG_MOUSE_ACCELERATION Off / Adaptive default Off)
static const char *const mouse_sens_names[] = { "1", "2", "3", "4", "5", "6", "7", "8", "9", "10", "11", "12", "13", "14", "15", "16" };
static const char *const mouse_acc_names[]  = { "Off", "Adaptive" };
static const uint8_t chipset_bytes[]    = { 0x00, AM_CHS_ECS, AM_CHS_AGA };     // value -> CHIPSET_CFG

static const RegBind b_chip    = { AM_MEM_CFG, 0, 3, 0 };         // chip [1:0] and slow [3:2] share MEM_CFG
static const RegBind b_slow    = { AM_MEM_CFG, 2, 3, 0 };
static const RegBind b_fast    = { AM_FAST_CFG, 0, 0xFF, 0 };
static const RegBind b_chipset = { AM_CHIPSET_CFG, 0, AM_CHS_ECS | AM_CHS_AGA, chipset_bytes };   // b4:3; b1 is System Mode's (amiga.set_sysmode)
static const RegBind b_nfl     = { AM_FLOPPY_CFG, 2, 3, 0 };      // drives - 1 [3:2] and write protect [1] share FLOPPY_CFG
static const RegBind b_fwp     = { AM_FLOPPY_CFG, 1, 1, 0 };
static const RegBind b_rtc    = { AM_RTC_EN, 0, 1, 0 };          // T191: a register of its own, no commit toggle
static const RegBind b_lace    = { AM_LACE_CFG, 0, 3, lace_bytes };  // T270 D12: a register of its own, no commit toggle
static const RegBind b_joy     = { AM_JOY_CFG, 0, 1, 0 };         // T157: a register of its own, no commit toggle; the byte is the swap bit
// (VOLUME_KEY: the menu's SHIFT+ / SHIFT- step this one setting, menuctl.cc)

static const RegWrite reset_writes[] = { { AM_CPU_CFG, 0x00 }, { AM_IDE_CFG, 0x21 } };

static const char *const KS_KEY = "Kickstart file (at reload)";

static const WindowMediaSpec floppies = {
    "DF", 4, AM_W_ADF, AM_ADF_STRIDE, AM_ADF_SIZE, AM_FLOPPY_MOUNT, AM_FLOPPY_STRIDE, AM_ADF_TRACK_BYTES, AM_ADF_TRACKS,
    AM_DLOG_STATUS, AM_DLOG_TRACK, AM_DLOG_DRIVE, AM_DLOG_POP, 1000, 5000,
};
static const SectorMediaSpec hard_disks = {
    "HD", 3, AM_HDF_MOUNT, AM_HDF_STRIDE, AM_FEAT, DRV_ident_features_hdf_sect_MASK, AM_MBOX_STATUS, AM_MBOX_LBA, AM_MBOX_DONE, AM_W_STAGE, 1000,
    0xF0,                                        // T317 H2: MBOX_STATUS b7:4 is the request's tag, DONE carries it back (amiga_regs.v)
};
static const RawKeySpec rawkeys = { AM_RAWKEY, amk_hid, (uint8_t)sizeof(amk_hid), amk_mod, AMK_CAPS_USAGE, AMK_CAPS_CODE };   // T141
static const MouseSinkSpec mouse = { AM_MOUSE_DX, AM_MOUSE_DY, AM_MOUSE_BTN, 4000, 127, 2, MOUSE_COUNTERS };
// T346: the crop window does not follow the display window (CoreDesc::fbwin is null): the frame writer keeps the window of the power-up, as the A500's. Where in the frame it begins: look_place.

static const OpBind df0[] = { B_INT("slot", 0) }, df1[] = { B_INT("slot", 1) }, df2[] = { B_INT("slot", 2) }, df3[] = { B_INT("slot", 3) };
static const OpBind hd0[] = { B_INT("unit", 0) }, hd1[] = { B_INT("unit", 1) }, hd2[] = { B_INT("unit", 2) };
static const OpBind mdf0[] = { B_FILE("path"), B_INT("slot", 0) }, mdf1[] = { B_FILE("path"), B_INT("slot", 1) },
                    mdf2[] = { B_FILE("path"), B_INT("slot", 2) }, mdf3[] = { B_FILE("path"), B_INT("slot", 3) };
static const OpBind mhd0[] = { B_FILE("path"), B_INT("unit", 0) }, mhd1[] = { B_FILE("path"), B_INT("unit", 1) }, mhd2[] = { B_FILE("path"), B_INT("unit", 2) };

static const OpBind new_hdf[] = { B_TEXT("path") };                      // T343: "<folder>/<name and size>"
static const OpBind new_adf[] = { B_TEXT("path"), B_STR("format", "adf"), B_STR("name", "") };
// T128: a folder as a hard disk. The menu asks for the folder (the browser of a Create task), then for the size in GB; the text it hands over is "<folder>/<GB>".
static const OpBind mfold0[] = { B_TEXT("path"), B_INT("unit", 0) }, mfold1[] = { B_TEXT("path"), B_INT("unit", 1) }, mfold2[] = { B_TEXT("path"), B_INT("unit", 2) };

static const Task tasks[] = {
    { "Reset Amiga",             "machine.cold_reset",  0, 0,    true },      // reloads the Kickstart when the choice names another file
    { "Reload Kickstart, Reset", "machine.reload_roms", 0, 0,    true },
    { "Eject DF0", "window.eject",  df0, 1, false }, { "Eject DF1", "window.eject", df1, 1, false },
    { "Eject DF2", "window.eject",  df2, 1, false }, { "Eject DF3", "window.eject", df3, 1, false },
    { "Eject HD0", "sectors.eject", hd0, 1, false }, { "Eject HD1", "sectors.eject", hd1, 1, false }, { "Eject HD2", "sectors.eject", hd2, 1, false },
    { "Create blank ADF", "disk.create", new_adf, 3, false, "Name of the new ADF", "disk.suggest.adf", true },
    { "Create blank HDF", "amiga.create_hdf", new_hdf, 1, false, "Name and size of the new HDF", "amiga.suggest.hdf", true },   // T343
    { "Mount folder as HD0", "sectors.mount_folder", mfold0, 2, false, "Size of the disk in GB", "sectors.folder.offer", true, "Use this folder" },
    { "Mount folder as HD1", "sectors.mount_folder", mfold1, 2, false, "Size of the disk in GB", "sectors.folder.offer", true, "Use this folder" },
    { "Mount folder as HD2", "sectors.mount_folder", mfold2, 2, false, "Size of the disk in GB", "sectors.folder.offer", true, "Use this folder" },
    { "Insert driver disk", "amiga.share_disk", 0, 0, false, 0, 0, false, 0, "machine" },   // T362: below the settings of F5
    { "Map buttons, port 2", "menu.pad_map_port", 0, 0, false, 0, 0, false, 0, "input" },   // T225 D3: a task (shown on the Input tab, T226), not a setting: it opens a dialog
};

static const OpBind rdf0[] = { B_FILE("path") };
static const FileAction adf_actions[] = {
    { "Mount DF0", "window.mount", mdf0, 2, false }, { "Mount DF0 and reset", "amiga.mount_reset", rdf0, 1, true },
    { "Mount DF1", "window.mount", mdf1, 2, false },
    { "Mount DF2", "window.mount", mdf2, 2, false }, { "Mount DF3", "window.mount", mdf3, 2, false },
};
static const FileAction hdf_actions[] = {
    { "Mount HD0", "sectors.mount", mhd0, 2, false }, { "Mount HD1", "sectors.mount", mhd1, 2, false }, { "Mount HD2", "sectors.mount", mhd2, 2, false },
};
static const FileType filetypes[] = { { ".adf", adf_actions, 5 }, { ".hdf", hdf_actions, 3 } };

static const MediaSlot media[] = {
    // T212 D5: name, state, eject, group, the types and the action that mounts them, the tasks of an empty / a mounted slot
    { "DF0", "amiga.df0.image", "window.eject", df0, 1, 0, ".adf", "Mount DF0", "Create blank ADF", 0 },
    { "DF1", "amiga.df1.image", "window.eject", df1, 1, 0, ".adf", "Mount DF1", "Create blank ADF", 0 },
    { "DF2", "amiga.df2.image", "window.eject", df2, 1, 0, ".adf", "Mount DF2", "Create blank ADF", 0 },
    { "DF3", "amiga.df3.image", "window.eject", df3, 1, 0, ".adf", "Mount DF3", "Create blank ADF", 0 },
    { "HD0", "amiga.hd0.image", "sectors.eject", hd0, 1, 0, ".hdf", "Mount HD0", "Mount folder as HD0,Create blank HDF", "Mount folder as HD0" },
    { "HD1", "amiga.hd1.image", "sectors.eject", hd1, 1, 0, ".hdf", "Mount HD1", "Mount folder as HD1,Create blank HDF", "Mount folder as HD1" },
    { "HD2", "amiga.hd2.image", "sectors.eject", hd2, 1, 0, ".hdf", "Mount HD2", "Mount folder as HD2,Create blank HDF", "Mount folder as HD2" },
};

// The contributor: the names of the slots as state values. Nothing else is the core's own.
// The service: the media engines, and every 10 s one console line with the audio and catch-up counters (STAT_SEL 8-11, FEATURES b1/b2)
// while the machine runs - the old Amiga application printed them; the A1200 board run of 2026-10-24 had no sound and nothing to read.
static uint32_t am_stat(CoreCtx *c, uint8_t sel)
{
    c->io->wr(AM_STAT_SEL, sel);
    return (uint32_t)c->io->rd(AM_STAT_VAL) | ((uint32_t)c->io->rd(AM_STAT_VAL + 1) << 8) | ((uint32_t)c->io->rd(AM_STAT_VAL + 2) << 16) |
           ((uint32_t)c->io->rd(AM_STAT_VAL + 3) << 24);
}

// ---- the picture's place (T346) -------------------------------------------------------------------------------------------------------------------------
// The layer shows all 540 rows (270 lines); in PAL the frame writer's window has two places, chosen by LACE_CFG b2 (`early`): lines 37..306 of the frame, a screen of 256 lines (44..299) in
// the middle, or lines 12..281, a screen of 200 lines (44..243) in the middle. What is around the screen is the Amiga's own border in both.
// When it moves, as WinUAE's smart centring: the place is chosen for the screen that is there after a reset and when the menu closes. After that it stays; it moves once more only when the lines
// 12..281 would cut a screen off at its end. It never goes back by itself, so a demo that changes its window does not move the picture to and fro.
// An NTSC frame has 462 rows and one place, a doubled mode (T344, STATUS b7) 540: the gateware places the picture.
static const uint32_t NTSC_ROWS = 462;
static const uint32_t EARLY_END = 282;               // the line after the last one of the early place
static const uint32_t MID_X2 = 319;                  // twice the line in the middle between the middles of the two places (147 and 172)
static const uint32_t LOOK_MS = 100;
static const uint8_t CENTRE_LOOKS = 10, CUT_LOOKS = 3;   // looks in a row with the same answer: a second to choose the place, 0.3 s when a screen is cut off
static const uint32_t HELD_MS = 150;                 // no poll for this long: the machine was held for the menu (Freeze: no poll runs then, desc.h poll_when_frozen)
static const uint8_t HELD_FRAMES = 2;                // a machine that ran for HELD_MS made seven
static bool g_ntsc, g_dbl, g_early, g_centre = true, g_menu;
static uint32_t g_poll_end;                          // when the last poll ended,
static uint8_t g_poll_seq;                           // and the frame that was the newest then: a held machine makes no frame, a poll that only waited for the lock finds newer ones
static uint8_t g_look_n;
static bool g_look_early;
static uint32_t g_look;
static void show_rows(CoreCtx *c)
{
    if (c->video && !crop_in_force()) {            // a crop (amiga_crop.cc) sets the layer's view and layout itself
        const uint32_t h = g_ntsc && !g_dbl ? NTSC_ROWS : c->desc->video.h;
        if (c->video->view_h() != h || c->video->view_w() != c->desc->video.w) {
            c->video->set_view(c->desc->video.w, h);
        }
    }
}

// b2 beside the Interlace setting's bits (its binding writes the whole byte: the bit is put back at the next poll)
static void write_place(CoreCtx *c)
{
    const uint8_t v = c->io->rd(AM_LACE_CFG), want = g_early && !g_ntsc && !g_dbl && !crop_holds_early() ? AM_LACE_EARLY : 0;   // T364: with a crop table the bit stays 0: it changes the vertical blanking and with it the screen mode's key
    if ((v & AM_LACE_EARLY) != want) {
        c->io->wr(AM_LACE_CFG, (uint8_t)((v & ~AM_LACE_EARLY) | want));
    }
}

static void centre_picture(void)
{
    g_centre = true;
    g_look_n = 0;
}

static uint32_t diw_v(CoreCtx *c)
{
    return (uint32_t)c->io->rd(AM_DIW_V) | (uint32_t)c->io->rd(AM_DIW_V + 1) << 8 | (uint32_t)c->io->rd(AM_DIW_V + 2) << 16 | (uint32_t)c->io->rd(AM_DIW_V + 3) << 24;
}

static void look_place(CoreCtx *c)
{
    const uint8_t st = c->io->rd(AM_STATUS);
    const bool dbl = (st & AM_ST_DBL) != 0;
    if (dbl != g_dbl) {
        g_dbl = dbl;
        show_rows(c);
    }
    const uint32_t now = c->io->now_ms();
    if ((g_menu && !c->menu_open) || (now - g_poll_end >= HELD_MS && (uint8_t)(c->io->rd(AM_FRAME_SEQ) - g_poll_seq) <= HELD_FRAMES) || (st & AM_ST_RESET)) {   // the menu closed, or the machine is in reset (the reset keys): the picture is centred for the screen that is there
        centre_picture();
    }
    g_menu = c->menu_open;
    write_place(c);
    if (g_ntsc || g_dbl || c->menu_open || crop_holds_early() || now - g_look < LOOK_MS) {
        return;
    }
    g_look = now;
    const uint32_t v = diw_v(c), start = v & 0xFFFF, stop = v >> 16;
    if (v != diw_v(c) || stop <= start) {            // it changed while it was read, or there is none: no look
        return;
    }
    if (!g_centre && (!g_early || stop <= EARLY_END)) {
        g_look_n = 0;                                // the screen is all to be seen: the picture stays
        return;
    }
    const bool early = g_centre && stop <= EARLY_END && start + stop < MID_X2;
    if (g_look_n == 0 || early != g_look_early) {
        g_look_early = early;
        g_look_n = 0;
    }
    if (++g_look_n >= (g_centre && (early || !g_early) ? CENTRE_LOOKS : CUT_LOOKS)) {
        g_early = early;
        g_centre = false;
        g_look_n = 0;
        write_place(c);
    }
}

// T362: the shared folder's window, its bell and the machine's reset bit (amiga_share.cc)
static const ShareSpec share_spec = { AM_SHARE_WIN, AM_SHARE_STATUS, AM_SHARE_ACK, AM_SHARE_REPLY, AM_STATUS, AM_ST_RESET };
#define SHARE_KEY "Shared folder"
static const char *const share_text[] = { " ", "Not set" };         // a folder row (Setting::kind 4): the default (a blank stands for none), and what the row shows while it is empty
static const ArgSpec share_arg[] = { ARG_INT("value", -2000, 2000) };
static int op_share_apply(CoreCtx *c, const OpArgs &, OpOut &)      // the row's text is the folder; empty: nothing is shared
{
    const int i = c->settings ? c->settings->find(SHARE_KEY) : -1;
    share_set_folder(c, i >= 0 ? c->settings->text(i) : "");
    return OPE_OK;
}

// T362: "Insert driver disk": share-disk/Shared folder.adf in the core's own folder, made from the packed disk in the running .cor (record 8, tools/share_disk.py), goes into the first empty drive that is
// switched on; the machine runs on, so a Workbench shows it as any disk put in. The copy of the packed disk that the start of the core puts on the card (share-disk/disk.bin) is not read: it is written only
// when it is missing, so after an update it is the old one (T388). A dialog says which drive it is and what comes next (from a task of its own, coredlg.h: a notice waits for OK).
static char g_disk_text[200];
static CoreDialogs *g_disk_dlg;
static void disk_notice(void *) { g_disk_dlg->notice("Shared folder", g_disk_text); }
static int disk_said(CoreCtx *c, int n, OpOut &o)
{
    snprintf(o.msg, o.msglen, "The driver disk is in DF%d", n);
    snprintf(g_disk_text, sizeof(g_disk_text), "The driver disk is in DF%d. Close the menu, open the disk \"Shared folder\" on the Workbench and double-click Install.", n);
    if (c->dialogs && c->menu_open) {
        g_disk_dlg = c->dialogs;
        g_disk_dlg->spawn(disk_notice, 0);
    }
    return OPE_OK;
}
static bool disk_in_drive(CoreCtx *c, int i, const uint8_t *pk, uint32_t n)       // what the Amiga reads there is this disk
{
    uint8_t want[1024], have[1024];
    for (uint32_t o = 0; o < SHARE_DISK_BYTES; o += sizeof(want)) {
        c->io->ddr_read(AM_W_ADF + i * AM_ADF_STRIDE + o, have, sizeof(have));
        if (!share_disk_part(pk, n, o, want, sizeof(want)) || memcmp(want, have, sizeof(want))) {
            return false;
        }
    }
    return true;
}
static int share_disk_insert(CoreCtx *c, const uint8_t *pk, uint32_t size, OpOut &o)
{
    static const char disk[] = "Shared folder.adf";
    char path[FS_PATH_MAX], dir[FS_PATH_MAX];
    if (!corefolder_sub(c->cor_path, "share-disk", dir, sizeof(dir)) || strlen(dir) + 1 + sizeof(disk) > sizeof(path)) {
        snprintf(o.msg, o.msglen, "This start has no core folder, and the driver disk lies there");
        return OPE_FAILED;
    }
    snprintf(path, sizeof(path), "%s/%s", dir, disk);
    const int drives = ((c->io->rd(AM_FLOPPY_CFG) >> 2) & 3) + 1;
    int n = 0;
    while (n < drives && (!win_name(c, n) || strncmp(win_name(c, n), disk, sizeof(disk) - 1))) {
        n++;
    }
    if (n < drives) {
        if (disk_in_drive(c, n, pk, size)) {
            return disk_said(c, n, o);
        }
        if (win_eject(c, n, o.msg, o.msglen)) {                       // of an older core, or written to: a new one takes its place
            return OPE_FAILED;
        }
    } else {
        for (n = 0; n < drives && win_name(c, n); n++) { }
    }
    if (n == drives) {
        snprintf(o.msg, o.msglen, drives == 1 ? "DF0 is in use: eject its disk first" : "DF0 to DF%d are in use: eject one of the disks first", drives - 1);
        return OPE_FAILED;
    }
    c->fs->mkdir(dir);
    if (!share_disk_make(c->fs, pk, size, path)) {
        snprintf(o.msg, o.msglen, "The driver disk cannot be written to %s: is the medium full or read only?", dir);
        return OPE_FAILED;
    }
#ifdef WIN_MOUNT_RO                                                  // SDK 0.8.2: what the Amiga writes to it never reaches the file, and it is not in its drive again after a restart
    const int rc = win_mount_ro(c, n, path, o.msg, o.msglen);
#else
    const int rc = win_mount(c, n, path, o.msg, o.msglen);
#endif
    return rc ? OPE_FAILED : disk_said(c, n, o);
}
static int op_share_disk(CoreCtx *c, const OpArgs &, OpOut &o)
{
    uint8_t *pk = (uint8_t *)malloc(INST_FILE_MAX);
    const int n = pk ? core_file_from_cor(c, "share-disk/disk.bin", pk, INST_FILE_MAX) : -1;      // the .cor's SHA-256 is checked
    int rc = OPE_FAILED;
    if (n > 0) {
        rc = share_disk_insert(c, pk, (uint32_t)n, o);
    } else {
        snprintf(o.msg, o.msglen, "The driver disk cannot be read from the core's file %s: is its stick or card there?", c->cor_path);
    }
    free(pk);
    return rc;
}

// T364: MiSTer's crop (amiga_crop.cc): the window registers, the screen mode (STAT_SEL 12) and the bits it needs of STATUS
static const CropSpec crop_spec = { AM_FEAT, AM_FEAT_CROP, AM_STAT_SEL, AM_STAT_VAL, AM_STATUS, AM_ST_DBL, AM_ST_RESET, AM_FB_SKIP_X, AM_FB_SKIP_Y, AM_FB_CROP_MODE, AM_FB_COLS, AM_FB_LINES };
#define CROP_KEY "MiSTer crop"
static const char *const crop_names[] = { "Off", "On" };
static const ArgSpec crop_arg[] = { ARG_INT("value", 0, 1) };
static int op_crop_apply(CoreCtx *c, const OpArgs &a, OpOut &)
{
    crop_set(c, a.i(0));
    return OPE_OK;
}

static int op_am_poll(CoreCtx *c, const OpArgs &, OpOut &o)
{
    static uint32_t last;
    uint32_t crop_gen;
    const uint8_t *crop = share_crop_table(c, &crop_gen);
    if (crop_poll(c, crop_spec, crop, crop_gen) & CROP_EVT_RELEASED) {
        show_rows(c);                                       // the whole picture is back: NTSC's 462 rows again
    }
    look_place(c);
    o.more = engines_poll(c);
    o.more = share_poll(c, share_spec) || o.more;           // the same loop as the sectors: a request is served as soon as the bell is seen, and the loop stays hot for the next
    uint32_t now = c->io->now_ms();
    if (c->started && !c->frozen && now - last >= 10000) {
        last = now;
        uint8_t feat = c->io->rd(AM_FEAT);
        // T188 S1/S2: the core's frame counter (amiga_regs 0x2A, 16 bit) and the HDMI output's (pix_layer n_frames, b31:16 of its 0xA4 status), read
        // back to back with the clock, for tools/t188_measure.py (f_core, f_out, the beat); both wrap at 65536
        uint32_t fc = (uint32_t)c->io->rd(AM_FRAMES) | ((uint32_t)c->io->rd(AM_FRAMES + 1) << 8);
        uint32_t fo = (uint32_t)c->io->rd(PX_NFRAMES) | ((uint32_t)c->io->rd(PX_NFRAMES + 1) << 8);
        printf("[amiga] frames core %u out %u at %u ms\n", (unsigned)fc, (unsigned)fo, (unsigned)now);
        if (feat & DRV_ident_features_audio_kpi_MASK) {
            uint32_t ou = am_stat(c, 8), mm = am_stat(c, 9), fill = am_stat(c, 10), cu = (feat & DRV_ident_features_catchup_kpi_MASK) ? am_stat(c, 11) : 0;
            printf("[amiga] audio over %u under %u, fill now %u min %u max %u (target 480), catch-up lost %u ticks, deepest debt %u\n",
                   (unsigned)(ou >> 16), (unsigned)(ou & 0xFFFF), (unsigned)(fill & 0x7FF), (unsigned)(mm & 0x7FF), (unsigned)((mm >> 16) & 0x7FF),
                   (unsigned)(cu >> 16), (unsigned)(cu & 0xFFF));
        }
    }
    g_poll_end = c->io->now_ms();
    g_poll_seq = c->io->rd(AM_FRAME_SEQ);
    return OPE_OK;
}

// T206: "Mount DF0 and reset" - the disk goes into DF0 and the machine is reset, so the Kickstart boots from it (the Kickstart asks DF0 for a bootable disk
// at start). The mount is the base's (window.mount); the reset is boot_cold_reset, as the menu's Reset (it reloads the Kickstart when the choice names another file).
static int op_mount_reset(CoreCtx *c, const OpArgs &a, OpOut &o)
{
    if (win_mount(c, 0, a.s(0), o.msg, o.msglen)) {
        return OPE_FAILED;
    }
    return boot_cold_reset(c, o.msg, o.msglen) ? OPE_FAILED : OPE_OK;
}
static const ArgSpec mount_reset_arg[] = { ARG_PATH("path") };

// ---- T316 P1: the machine's video standard ---------------------------------------------------------------------------------------------------------
// minimig.v takes CHIPSET_CFG b1 (ntsc) only while the machine is in reset. The row is a reset row after the Chipset row: at a start and a cold reset the Chipset
// row commits CHIPSET_CFG first (regset_commit writes the whole byte, b1 as 0), then this operation sets b1 in the byte the register holds. The Picture's family
// follows the standard (picture_set_system), as pet.set_hz, and so do the rows the layer shows (show_rows).
enum { SYSMODE_PAL = 0, SYSMODE_NTSC };
static const char *const sysmode_names[] = { "PAL", "NTSC" };
static int op_sysmode(CoreCtx *c, const OpArgs &a, OpOut &)
{
    const bool ntsc = a.i(0) == SYSMODE_NTSC;
    const uint8_t v = c->io->rd(AM_CHIPSET_CFG);
    c->io->wr(AM_CHIPSET_CFG, (uint8_t)((v & ~AM_CHS_NTSC) | (ntsc ? AM_CHS_NTSC : 0)));
    picture_set_system(c, ntsc ? VID_SYS_NTSC60 : VID_SYS_PAL50);   // T316 P2: the HDMI moves only to a row of the Picture list (picture_rows: row 5 = 1280 x 1024 at 50 Hz)
    g_ntsc = ntsc;
    show_rows(c);
    centre_picture();                               // this row runs at every start and cold reset
    return OPE_OK;
}
static const ArgSpec sysmode_arg[] = { ARG_INT("value", 0, 1) };

// ---- T225: a USB gamepad as game port 2 ---------------------------------------------------------------------------------------------------
// The register word (AM_PAD2_WORD) is the pad service's word: bit n = button n of pad2_btn_names, the first 5 (joystick, one button), 6 (two buttons) or
// all 11 (CD32) of them by target. The service keeps one map per pad (VID:PID, pad.h by_id); the target type is stored with it.
static const char *const pad2_btn_names[11] = { "Up", "Down", "Left", "Right", "Fire (Red)", "Button 2 (Blue)", "Green", "Yellow", "Play", "Reverse (L)", "Forward (R)" };
static const uint8_t pad2_def[11] = { PAD_SRC_UP, PAD_SRC_DOWN, PAD_SRC_LEFT, PAD_SRC_RIGHT, PAD_D3_BOTTOM, PAD_D3_RIGHT, PAD_D3_LEFT, PAD_D3_TOP, PAD_D3_START, PAD_D3_L, PAD_D3_R };
static const uint8_t pad2_count[3] = { 5, 6, 11 };
static void pad2_loaded(CoreCtx *c, int type);
static const PadSpec pad2_spec = { { AM_PAD2_WORD, 0 }, 11, pad2_btn_names, pad2_def, 1, pad2_loaded };
static int g_pad2_on, g_pad2_type;

// The gateware's mode and the service's target from the two settings. A gateware without the registers (FEAT b5) is left alone.
static void pad2_apply(CoreCtx *c)
{
    pad_ensure(c);
    pad_set_target(g_pad2_type, pad2_count[g_pad2_type]);
    if (c->io->rd(AM_FEAT) & AM_FEAT_PAD2) {
        c->io->wr(AM_PAD2_MODE, (uint8_t)(g_pad2_on ? g_pad2_type + 1 : 0));
    }
}

static int op_pad2_on(CoreCtx *c, const OpArgs &a, OpOut &) { g_pad2_on = a.i(0); pad2_apply(c); return OPE_OK; }
static int op_pad2_type(CoreCtx *c, const OpArgs &a, OpOut &) { g_pad2_type = a.i(0); pad2_apply(c); return OPE_OK; }
static const ArgSpec pad2_on_arg[] = { ARG_INT("value", 0, 1) };
static const ArgSpec pad2_type_arg[] = { ARG_INT("value", 0, 2) };

// A pad with a stored map came: the target type stored with it is the setting's now.
static void pad2_loaded(CoreCtx *c, int type)
{
    if (type < 0 || type > 2) {
        return;
    }
    int i = c->settings ? c->settings->find("Port 2 acts as") : -1;
    if (i >= 0) {
        c->settings->set(i, type);
    }
    g_pad2_type = type;
    pad2_apply(c);
}

static const MemMap amiga_mem = { 0, 0, false, "The Amiga's chip and slow RAM are the core's own SDRAM; no window of the application reaches them" };

static void amiga_register(OpRegistry &r)
{
#ifdef SEC_RDB_CHAIN
    sec_set_rdb_chain(true);                                        // SDK 0.8.2: HD1 and HD2 are found behind an HD0 whose RDB says that it is the last disk (amitools writes every image so)
#endif
    r.contributor("amiga");
    MEM_OPS(r, amiga_mem, 0xFFFFFF);
    r.add_op("amiga.poll", 0, 0, op_am_poll);
    r.add_op("amiga.share_apply", share_arg, 1, op_share_apply);          // T362
    r.add_op("amiga.share_disk", 0, 0, op_share_disk);
    r.add_op("amiga.crop_apply", crop_arg, 1, op_crop_apply);            // T364
    r.add_op("amiga.mount_reset", mount_reset_arg, 1, op_mount_reset);
    r.add_op("amiga.set_sysmode", sysmode_arg, 1, op_sysmode);      // T316 P1
    r.add_op("amiga.pad2_on", pad2_on_arg, 1, op_pad2_on);          // T225
    r.add_op("amiga.pad2_type", pad2_type_arg, 1, op_pad2_type);
    r.add_state("amiga.df0.image", win_state<0>);
    r.add_state("amiga.df1.image", win_state<1>);
    r.add_state("amiga.df2.image", win_state<2>);
    r.add_state("amiga.df3.image", win_state<3>);
    r.add_state("amiga.hd0.image", sec_state<0>);
    r.add_state("amiga.hd1.image", sec_state<1>);
    r.add_state("amiga.hd2.image", sec_state<2>);
    newhdf_register(r);                                             // T343
    newdisk_register(r);
}

// T191: the clock's time. The gateware keeps it until the bitstream is loaded again (RTC_STAT b0), so a core that is reset does not get it again and
// SetClock's time stays; the board's clock, or without one the fixed date of the ZX Next application plus the uptime, goes in as 13 nibbles.
static uint8_t rtc_dow(unsigned y, unsigned m, unsigned d)                  // 0 = Sunday
{
    static const uint8_t mt[12] = { 0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4 };
    unsigned yy = m < 3 ? y - 1 : y;
    return (uint8_t)((yy + yy / 4 - yy / 100 + yy / 400 + mt[m - 1] + d) % 7);
}

static void rtc_nibble(CoreCtx *c, uint8_t idx, uint8_t v)
{
    c->io->wr(AM_RTC_VAL, v & 15);
    c->io->wr(AM_RTC_IDX, idx);
}

static void rtc_load(CoreCtx *c)
{
    if (!(c->io->rd(AM_RTC_EN) & 1) || (c->io->rd(AM_RTC_STAT) & 1)) {
        return;
    }
    uint8_t t[6];                                  // year 0-99, month, day, hour, minute, second
    if (!c->io->wall_time(t)) {
        uint32_t s = c->io->now_ms() / 1000;
        t[0] = 26; t[1] = 1; t[2] = 1; t[3] = (uint8_t)((s / 3600) % 24); t[4] = (uint8_t)((s / 60) % 60); t[5] = (uint8_t)(s % 60);
    }
    unsigned m = (t[1] >= 1 && t[1] <= 12) ? t[1] : 1, d = t[2] ? t[2] : 1;
    uint8_t n[13] = { (uint8_t)(t[5] % 10), (uint8_t)(t[5] / 10 % 6), (uint8_t)(t[4] % 10), (uint8_t)(t[4] / 10 % 6), (uint8_t)(t[3] % 10), (uint8_t)(t[3] / 10 % 3),
                      (uint8_t)(d % 10), (uint8_t)(d / 10 % 4), (uint8_t)(m % 10), (uint8_t)(m / 10), (uint8_t)(t[0] % 10), (uint8_t)(t[0] / 10 % 10),
                      rtc_dow(2000u + t[0], m, d) };
    rtc_nibble(c, 14, 1);                          // no tick while the nibbles go in
    for (uint8_t i = 0; i < 13; i++) {
        rtc_nibble(c, i, n[i]);
    }
    rtc_nibble(c, 15, 0);                          // the second starts now; LOADED
    rtc_nibble(c, 14, 0);
}

// Hold: the disks are made consistent in their files, the machine is held (CTRL b0 flushes its cache), the images are announced again.
static int am_init(CoreCtx *c, char *, int)
{
    engines_before_hold(c);
    share_reset(c);                              // T362: the Amiga's driver starts again: no file stays open, no lock stays
    c->io->wr(AM_CTRL, AM_HOLD);
    c->io->mode_reset(true);
    engines_after_hold(c);
    return 0;
}

#if AM_W_ROM != HDROM_KICK
#error "amiga_hdrom.h and the registers' header name two places of the Kickstart"
#endif
static int am_release(CoreCtx *c, char *, int)
{
    sec_sync_all(c);                             // a folder disk is on its medium before the machine reads it again (T128 D5)
    hdrom_load(c);                               // T370: $F00000 for the Kickstart that is in now, whatever loaded it
    rtc_load(c);
    c->io->wr(AM_CTRL, 0);
    c->io->mode_reset(false);
    return 0;
}

static const char *const caps[] = { "floppy", "hdf", "mouse", "pad" };

// ---- the record, built from the common part and the override list ------------------------------------------------------------------
static Setting g_settings[1][18];
static RomSetLabels g_labels[1];
static RomSetSpec g_romset[1];

static CoreDesc make(int v)
{
    const AmigaVariant &a = variants[v];
    RomSetLabels &l = g_labels[v];
    snprintf(l.text[0], ROMSET_NAME, "%s", a.auto_label);
    for (int i = 1; i <= ROMSET_MAX; i++) {
        strcpy(l.text[i], "-");
    }
    for (int i = 0; i <= ROMSET_MAX; i++) {
        l.item[i] = l.text[i];
    }
    RomSetSpec &rs = g_romset[v];
    rs = RomSetSpec();
    rs.role = "Kickstart";
    rs.ext = ".rom";
    rs.sizes[0] = 262144;
    rs.sizes[1] = 524288;
    rs.size_text = "256K or 512K";
    rs.example = "kick13.rom";
    rs.max = ROMSET_MAX;
    rs.choice_key = KS_KEY;
    rs.labels = &l;
    rs.auto_label = a.auto_label;
    rs.want = a.want;
    rs.version = ks_header_version;
    rs.pick = ks_pick;
    rs.head_bytes = KS_HEAD;
    rs.window_off = AM_W_ROM;
    rs.mirror_size = 262144;                     // a 256 KB ROM twice: at +0x780000 and +0x7C0000
    rs.mirror_stride = 0x40000;
    rs.clear_below = AM_W_ROM;
    Setting *s = g_settings[v];
    s[0] = Setting{ KS_KEY, l.item, ROMSET_MAX + 1, 0, WHEN_RESET, 0, 0, 0, 0, 0, 0, "Kickstart file" };
    s[1] = Setting{ "Chip RAM (at next reset)", chip_names, 4, a.chip_def, WHEN_RESET, 0, &b_chip, 0, 0, 0, 0, "Chip RAM" };
    s[2] = Setting{ "Slow RAM (at next reset)", slow_names, 4, a.slow_def, WHEN_RESET, 0, &b_slow, 0, 0, 0, 0, "Slow RAM" };
    s[3] = Setting{ "Fast RAM (at next reset)", a.fast_names, a.nfast, 0, WHEN_RESET, 0, &b_fast, 0, 0, 0, 0, "Fast RAM" };
    s[4] = Setting{ "Chipset (at next reset)", a.chipset_names, a.nchipset, a.chipset_def, WHEN_RESET, 0, &b_chipset, 0, 0, 0, 0, "Chipset" };
    s[5] = Setting{ "System Mode", sysmode_names, 2, SYSMODE_PAL, WHEN_RESET, "amiga.set_sysmode" };   // T316 P1: after the Chipset row (its commit clears b1)
    s[6] = Setting{ "Floppy drives (at next reset)", floppy_names, 4, 1, WHEN_RESET, 0, &b_nfl, 0, 0, 0, 0, "Floppy drives" };
    s[7] = Setting{ "Floppy write protect (next reset)", no_yes, 2, 0, WHEN_RESET, 0, &b_fwp, 0, 0, 0, 0, "Floppy write protect" };
    s[8] = Setting{ "Real-time clock (at next reset)", rtc_names, 2, 0, WHEN_RESET, 0, &b_rtc, 0, 0, 0, 0, "Real-time clock" };   // T191
    s[9] = Setting{ "Joystick ports", joy_names, 2, 0, WHEN_LIVE, 0, &b_joy, 0, "input" };
    s[10] = Setting{ "Interlace", lace_names, 3, 2, WHEN_LIVE, 0, &b_lace, 0, "video" };   // T270 D4, D12
    int ns = 11;
    // g_settings holds 18 rows and is full since T364: a row more without a bigger array traps here (descgen and keywalk build every variant)
    auto add = [&](const Setting &x) { if (ns >= (int)(sizeof g_settings[0] / sizeof g_settings[0][0])) __builtin_trap(); s[ns++] = x; };
    if (a.led_load) {                            // T159: applied by the base operation led.load (engines.cc); the selector write is ledload.cc
        add(Setting{ "LED Load Indicator", led_names, 2, 0, WHEN_LIVE, "led.load", 0 });
    }

    add(Setting{ SHARE_KEY, share_text, 2, 0, WHEN_LIVE, "amiga.share_apply", 0, 60, 0, 4 });   // T362: the folder the Amiga's driver shows as the volume Shared:
    add(Setting{ CROP_KEY, crop_names, 2, 1, WHEN_LIVE, "amiga.crop_apply", 0, 0, "video" });     // T364: MiSTer's crop; the F5 Video page, below Picture (desc.toml [[place]])

    // T190: the mouse's scaling, applied by the base operations mouse.sens (the value is the sensitivity itself: base 1) and mouse.accel
    add(Setting{ "Mouse Sensitivity", mouse_sens_names, 16, 7, WHEN_LIVE, "mouse.sens", 0, 1, "input", 0, 0, "Mouse sensitivity" });
    add(Setting{ "Mouse Acceleration", mouse_acc_names, 2, 0, WHEN_LIVE, "mouse.accel", 0, 0, "input", 0, 0, "Mouse acceleration" });

    // T225: a USB gamepad as game port 2 (Input tab): On = port 2 comes from the pad only (D1), the type is what the Amiga sees, the task "Map buttons, port 2" opens the dialog; T273 D1: after the mouse rows, next to the task
    add(Setting{ "Map port 2 to USB controller", pad2_names, 2, 0, WHEN_LIVE, "amiga.pad2_on", 0, 0, "input", 0, 0 });
    add(Setting{ "Port 2 acts as", pad2_type_names, 3, 0, WHEN_LIVE, "amiga.pad2_type", 0, 0, "input", 0, 0, 0 });

    CoreDesc d;
    memset(&d, 0, sizeof(d));
    memcpy(d.id, "AMIG", 4);                     // the gateware's ID word
    d.cor_name = a.cor_name;
    d.title = a.title;
    d.short_title = a.short_title;
    d.folder = "amiga";                          // roms/amiga: the Kickstarts are the same files as the Amiga 500's
    d.store = a.store;
    d.min_contract = 1;
    d.settings = s; d.nsettings = ns;
    d.tasks = tasks; d.ntasks = 16;
    d.filetypes = filetypes; d.nfiletypes = 2;
    d.media = media; d.nmedia = 7;
    d.machine_info = "Chipset,Chip RAM,Slow RAM,Fast RAM";
    // 720 x 540 at scale 2 on 1920 x 1080; the three buffers are gateware parameters (FB_BUFS, FB_BYTE0): no FB_BASE / FB_STRIDE register
    d.video = { 720, 540, 2, 240, 0, 0x01000000u + AM_W_FB, 0x100000u, 3, AM_FB_LATEST, AM_FRAME_SEQ, 0, 0, 2 };
    if (a.rgb32) {                               // T136 D3: outside the window (the application cannot clear them: Video::init skips them)
        d.video.fb_base = AM_FB32_ADDR; d.video.fb_stride = AM_FB32_STRIDE; d.video.bpp = 4;
    }
    d.freeze = { AM_STATUS, AM_ST_PAUSED, 200, false };
    d.init = am_init;
    d.release = am_release;
    d.media_flush = share_media_flush;
    d.media_pending = share_media_pending;
    d.reset_ms = 20;
    d.service_op = "amiga.poll";                 // media.poll plus the audio KPI line
    d.service_period_ms = 5;                     // an open menu is Freeze (Alex, 2026-10-20): the machine is held and no poll runs
    d.register_ops = amiga_register;
    d.caps = caps; d.ncaps = 4;
    d.id_shared = true;
    d.id_feat_reg = AM_FEAT; d.id_feat_mask = AM_FEAT_FBWIN; d.id_feat_val = a.fbwin ? AM_FEAT_FBWIN : 0;   // T115 D9: a .cfw has no bundle name
    d.core_id = a.core_id;
    d.report_regs = report_regs; d.nreport_regs = (int)(sizeof(report_regs) / sizeof(report_regs[0]));
    d.reset_writes = reset_writes; d.nreset_writes = 2;
    d.romset = &rs;
    d.window_media = &floppies;
    d.sector_media = &hard_disks;
    d.mouse = &mouse;
    d.pad = &pad2_spec;                        // T225
    d.rawkeys = a.usbkeys ? &rawkeys : 0;
    d.hotkeys = &hk_amiga;                     // T181: the default hotkey map (hk_defaults.h)
    d.picture_rows = 0x0FE7;                   // T316 D2: the Picture list offers every row of host/hdmi_modes_amiga.vh of the stage (0-2, 5 = 1280 x 1024 at 50 Hz, 6-11), the screen's marked
    return d;
}

extern const CoreDesc amiga1200_desc;
const CoreDesc amiga1200_desc = make(0);
