/* pcfx_wad.h -- CD read primitive for the streamed IWAD.
 *
 * The full doom1.wad (4 MB) cannot be resident in 2 MB RAM, so it lives on the CD
 * as a sector-aligned blob (tools/bake_wad.py --cd-wad, cdlink `append`ed). w_wad.c
 * keeps only the directory resident and streams lump data on demand through this
 * primitive, which owns the blob's base LBA (emitted by the CD linker into lbas.h,
 * exactly like the RAINBOW sky). */
#ifndef PCFX_WAD_H
#define PCFX_WAD_H

/* Read `bytes` (rounded up to whole 2048-byte sectors by the CD hardware) from the
 * IWAD blob, starting `sector_off` sectors into it, into `buf`. `buf` must be large
 * enough for the sector-rounded size. 0 = the read failed (`buf` holds anything): the
 * caller tries the disc's other copy. */
int pcfx_wad_read(unsigned sector_off, void *buf, unsigned bytes);

/* Once, before the first read: the drive ready, and the data track found in its TOC. */
void pcfx_cd_init(void);
/* Bus reset, then wait until the drive is ready again (a disc put back, a wedged bus). */
void pcfx_cd_recover(void);
int  pcfx_cd_unstick(void);     /* after a failed read: 1 = the drive held the bus and was reset */
extern int g_cd_lba_bias;           /* add to every LBA built into the program */

/* Attempts at one copy before the caller turns to the other. The drive has already read a
 * sector 15 times over 4.5 s when it gives up on it, and every caller comes back to the
 * first copy when the second is no better. */
#define PCFX_CD_ATTEMPTS 1
/* The last failed read: 1 = the drive refused the sector, 0 = the transfer broke. */
int pcfx_cd_media_error(void);

/* CD -> RAM by the fastest path that works. 0 = failed. */
int pcfx_cd_read_ram(unsigned lba, void *buf, unsigned bytes);

/* The loader starts in safe PIO for the self-validating IWAD header.  Once that
 * establishes the checksum tables, enable the fast DMA bounce.  Any checksum
 * rejection calls force_pio(), which is sticky for the rest of the run. */
void pcfx_cd_ram_enable_fast(void);
void pcfx_cd_ram_force_pio(void);

/* "DMA" / "PIO" — which CD->RAM mode the fallback has settled on. */
const char *pcfx_cd_ram_mode_name(void);

#endif
