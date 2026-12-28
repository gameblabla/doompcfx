/* pcfx_wad.c -- CD read primitive for the streamed IWAD (see pcfx_wad.h).
 *
 * Owns the IWAD blob's base LBA, emitted by the CD linker into lbas.h (the same
 * mechanism as the RAINBOW sky). A placeholder keeps code size stable before the
 * first link pass generates the real value; the `cd` target then recompiles this
 * file with -DHAVE_GENERATED_LBAS so the real LBA is baked in. */
#include "pcfx_wad.h"
#include "pcfx_boot.h"   /* boot loading bar: tick once per CD read */
#include "pcfx_kram.h"
#include "lprintf.h"
#include <stddef.h>
#include <eris/cd.h>
#include <eris/scsi.h>
#include <pcfx/timer.h>
#include <pcfx/king.h>   /* king_set_kram_pages */
#include <eris/cdda.h>   /* CD-DA music: a data read stops the drive's audio */

#ifdef HAVE_GENERATED_LBAS
#include "lbas.h"
#endif
#ifndef BINARY_LBA_SRC_GENERATED_PCFX_IWAD_BIN
#define BINARY_LBA_SRC_GENERATED_PCFX_IWAD_BIN 900u
#endif
#ifndef BINARY_LBA___OUT_BIN
#define BINARY_LBA___OUT_BIN 1237u      /* as large as the real one: same code size */
#endif
#define IWAD_BASE_LBA (BINARY_LBA_SRC_GENERATED_PCFX_IWAD_BIN)

/* Diagnostic counters: one SCSI READ(10) command per call, and the sectors it
 * moved. Each command that doesn't start where the last read ended costs a CD SEEK
 * in pcfxemu (33 ms min, 150–283 ms for a jump), so the command count is the seek
 * proxy the level-load coalescing (w_wad.c W_PrecacheEnd) drives down. */
unsigned g_cd_read_cmds = 0;
unsigned g_cd_read_sectors = 0;
unsigned g_cd_seek_ms = 0;        /* estimated seek time (mirrors pcfxemu's model)     */
static unsigned s_head_sector = 0xffffffffu;   /* sector just past the last read        */

/* Estimate one seek's cost the way pcfxemu's seektime_pcfx.c does: an ABUTTING read
 * (starts where the last ended) is free; anything else pays a rising penalty with the
 * jump distance. Coarse tiers are enough to compare load strategies (~1 frame=16.7ms). */
static unsigned est_seek_ms(unsigned from_sector, unsigned to_sector)
{
    if (from_sector == 0xffffffffu) return 0;                 /* first read: no prior head */
    unsigned d = (to_sector > from_sector) ? (to_sector - from_sector)
                                           : (from_sector - to_sector);
    if (d <= 1)   return 0;                                   /* abutting: free            */
    if (d <= 3)   return 33;                                  /* 2 frames                  */
    if (d < 7)    return 150;                                 /* 9 frames                  */
    if (d < 400)  return 283;                                 /* ~17 frames (short travel) */
    return 350;                                               /* long travel               */
}

/* Charge one read against the diagnostics (shared by the IWAD and map-pack readers so
 * their seek/transfer costs sum into the W_Load metric). `lba` is absolute. */
void pcfx_cd_account(unsigned lba, unsigned nsect)
{
    g_cd_read_cmds++;
    g_cd_read_sectors += nsect;
    g_cd_seek_ms += est_seek_ms(s_head_sector, lba);
    s_head_sector = lba + nsect;
    /* One CD read = one progress step. Ticks the active load bar (boot OR level
     * load); no-op when neither is active (see pcfx_boot.c). Placed here — not in
     * pcfx_wad_read — so map-pack reads (pcfx_mappack_read -> pcfx_cd_account) also
     * advance the level-load bar. */
    pcfx_boot_progress_tick();
}

/* ---- the drive at boot ----------------------------------------------------- */

/* Sectors the data track sits away from where cdlink put it. A plant may add or drop
 * a gap in front of it; inside the track nothing can move. Every read adds this. */
int g_cd_lba_bias;

#define DATA_TRACK_LBA (BINARY_LBA___OUT_BIN - 2)       /* the two boot sectors come first */

/* One short command, one attempt. Returns the bytes received; *st is the status byte,
 * or -1. The caller holds the interval timer off (see pcfx_irq_save in pcfx.h). */
