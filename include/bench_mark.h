/* bench_mark.h -- phase marks for the lockstep benchmark (tools/bench/).
 *
 * -DDEV_BENCH_LOCKSTEP=N runs exactly N tics per rendered frame whatever the
 * renderer costs, so two builds draw the same frames and their cycle counts
 * compare directly.  The store is seen by the patched emulator, which charges
 * the time between marks to a phase and hashes the finished KRAM page. */
#ifndef BENCH_MARK_H
#define BENCH_MARK_H
#ifdef DEV_BENCH_LOCKSTEP
extern volatile unsigned int g_bench_mark;
#define BENCH_MARK(v) (g_bench_mark = (v))
#elif defined(DEV_HWDEBUG) && !defined(DEV_HWDEBUG_LIGHT)
extern void dbg_phase(unsigned int);     /* platform/pcfx_dbg.h: shown on the screen */
#define BENCH_MARK(v) dbg_phase(v)
#else
#define BENCH_MARK(v) ((void)0)
#endif
enum { BM_START = 1, BM_STOP = 2, BM_LOOP = 16, BM_DISPLAY, BM_BSP, BM_PLANES, BM_MASKED,
       BM_RENDER_END, BM_FLUSHED };
#define BM_FRAME(kram_base) (0x80000000u | (kram_base))
#endif
