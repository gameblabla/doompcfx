/* pcfx_present.h -- deferred presentation of gameplay frames.
 *
 * I_FinishUpdate_e32 does not wait for the raster: it leaves the finished frame in
 * g_pcfx_flip and returns.  The 1 kHz timer interrupt (platform/pcfx_timer_irq.S)
 * makes the flip, with the sky pan that belongs to it, in the next vertical blanking:
 * the 22 lines are 1.4 ms, so a tick always falls into them.  (The main thread, which
 * did this before, only looked between lists of runs and could miss a field.)
 *
 * What is too long for an interrupt is left to pcfx_present_tick() in the main
 * thread: the VDC weapon and text uploads that follow the flip, and the palette.
 * Its sites must not lie inside an open VDC VRAM stream or KRAM cursor run.
 */
#ifndef PCFX_PRESENT_H
#define PCFX_PRESENT_H

#include <stdint.h>

/* The outstanding flip; the interrupt reads it by offset and clears pend. */
typedef struct {
    int pend;               /* set last */
    int cg;                 /* BG0 CG base of the page */
    int scroll;             /* BG0 y scroll */
    int hscroll;            /* RAINBOW */
} pcfx_flip_t;
extern volatile pcfx_flip_t g_pcfx_flip;

/* Ticks of the timer interrupt that are certain to come before raster
 * PCFX_SKY_IDLE_FIRST.  Not 0: the raster is in the picture, no need to read it. */
extern volatile uint32_t g_pcfx_quiet;

/* Nonzero while the weapon SAT and text that go with a flip are not in VRAM. */
extern int g_pcfx_upload_pend;

/* Nonzero while VCE palette entries are staged for a blanking-safe upload.
 * C6261 2.1.3 (5) warns that palette RAM writes during display put noise on
 * screen, so damage/pickup flashes must be serviced even without a page flip. */
extern int g_pcfx_palette_pend;

/* The main thread's part, as far as the raster allows it now. */
void pcfx_present_poll(void);

/* Block (bounded) until nothing is pending. Called before anything that must
 * not run while a present is outstanding: staging the next frame's weapon SAT,
 * entering intermission static mode, leaving gameplay, or presenting the next
 * frame when it rendered faster than the raster reached a window. */
void pcfx_present_flush(void);

/* Show the buffer pcfx_fb_display_base() names, for the fatal error panel. */
void pcfx_present_fatal(void);

/* The per-site gate. */
static inline void pcfx_present_tick(void)
{
    if ((g_pcfx_upload_pend && !g_pcfx_flip.pend) | g_pcfx_palette_pend)
        pcfx_present_poll();
}

#endif /* PCFX_PRESENT_H */
