/* Lists of texture-mapped pixel runs, drawn by pcfx_texmap.S. */
#ifndef PCFX_TEXMAP_H
#define PCFX_TEXMAP_H

#include <stdint.h>
#include "pcfx.h"
#include "pcfx_kram.h"
#include "pcfx_low.h"

typedef struct
{
    uint32_t cursor;                /* KRAMWA: word address, increment << 18 */
    unsigned count;                 /* pixels, > 0 */
    unsigned position;              /* walls: 6.26 rows   posts: 7.25 rows   */
    unsigned step;                  /* spans: x 5 bits at 27, y 6 bits at 10 */
    const unsigned char *texels;
    const unsigned short *colormap; /* texel 0; indexed with the signed texel */
} pcfx_run_t;

#define PCFX_RUN_COLUMN  (KFB_ROW_WORDS << KING_KRAM_INC_SHIFT)
#define PCFX_RUN_SPAN    KING_KRAM_INC1

/* A full list is about 1.5 ms of wall: short enough to look at the raster in
 * between for a pending page flip. */
#define PCFX_RUNS        32u

void pcfx_draw_walls(const pcfx_run_t *first, const pcfx_run_t *end);
void pcfx_draw_posts(const pcfx_run_t *first, const pcfx_run_t *end);
void pcfx_draw_spans(const pcfx_run_t *first, const pcfx_run_t *end);

#endif