static unsigned cd_short(u8 *cdb, int len, u8 *buf, unsigned cap, int *st)
{
    unsigned got = 0, spins = 0x40000;

    *st = -1;
    if (eris_scsi_command(cdb, len) == len) {
        while (spins--) {
            scsi_phase ph = eris_scsi_get_phase();
            if (ph == SCSI_PHASE_STATUS) { *st = (int)eris_scsi_status(); break; }
            if (ph == SCSI_PHASE_BUS_FREE) break;
            if (ph == SCSI_PHASE_DATA_IN) {
                if (got < cap) got += eris_scsi_data_in(buf + got, cap - got);
                else           eris_scsi_eat_data_in();
            }
        }
    }
    if (*st < 0)
        eris_cd_bus_settle();
    return got;
}

/* TEST UNIT READY until the drive says GOOD; the first answer after a reset is a UNIT
 * ATTENTION, which this takes so that no READ has to. A drive that answers but is not
 * ready (no disc, the lid open) is waited for as long as it takes: the game goes on when
 * the disc is back. One that does not answer at all gets about ten seconds. */
static void cd_wait_ready(void)
{
    u16 tcr = timer_read_control();
    timer_write_control(tcr & ~1);
    for (int i = 0, dead = 0; dead < 200; i++) {
        u8 cdb[6] = { 0, 0, 0, 0, 0, 0 };
        int st;
        cd_short(cdb, 6, NULL, 0, &st);
        if (st == SCSI_STATUS_GOOD) break;
        dead = st < 0 ? dead + 1 : 0;
        for (volatile unsigned n = 0x18000; n; n--) { }     /* ~50 ms */
        if (eris_cd_retry_hook && (i & 15) == 15) eris_cd_retry_hook();
    }
    timer_write_control(tcr);
}

void pcfx_cd_recover(void)
{
    eris_cd_reset();
    cd_wait_ready();
}

/* The library empties DATA IN through this one (ld --wrap, see the Makefile) from loops of
 * two million turns, each with a timeout of its own: a drive that went silent half way
 * through a read kept it there for good (not back after 46 s in pcfxemu). So the wait is here, once: BSY without REQ for
 * some four seconds, on top of the read's own timeout, is a hang. */
static u8 s_bus_was_reset;

void _real__eris_scsi_eat_data_in(void);
void _wrap__eris_scsi_eat_data_in(void)
{
    unsigned n = 0x400000, bus;
    do {
        __asm__ volatile ("in.h 0x602[r0], %0" : "=r" (bus));
        if ((bus & 0x60) != 0x40) {
            _real__eris_scsi_eat_data_in();
            return;
        }
    } while (--n);
    eris_cd_reset();
    s_bus_was_reset = 1;
}

/* After a read that failed: a drive that hangs keeps the bus, and every further command
 * would run into its full timeout (a level load took 53 s to get over one hang). Only a
 * reset ends it. Returns 1 if there was one: the read says nothing about its path then. */
int pcfx_cd_unstick(void)
{
    eris_cd_bus_settle();
    if (eris_scsi_get_phase() != SCSI_PHASE_BUS_FREE)
        eris_cd_reset();
    else if (!s_bus_was_reset)
        return 0;
    s_bus_was_reset = 0;
    cd_wait_ready();
    return 1;
}

void pcfx_cd_init(void)
{
    /* The BIOS leaves the drive idle after the boot read. Reset only a bus that is
     * still busy: a reset costs a UNIT ATTENTION and a second and a half. */
    eris_cd_bus_settle();
    if (eris_scsi_get_phase() != SCSI_PHASE_BUS_FREE)
        eris_cd_reset();
    cd_wait_ready();

    /* READ TOC a track at a time, as the BIOS does: the first data track. */
    u16 tcr = timer_read_control();
    timer_write_control(tcr & ~1);
    for (int t = 1; t <= 3; t++) {
        u8 cdb[10] = { 0x43, 2, 0, 0, 0, 0, (u8)t, 0, 12, 0 }, b[12];
        int st;
        if (cd_short(cdb, 10, b, 12, &st) != 12 || st != SCSI_STATUS_GOOD ||
            b[6] != t || b[10] >= 60 || b[11] >= 75)
            break;
        if (b[5] & 4) {
            int d = (int)((b[9] * 60u + b[10]) * 75u + b[11]) - 150 - (int)DATA_TRACK_LBA;
            if (d > -1000 && d < 1000)
                g_cd_lba_bias = d;
            break;
        }
    }
    timer_write_control(tcr);
}

