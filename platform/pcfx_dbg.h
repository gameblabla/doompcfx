/* pcfx_dbg.h -- -DDEV_HWDEBUG: a flight recorder on the screen, for freezes that only a
 * console has. When the CPU stops, the picture keeps what was written last.
 *
 * Text rows 1..4, VDC-B's background only (own 3x5 font, white on black):
 *   PC pppppp LP llllll SP ssssss i tt   by the timer interrupt, every ms: the interrupted
 *                                        code; i = how far the interrupt itself got (0 = it
 *                                        returned, 1 in its long part, 2 page flip, 3 sky
 *                                        arm); tt = its count, so it runs while this does
 *   PH hh IO aaaaaa S ccii D dddddd      by the main thread: phase (DBG_* and bench_mark.h);
 *                                        where interrupts were turned off (000000 = on);
 *                                        last sound (voice, id); last division by zero
 *   T tttttttt X xxxx Y yyyy A aaaa      tic, position, angle (hex)
 *   V vv L ll C cc N nnnn W wwwwww       changed: CPU vectors, low RAM tables, program;
 *                                        NMIs; address of the last change found
 * With -DDEV_HWDEBUG_LIGHT too: only PC, LP, i and tt, and as little change in timing as
 * possible, for a freeze that the full recorder hides. The interrupt works with KING first and
 * writes its record behind that; i then grows on the way: 1 = entered, 12 = at the flip,
 * 13 = at the sky arm, 0 = returned. Interrupts go off inline as in the normal build.
 * The panel's addresses: llvm-symbolizer with the elf of that disc. */
#ifndef PCFX_DBG_H
#define PCFX_DBG_H

#define DBG_ROW     1
#ifdef DEV_HWDEBUG_LIGHT
#define DBG_ROWS    1
#else
#define DBG_ROWS    4
#endif
#define DBG_CELL(col, row)  ((DBG_ROW + (row)) * 32 + (col))
#define DBG_TILE    0x560           /* VRAM 0x5600: free between the weapon's banks */
#define DBG_BAT     (0x8000 | DBG_TILE)

#define DBG_ISR_PC  DBG_CELL(2, 0)
#define DBG_ISR_LP  DBG_CELL(11, 0)
#define DBG_ISR_SP  DBG_CELL(20, 0)
#define DBG_ISR_AT  DBG_CELL(27, 0)
#define DBG_ISR_TT  DBG_CELL(29, 0)
#define DBG_LIGHT_AT DBG_CELL(20, 0)    /* three cells, then tt */

#ifndef __ASSEMBLER__
#ifdef DEV_HWDEBUG
#include <stdint.h>
enum { DBG_PUMP = 0x40, DBG_PUMPED, DBG_SND_OFF, DBG_SND_WAIT, DBG_SND_ON, DBG_SND_DONE,
       DBG_WEAPON = 0x50, DBG_TEXT, DBG_HUD, DBG_FLUSH,
       DBG_PLAYER = 0x30, DBG_THINKERS, DBG_SPECIALS, DBG_TICKED };
extern volatile uint32_t g_dbg_gate;    /* nonzero: VDC-B may be written; 2 (light): address set */
void dbg_init(void);
void dbg_enable(int on);                /* while a level runs */
int  dbg_enabled(void);
void dbg_vdc(int busy);                 /* around the game's own VRAM streams */
#ifdef DEV_HWDEBUG_LIGHT
#define dbg_phase(v)            ((void)0)
#define dbg_sound(v, i)         ((void)0)
#define dbg_frame(t, x, y, a)   ((void)0)
#define dbg_low_filled()        ((void)0)
#else
void dbg_phase(unsigned v);
void dbg_sound(int voice, int id);
void dbg_frame(unsigned tic, int x, int y, unsigned angle);
void dbg_low_filled(void);              /* the low RAM tables are new */
#endif
uint32_t dbg_irq_save(void);
void dbg_irq_restore(uint32_t psw);
#else
#define dbg_init()          ((void)0)
#define dbg_enable(on)      ((void)0)
#define dbg_vdc(busy)       ((void)0)
#define dbg_phase(v)        ((void)0)
#define dbg_sound(v, i)     ((void)0)
#define dbg_low_filled()    ((void)0)
#endif
#endif
#endif
