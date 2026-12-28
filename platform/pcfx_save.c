/*
 * PC-FX save backend — BIOS backup-memory filesystem (libpcfx filesys.h).
 *
 * The BIOS owns the BackupRAM FAT, formatting and file commits, so the same
 * code path works on internal BackupRAM (/SRAM), an external FX-BMP card
 * (/CARD) and PC-FXGA. See pcfx_save.h for the interface contract.
 */

#include <string.h>

#include <pcfx/filesys.h>

#include "pcfx_time.h"
#include "z_zone.h"
#include "pcfx_save.h"
#include "pcfx_low.h"

/* BIOS scratch space for the filesystem dispatcher. Must stay allocated for
 * as long as filesystem calls may be made. filesys.h documents a >= 1024 byte
 * minimum, but the real PC-FX BIOS rejects anything under ~6 KiB with
 * "out of BIOS heap" (-30); measured on hardware-accurate emulation:
 * filesys_init succeeds at 6144+ and fails at 4096-. 8 KiB gives margin for the
 * write path. Allocated from the DOOM zone (PU_STATIC, never purged) rather than
 * a static array so it stays clear of the ~6 KiB stack budget below __stack. */
#define FS_HEAP_BYTES 8192
static void *fs_heap;

static int fs_ready;        /* filesys_init succeeded */
static int fs_init_rc;      /* last init return code */
static int fs_external;     /* 0 = /SRAM (internal), 1 = /CARD (FX-BMP) */

static const char *device_root(int external)
{
    return external ? FILESYS_PATH_EXTERNAL : FILESYS_PATH_INTERNAL;
}

#define SAVE_DIR_NAME "DOOMFX"

/* "<root>/<name>" or "<root>/DOOMFX/<name>" -> dst. Retail PC-FX BackupRAM
 * requires a per-game parent directory in the volume root rather than loose
 * top-level files. */
static void fmt_path(char *dst, unsigned cap, int external, const char *sub, const char *name)
{
    const char *parts[5];
    unsigned n = 0, i;

    parts[0] = device_root(external);
    parts[1] = sub ? "/" : 0;
    parts[2] = sub;
    parts[3] = name ? "/" : 0;
    parts[4] = name;

    for (i = 0; i < 5; i++)
    {
        const char *p = parts[i];
        if (!p)
            continue;
        while (*p && n + 1 < cap)
            dst[n++] = *p++;
    }
    dst[n] = 0;
}

static void build_dir(char *dst, unsigned cap, int external)
{
    fmt_path(dst, cap, external, SAVE_DIR_NAME, 0);
}

static void build_old_path(char *dst, unsigned cap, const char *name)
{
    fmt_path(dst, cap, fs_external, 0, name);
}

static void build_path(char *dst, unsigned cap, const char *name)
{
    fmt_path(dst, cap, fs_external, SAVE_DIR_NAME, name);
}

/* 1: the file reads back as these bytes. */
static int reads_back(const char *p, const void *src, u32 len) {
    unsigned char b[64];
    u32 at, n, i;
    int fd = filesys_open(p, FILESYS_OPEN_READ), ok = fd >= 0;
    if (!ok) return 0;
    for (at = 0; ok && at < len; at += n) {
        n = len - at < sizeof b ? len - at : (u32)sizeof b;
        ok = filesys_read(fd, b, n) == (int)n;
        for (i = 0; ok && i < n; i++) ok = b[i] == ((const unsigned char *)src)[at + i];
    }
    filesys_close(fd);
    return ok;
}
static int exists(const char *p) {
    int fd = filesys_open(p, FILESYS_OPEN_READ);
    if (fd >= 0) filesys_close(fd);
    return fd >= 0;
}
/* The file from before there was a directory, to where it belongs now. The old one goes only when the new one reads back the same; else (no room)
 * it stays in use, and nothing is left at the new path that would hide it. A broken file there is removed first: the BIOS goes astray writing
 * over an empty one without a block. */