/* ---- CD -> RAM --------------------------------------------------------------
 *
 * The KING cannot DMA to main RAM, so the fast paths bounce through the otherwise
 * unused page-1/bank-B KRAM. In order:
 *
 *   Hudson  one READ(10) for the whole request, drained in counted 64 KiB chunks; one
 *           is copied out while the next fills. The retail games' driver, and the path
 *           FE_game's SCSI test disc passed on a console every time.
 *   bounce  one count-0 DMA per 256 KiB window and READ(10).
 *   PIO     the CPU takes every byte: slowest, longest hardware record.
 *
 * None is trusted blindly: w_wad.c checks everything against build-time checksums and
 * calls pcfx_cd_ram_force_pio() when DMA data is wrong on both of the disc's copies.
 * The WAD header, which authenticates the rest, is read by PIO.
 *
 * A path that breaks is told from a sector that does not read by the drive's status:
 * after a CHECK CONDITION no other path gets the sector either, and the drive has spent
 * seconds on it already. The caller goes to the other copy at once.
 *
 * A DMA read is interrupt-atomic: its copy-out owns KING's KRAM read cursor. */
#define CD_MODE_HUDSON    0
#define CD_MODE_BOUNCE    1
#define CD_MODE_PIO       2
static int s_cd_ram_mode = CD_MODE_PIO;
static int s_cd_dma_rejected;

static int cd_ram_try(int mode, unsigned lba, void *buf, unsigned bytes)
{
    if (mode == CD_MODE_PIO)
        return eris_cd_read(lba, (unsigned char *)buf, bytes) != 0;

    int ok;
    uint32_t psw = pcfx_irq_save();
    king_set_kram_pages(1, 0, 1, 1);
    ok = mode == CD_MODE_HUDSON
        ? eris_cd_read_hudson(lba, (unsigned char *)buf, bytes,
                              KRAM_CD_RAM_SCRATCH_WORD, KRAM_CD_HUDSON_WORDS)
        : eris_cd_read_dma(lba, (unsigned char *)buf, bytes,
                           KRAM_CD_RAM_SCRATCH_WORD, KRAM_CD_RAM_SCRATCH_WORDS);
    /* The 5380's phase-change interrupt stays latched until REG.07 is read. */
    __asm__ volatile ("out.h %0, 0x600[r0]\n\tin.h 0x604[r0], r0" : : "r" (7) : "memory");
    pcfx_irq_restore(psw);
    return ok;
}

int pcfx_cd_media_error(void)
{
    int st;
    eris_cd_get_diag(NULL, NULL, &st, NULL);
    return st == SCSI_STATUS_CHECK_CONDITION;
}

const char *pcfx_cd_ram_mode_name(void)
{
    return s_cd_ram_mode == CD_MODE_PIO ? "PIO" : "DMA";
}

void pcfx_cd_ram_enable_fast(void)
{
#ifndef PCFX_CD_FORCE_PIO
    if (!s_cd_dma_rejected)
    {
        s_cd_ram_mode = CD_MODE_HUDSON;
        pcfx_boot_progress_set_note("CD MODE DMA VERIFY");
    }
#endif
}

void pcfx_cd_ram_force_pio(void)
{
    if (s_cd_ram_mode != CD_MODE_PIO)
        pcfx_boot_progress_set_note("CD DMA BAD - PIO");
    s_cd_dma_rejected = 1;
    s_cd_ram_mode = CD_MODE_PIO;
}

static int cd_read_ram(unsigned lba, void *buf, unsigned bytes)
{
    static int broken;                  /* transfers in a row that broke off */
    int mode = s_cd_ram_mode;

    lba += g_cd_lba_bias;
    eris_cd_set_attempts(PCFX_CD_ATTEMPTS);
    if (cd_ram_try(mode, lba, buf, bytes)) {
        broken = 0;
        return 1;
    }
    /* A drive that rereads a bad sector for seconds can also look like a transfer that
     * broke. So the first one only sends the caller to the other copy; the second in a
     * row condemns the path. */
    if (pcfx_cd_media_error() || pcfx_cd_unstick() || !broken++)
        return 0;
    while (mode < CD_MODE_PIO) {
        if (cd_ram_try(++mode, lba, buf, bytes)) {
            s_cd_ram_mode = mode;
            broken = 0;
            return 1;
        }
        if (pcfx_cd_media_error())
            break;
    }
    return 0;
}

/* One drive: the read takes it from the music, which goes on by itself afterwards. */
int pcfx_cd_read_ram(unsigned lba, void *buf, unsigned bytes)
{
    eris_cdda_before_read();
    int ok = cd_read_ram(lba, buf, bytes);
    eris_cdda_notify_cd_read();
    return ok;
}

int pcfx_wad_read(unsigned sector_off, void *buf, unsigned bytes)
{
    unsigned nsect = (bytes + 2047u) / 2048u;
    unsigned lba   = IWAD_BASE_LBA + sector_off;
    pcfx_boot_progress_set_io("WAD", lba, nsect);
    pcfx_cd_account(lba, nsect);
    /* All callers provide sector-rounded storage. */
    return pcfx_cd_read_ram(lba, buf, bytes);
}
