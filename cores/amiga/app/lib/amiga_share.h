// T362: the shared folder of the Amiga cores, MiSTer's way. The Amiga runs a file system driver (cores/common/share_disk; MiSTer's own talks the same way) through an 8 KB window
// (the gateware's amiga_share.v: the request flag at +0, the request and its answer at +4, 4 KB of data at +0x1000) and waits for the answer. This is the host side of
// that protocol on the SDK's file services (CoreFs): the port of Main_MiSTer's support/minimig/minimig_share.cpp, GPL-3.0 (MiSTer-devel/Main_MiSTer; the protocol is
// Minimig-AGA_MiSTer's extra/MiSTerFileSystem.c and messages.h). One source for both Amiga cores: cores/amiga/app/lib and cores/amiga1200/app/lib hold the same file.
#ifndef AMIGA_SHARE_H
#define AMIGA_SHARE_H

#include <stdint.h>
#include "fsif.h"

#define SHARE_MAX_LOCKS 24            // the Amiga's open locks; a full table answers ERROR_NO_FREE_STORE
#define SHARE_MAX_FILES 8             // its open files
#define SHARE_MAX_ENTRIES 2048        // the entries of one directory the listing holds (72 bytes each, one listing at a time)
#define SHARE_REL_MAX 400             // the path of a lock below the shared folder
#define SHARE_REQ_MAX 1000            // the largest request (the driver's buffer holds 4 KB minus the header, a name is 255 bytes at most)
#define SHARE_BUF 4096                // the data buffer of the window at +0x1000
#define SHARE_ROOT_KEYS 0x70000000u   // the lock of the root has a key from here on, another one for every other folder; key 0 is the root of whatever folder there is (the driver's "no lock", its assign MiSTer:)
#define SHARE_CROP_BYTES 1024         // MiSTer's table of the picture's cuts, Amiga_vadjust.dat or Minimig_vadjust.dat in the root

// The window as the engine reaches it: bytes at an offset of the 8 KB. The board's is the core window (register reads and writes), the test's a byte array.
class ShareWin {
public:
    virtual ~ShareWin() { }
    virtual void read(uint32_t off, void *buf, uint32_t n) = 0;
    virtual void write(uint32_t off, const void *buf, uint32_t n) = 0;
};