static void move_old(const char *dir, const char *p, const char *oldp, const void *src, u32 len) {
    int rc = filesys_mkdir(dir);
    if (rc < 0 && rc != FILESYS_ERR_ALREADY_EXISTS) return;
    filesys_remove(p);
    if (filesys_save_file(p, src, len) >= 0 && reads_back(p, src, len)) filesys_remove(oldp);
    else filesys_remove(p);
}
/* Writes the file; with no room for a new one, over the old one where that is still in use. */
static int store_file(const char *dir, const char *p, const char *oldp, const void *src, u32 len) {
    int rc = filesys_mkdir(dir);
    if (rc >= 0 || rc == FILESYS_ERR_ALREADY_EXISTS) {
        const int had = exists(p);
        rc = filesys_save_file(p, src, len);
        if (rc >= 0 || had) return rc;
        filesys_remove(p);
    }
    return exists(oldp) ? filesys_save_file(oldp, src, len) : rc;
}

int PCFX_SaveInit(void)
{
    if (!fs_heap)
        fs_heap = Z_Malloc(FS_HEAP_BYTES, PU_STATIC, NULL);

    /* Re-run the BIOS dispatcher init on every entry instead of caching a
     * one-shot "ready" flag. A DOOM level load streams megabytes from CD via
     * eris_cd_read_dma (custom KING/SCSI path, bypassing the BIOS), which leaves the
     * BIOS fileio state disturbed enough that the next BackupRAM open/read fails
     * (observed: BIOS error -22 on the second load after a level reload). A fresh
     * filesys_init before each access re-establishes that state so repeated
     * loads/saves keep working across level loads. */
    pcfx_low_valid = 0;
    g_pcfx_watch = 0;           /* backup memory is slow; on again with the next frame */
    fs_init_rc = filesys_init(fs_heap, FS_HEAP_BYTES);
    fs_ready = (fs_init_rc >= 0);

    return fs_ready ? 0 : fs_init_rc;
}

void PCFX_SaveSetDevice(int external)
{
    fs_external = external ? 1 : 0;
}

int PCFX_SaveGetDevice(void)
{
    return fs_external;
}

int PCFX_SaveDeviceAvailable(int external)
{
    char probe[40];
    int fd;

    if (PCFX_SaveInit() < 0)
        return 0;

    /* Opening a (most likely absent) file distinguishes "device answers"
     * (ERR_NOT_FOUND, or a valid fd) from "no device / unformatted"
     * (ERR_DEVICE_UNAVAILABLE / ERR_PATH_UNAVAILABLE). */
    strcpy(probe, device_root(external));
    strcat(probe, "/DOOMFX.PRB");

    fd = filesys_open(probe, FILESYS_OPEN_READ);
    if (fd >= 0)
    {
        filesys_close(fd);
        return 1;
    }

    return fd == FILESYS_ERR_NOT_FOUND;
}

/* cap is the file's size: a shorter one is broken or of an older layout. */
int PCFX_SaveLoad(const char *name, void *dst, unsigned cap)
{
    char path[40], oldp[40], dir[40];
    u32 got = 0, was = 0;
    int rc, old;

    rc = PCFX_SaveInit();
    if (rc < 0)
        return rc;

    build_path(path, sizeof path, name);

    rc = filesys_load_file(path, dst, cap, &got);
    if (rc < 0 || got != cap)
    {
        build_old_path(oldp, sizeof oldp, name);
        old = filesys_load_file(oldp, dst, cap, &was);
        if (old >= 0 && was == cap)
        {
            build_dir(dir, sizeof dir, fs_external);
            move_old(dir, path, oldp, dst, cap);
            return (int)cap;
        }
    }
    if (rc < 0)
        return rc;

    return (int)got;
}

int PCFX_SaveStore(const char *name, const void *src, unsigned len)
{
    char path[40], oldp[40], dir[40];
    int rc;

    rc = PCFX_SaveInit();
    if (rc < 0)
        return rc;

    build_dir(dir, sizeof dir, fs_external);
    build_path(path, sizeof path, name);
    build_old_path(oldp, sizeof oldp, name);

    return store_file(dir, path, oldp, src, len);
}

const char *PCFX_SaveStrerror(int rc)
{
    return filesys_strerror(rc);
}
