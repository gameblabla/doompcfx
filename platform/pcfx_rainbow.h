/* pcfx_rainbow.h -- when the sky's transfer is idle.  Also included by pcfx_timer_irq.S. */
#ifndef PCFX_RAINBOW_H
#define PCFX_RAINBOW_H

#include "pcfx_sky.h"

/* KING's REG.40 may only be written between two transfers (rainbow_stop in
 * i_system_pcfx.c says why).  A transfer takes 16 rasters a block from the start raster
 * on; 16 rasters behind the last one the HuC6271 looks for a next block and resets its
 * decoders (C6271 chapter 3).  The window begins behind that and wraps through raster 0;
 * it ends 3 rasters early, so that a write that is held up cannot reach the start. */
#define PCFX_SKY_IDLE_FIRST (PCFX_SKY_TRANSFER_START + 16 * PCFX_SKY_BLOCK_COUNT + 17)
#define PCFX_SKY_IDLE_LAST  (PCFX_SKY_TRANSFER_START - 4)

#endif