class Share {
public:
    Share();
    ~Share();
    typedef bool (*Held)(void *ctx, const char *path);              // is `path` in use by the core itself: a mounted image, or a folder one lies in
    void bind(CoreFs *fs, Held held = 0, void *ctx = 0) { fs_ = fs; held_ = held; held_ctx_ = ctx; }
    // The shared folder: a directory of the medium. False and the reason when it is none. A new folder closes everything of the old one (D: "a changed folder").
    void set_root(const char *folder);         // empty or no path: nothing is shared
    void clear_root();                      // eject: nothing is shared, every file is closed and every lock forgotten
    void reset();                           // the Amiga reset or its driver started again, the core's restart: every file written back and closed, every lock forgotten, the folder stays
    // What the Amiga has written goes to the medium, the files stay open. 0, or 1 and the reason when one fails for the first time: whoever asks again goes on without it.
    int flush(char *msg, int msglen);
    bool pending() const;                   // a file holds something its medium does not have yet
    const char *root() const { return root_; }
    uint8_t number() const { return root_[0] ? number_ : 0; }      // 0 no folder, else 1 .. 255, another one for every other folder: what the driver on the Amiga reads
    // Without a folder the volume is an empty root in memory: nothing is there, a file written ends well and is gone, so a program that writes to MiSTer: (AmigaVision) goes on.
    // The crop table is taken from the writes as they pass, with and without a folder, and kept until it is written or deleted again: null while there is none. `gen` changes with it.
    const uint8_t *crop_table(uint32_t *gen) const { *gen = crop_gen_; return crop_have_ ? crop_ : 0; }
    // One request in the window: read it, answer it in the window (the flag word is the caller's). Every request is answered, an error too.
    void serve(ShareWin &w);
    int nlocks() const;
    int nfiles() const;

private:
    struct Lock { uint32_t key; uint8_t mode; char rel[SHARE_REL_MAX]; uint32_t last_key; char last[56]; };     // last: the entry the last examine next through it gave
    struct File { uint32_t key; CoreFile *f; uint64_t pos, size; bool wr, icon, dirty, told; char rel[SHARE_REL_MAX]; };
    struct Order { uint32_t key; uint16_t at; };
    CoreFs *fs_;
    Held held_;
    void *held_ctx_;
    char root_[FS_PATH_MAX];
    Lock *locks_;
    File *files_;
    uint32_t next_key_, next_fp_, note_;     // note_: the error of a read or write that is answered as a short one
    uint8_t number_;
    Lock root_lock_;
    uint8_t crop_[SHARE_CROP_BYTES], cap_[SHARE_CROP_BYTES];     // the table in force and the one being written
    bool crop_have_;
    uint32_t crop_gen_, cap_key_, cap_len_;  // cap_key_: the open file it is written through, 0 none
    // the one listing: the entries of the folder list_rel_, and those of them the Amiga sees in the order of their disk keys
    char list_rel_[SHARE_REL_MAX];
    FsEntryShort *ents_;
    Order *order_;
    int nents_;
    Lock *lock_of(uint32_t key);
    File *file_of(uint32_t key);
    Lock *add_lock(uint8_t mode, const char *rel, int *err);
    int resolve(uint32_t key, const uint8_t *an, int alen, char *rel, bool *is_root);
    void host_path(const char *rel, char *out, int n) const;
    bool kind(const char *rel, bool *dir, uint64_t *size);
    bool own_icon(const char *rel);
    int list_dir(const char *rel);
    void drop_listing();
    bool after(const Order &o, uint32_t key, const char *name) const;
    void forget_entry(const char *rel);
    int missing();
    bool read_only();
    bool is_open(const char *rel, bool writers);        // a file at `rel` or below it is open (writers: to be written); names without regard to case, as the medium's
    bool is_locked(const char *rel);
    bool rename_case(const char *path, const char *path2);
    int make_writer(File &f);
    void capture(const File &f, bool update);
    bool sync_file(File &f);
    void leave_root();
    int do_request(uint32_t type, const uint8_t *rq, uint32_t sz, uint8_t *rs, uint32_t *rlen, ShareWin &w);
    void close_all();
};

// ---- the application's side: the core's registers and the service loop -----------------------------------------------------------------------------------------------
struct CoreCtx;
struct ShareSpec {
    uint32_t win;                           // the window in the core window (AM_SHARE_WIN)
    uint32_t status, ack, reply;            // the bell (b0 = rung), its acknowledgement, the reply register
    uint32_t machine_status;                // the machine's STATUS register and the mask of its "CPU in reset" bit: an Amiga reset closes every file
    uint8_t reset_mask;
};
// One look at the bell (a single register read when nothing was asked); a request is served and answered. True: a request was served, call again at once.
bool share_poll(CoreCtx *c, const ShareSpec &s);
// The setting "Shared folder": the folder, or empty for none.
void share_set_folder(CoreCtx *c, const char *folder);
const uint8_t *share_crop_table(CoreCtx *c, uint32_t *gen);      // Share::crop_table
void share_reset(CoreCtx *c);               // the machine is held or reset: files closed, locks forgotten
int share_media_flush(CoreCtx *c, char *msg, int msglen);        // CoreDesc::media_flush and media_pending: reset, "Return to host menu", Load config, power off
bool share_media_pending(CoreCtx *c);
// The driver disk as the .cor carries it (record 8 takes no file of 880 KB): "TRXDISK1", then for each block that is not empty its number (16 bit, big endian, ascending) and its 512 bytes, then
// 0xFFFF (tools/share_disk.py pack). share_disk_part: `len` bytes of the ADF from `off` (both whole blocks), false when `pk` is no such disk. share_disk_make: the ADF as a file; one that is there and
// is this disk stays, any other is written new. False when `pk` is no such disk or the medium does not take the ADF.
#define SHARE_DISK_BYTES 901120u
bool share_disk_part(const uint8_t *pk, uint32_t n, uint32_t off, uint8_t *buf, uint32_t len);
bool share_disk_make(CoreFs *fs, const uint8_t *pk, uint32_t n, const char *adf);

#endif
