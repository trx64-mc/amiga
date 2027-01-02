// "Create blank HDF" of the Amiga cores (T343): a hard disk image with a Rigid Disk Block and one formatted, bootable FFS partition DH0 - the layout of the folder disk (T128 D2,
// amiga_ffs.h) as a file.
// T370: with a Kickstart 1.x in the machine, which reads the old file system only, DOS\0 in up to four partitions DH0 to DH3. Only the metadata is written; the rest of the file is what the medium held. The same file in cores/amiga/app/lib and cores/amiga1200/app/lib.
#ifndef AMIGA_NEWHDF_H
#define AMIGA_NEWHDF_H

#include <stdint.h>
#include "ops.h"
#include "amiga_ffs.h"

#define NH_MB (1024u * 1024u)
#define NH_MIN_MB 10u
#define NH_MAX_MB 4095u                // one file on FAT32 is smaller than 4 GiB
#define NH_DEF_MB 500u
#define NH_STEP_BYTES (32u * NH_MB)    // the file grows by this much in a step (the clusters are allocated, nothing is written)
#define NH_STEP_BLOCKS 32u             // metadata blocks written in a step

// The old file system's volume ends where the root block's 25 bitmap pointers end (2 + 25 * 4064 = 101602 blocks, 52 MB; the bitmap extension block came with the fast one): 100 cylinders of 1008 blocks
#define NH_OLD_CYLS ((FFS_RESERVED + FFS_BM_PER_ROOT * FFS_BM_BLOCKS) / FFS_CYL_BLOCKS)
// Workbench 1.3 takes one cylinder of memory in one piece to initialize a disk (#525): the old file system's image says 2 heads and 8 times the cylinders (63 KB each), the blocks are where
// they were. NhLayout counts in cylinders of 1008 blocks for both.
#define NH_OLD_SPLIT 8u
#define NH_PARTS 4u
#define NH_OLD_MAX_MB 197u             // (1 + NH_PARTS * NH_OLD_CYLS) cylinders
#define NH_OLD_DEF_MB 50u              // one full partition

struct NhPart {
    uint32_t first, cylinders;
    uint32_t blocks, root;             // root = its middle
    uint32_t nbm, nbmx;                // bitmap blocks behind the root, then their extension blocks
};
struct NhLayout {
    bool old;                          // DOS\0, else DOS\3
    uint32_t cylinders;                // cylinder 0 (the RDB) included
    uint32_t bytes;                    // the file
    uint32_t nparts;
    NhPart part[NH_PARTS];
};
// false: outside NH_MIN_MB .. NH_MAX_MB (old: NH_OLD_MAX_MB)
bool nh_layout(uint32_t mb, bool old, NhLayout *l);
// "work 250MB" -> "work", 250; "work" -> "work", 0: no size; "0.5GB" -> "", 512. The last word is the size when it is a number with MB or GB. false: that size is out of NH_MIN_MB .. NH_MAX_MB.
bool nh_parse(const char *text, char *name, int namelen, uint32_t *mb);
// Metadata block k (0 .. nh_meta_blocks() - 1) into b; its block number in the file. The RDB is the last one: a file that was not finished is no drive.
uint32_t nh_meta_blocks(const NhLayout &l);
uint32_t nh_meta(const NhLayout &l, const char *vol, const uint8_t wall[6], uint32_t k, uint8_t *b);

// Registers amiga.create_hdf (path: "<folder>/<name and size>") and the state amiga.suggest.hdf.
void newhdf_register(OpRegistry &r);

#endif
