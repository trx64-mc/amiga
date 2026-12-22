// "Create blank HDF" of the Amiga cores (T343): a hard disk image with a Rigid Disk Block and one formatted, bootable FFS partition DH0 - the layout of the folder disk (T128 D2,
// amiga_ffs.h) as a file. Only the metadata is written; the rest of the file is what the medium held. The same file in cores/amiga/app/lib and cores/amiga1200/app/lib.
#ifndef AMIGA_NEWHDF_H
#define AMIGA_NEWHDF_H

#include <stdint.h>
#include "ops.h"

#define NH_MB (1024u * 1024u)
#define NH_MIN_MB 10u
#define NH_MAX_MB 4095u                // one file on FAT32 is smaller than 4 GiB
#define NH_DEF_MB 500u
#define NH_STEP_BYTES (32u * NH_MB)    // the file grows by this much in a step (the clusters are allocated, nothing is written)
#define NH_STEP_BLOCKS 32u             // metadata blocks written in a step

struct NhLayout {
    uint32_t cylinders;                // cylinder 0 (the RDB) included
    uint32_t bytes;                    // the file
    uint32_t part_blocks, root;        // of the partition; root = its middle
    uint32_t nbm, nbmx;                // bitmap blocks behind the root, then their extension blocks
};
// false: outside NH_MIN_MB .. NH_MAX_MB
bool nh_layout(uint32_t mb, NhLayout *l);
// "work 250MB" -> "work", 250; "work" -> "work", NH_DEF_MB; "0.5GB" -> "", 512. The last word is the size when it is a number with MB or GB. false: that size is out of range.
bool nh_parse(const char *text, char *name, int namelen, uint32_t *mb);
// Metadata block k (0 .. nh_meta_blocks() - 1) into b; its block number in the file. The RDB is the last one: a file that was not finished is no drive.
uint32_t nh_meta_blocks(const NhLayout &l);
uint32_t nh_meta(const NhLayout &l, const char *vol, const uint8_t wall[6], uint32_t k, uint8_t *b);

// Registers amiga.create_hdf (path: "<folder>/<name and size>") and the state amiga.suggest.hdf.
void newhdf_register(OpRegistry &r);

#endif
