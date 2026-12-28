/* Minimal interval-timer interrupt handler for the NEC V810.
 *
 * This fires PCFX_TIMER_PERIOD-ly (1 kHz) for the whole run, so it is the one
 * routine whose cost is paid ~51 times inside every rendered frame regardless
 * of what the frame draws.
 *
 * It used to be a C function carrying __attribute__((interrupt)), which makes
 * GCC spill every register an ordinary call could clobber -- r6..r19, r30 and
 * lp, seventeen st.w on entry and seventeen ld.w on exit -- purely because the
 * body made two out-of-line calls (timer_ack_irq, tick_ms). Measured on the
 * E1M6 automove benchmark that came to 40 instructions and ~306 cycles per
 * interrupt, of which the profiler attributed nearly 29 icache misses: at 1 kHz
 * the handler is evicted between every firing, so it re-missed its own 160
 * bytes each time AND evicted 160 bytes of whichever hot drawer it interrupted.
 *
 * The work itself is an I/O read-modify-write and one counter increment, which
 * needs exactly two scratch registers. Doing it here, in the vector, keeps the
 * handler at 14 instructions / 56 bytes and touches nothing else.
 *
 * Registered by pcfx_time_init() via irq_set_raw_handler(0x9, ...), i.e. it IS
 * the vector, so it returns with reti (which restores PC/PSW from EIPC/EIPSW).
 */

/* It also re-arms the RAINBOW sky, once per field. The HuC6271 decodes one field
 * per arm, and an arm is only good between the end of one transfer (12 blocks of 16
 * rasters from raster 14, shown 16 later: raster 222) and the start of the next.
 * That is 49 rasters or 3.1 ms, so at least two ticks land in it.
 *
 * The raster (0x300) is not read in the ticks during the picture: the first of them works
 * out how many come before the next window (g_pcfx_quiet) and those only count.  On the console
 * the hangs of docs/king-hang-test.md round 2 all came with this read in every tick while
 * the sky was being transferred. */

/* The third job is the page flip that I_FinishUpdate_e32 left in g_pcfx_flip
 * (platform/pcfx_present.h): BG0's CG base and scroll and the sky's pan, in vertical
 * blanking, which is 23 rasters long where a tick comes every 16. */

#include "pcfx_rainbow.h"
#include "pcfx_dbg.h"

/* The recorder of -DDEV_HWDEBUG: how far this handler got. Uses r10 and r14. */
	.macro	DBG_AT	n
#ifdef DEV_HWDEBUG_LIGHT
	/* the cell address is there already (_pcfx_dbg_light): one write, next to no delay */
	movhi	hi(_g_dbg_gate), r0, r10
	ld.w	lo(_g_dbg_gate)[r10], r10
	cmp	2, r10
	bne	.Ldbg_at\@
	movea	DBG_BAT + \n - 0x10000, r0, r10
	out.h	r10, 0x504[r0]
.Ldbg_at\@:
#elif defined(DEV_HWDEBUG)
	movhi	hi(_g_dbg_gate), r0, r10
	ld.w	lo(_g_dbg_gate)[r10], r10
	cmp	0, r10
	be	.Ldbg_at\@
	out.h	r0, 0x500[r0]
	movea	DBG_ISR_AT, r0, r10
	out.h	r10, 0x504[r0]
	mov	2, r10
	out.h	r10, 0x500[r0]
	movea	DBG_BAT + \n - 0x10000, r0, r10
	out.h	r10, 0x504[r0]
.Ldbg_at\@:
#endif
	.endm

#define PCFX_WATCH_MS	10000

#define FLIP_END	21	/* EVB = 22; the last line is margin */
#define TICK_IDLE	(RB_FIRST - FLIP_END)	/* rasters FLIP_END..RB_FIRST-1: nothing to do */
	/* A tick is 15.73 rasters.  Of the ticks behind raster r, (RB_FIRST - 1 - r) / 16 are
	 * certain to come before RB_FIRST. */

#define RB_FIRST	PCFX_SKY_IDLE_FIRST
#define RB_LAST		PCFX_SKY_IDLE_LAST
#define RB_WINDOW_OUT	(RB_FIRST - RB_LAST)	/* rasters RB_LAST..RB_FIRST-1 are outside */

	.global	_pcfx_timer_irq
	.type	_pcfx_timer_irq, @function
	.section .text._pcfx_timer_irq,"ax"
_pcfx_timer_irq:
	add	-8, sp
	st.w	r10, 0[sp]
	st.w	r11, 4[sp]

	/* Clear the expiry flag (bit 2) and state the two enables again.  Not read, modify,
	 * write: one bad read would write the enables back as 0, and with the clock the
	 * game stands still for good.  This runs 1000 times a second. */
	mov	3, r10
	out.h	r10, 0xF00[r0]

	/* tick_ms(): g_ms_irq++.  It is volatile, so load and store it for real. */
	movhi	hi(_g_ms_irq), r0, r11
	movea	lo(_g_ms_irq), r11, r11
	ld.w	0[r11], r10
	add	1, r10
	st.w	r10, 0[r11]
#ifdef DEV_HWDEBUG_LIGHT
	DBG_AT	1
#elif defined(DEV_HWDEBUG)
	jr	_pcfx_dbg_irq
	.global	_pcfx_dbg_irq_back
_pcfx_dbg_irq_back:
#endif

	/* The fourth job, four times a second and whatever the raster says: has the game loop
	 * come round lately? */
#ifdef DEV_HWDEBUG
	movhi	hi(_g_ms_irq), r0, r10
	ld.w	lo(_g_ms_irq)[r10], r10	/* the recorder used r10 */
#endif
	andi	0xFF, r10, r11
	be	.Lwatch
.Lraster:
	movhi	hi(_g_pcfx_quiet), r0, r11
	ld.w	lo(_g_pcfx_quiet)[r11], r10
	add	-1, r10
	bn	.Lrainbow
	st.w	r10, lo(_g_pcfx_quiet)[r11]
#ifdef DEV_HWDEBUG_LIGHT
	jr	_pcfx_dbg_light
#endif
	ld.w	0[sp], r10
	ld.w	4[sp], r11
	add	8, sp
	reti
.Lrainbow:
	jr	_pcfx_rainbow_arm
.Lwatch:
	jr	_pcfx_watch_check
	.global	_pcfx_watch_back
_pcfx_watch_back:
	br	.Lraster
	.size	_pcfx_timer_irq, .-_pcfx_timer_irq

/* Continuation of the handler: r10/r11 are already saved. */
	.type	_pcfx_rainbow_arm, @function
	.section .text._pcfx_rainbow_arm,"ax"
_pcfx_rainbow_arm:
	add	-12, sp
	st.w	r12, 0[sp]
	st.w	r13, 4[sp]
	st.w	r14, 8[sp]
#ifndef DEV_HWDEBUG_LIGHT
	DBG_AT	1
#endif

	/* raster = port 0x300 bits 13..5, two equal reads (pcfx_tetsu_raster_stable) */
.Lqread:
	in.h	0x300[r0], r10
	in.h	0x300[r0], r14
	shl	18, r10
	shr	23, r10
	shl	18, r14
	shr	23, r14
	cmp	r10, r14
	bne	.Lqread
	addi	-FLIP_END, r10, r10
	movea	TICK_IDLE, r0, r14
	cmp	r14, r10
	bnl	.Lwindow		/* unsigned: also in front of FLIP_END */
	add	-1, r14			/* the raster has begun */
	sub	r10, r14
	shr	4, r14
	movhi	hi(_g_pcfx_quiet), r0, r11
	st.w	r14, lo(_g_pcfx_quiet)[r11]
	br	.Lout
.Lwindow:
	movhi	hi(_g_pcfx_flip), r0, r11
	movea	lo(_g_pcfx_flip), r11, r11
	ld.w	0[r11], r12
	cmp	0, r12
	be	.Lsky
.Lfread:	/* as at .Lread below */
	in.h	0x300[r0], r10
	in.h	0x300[r0], r14
	shl	18, r10
	shr	23, r10
	shl	18, r14
	shr	23, r14
	cmp	r10, r14
	bne	.Lfread
	addi	-FLIP_END, r10, r10
	movea	(262 - FLIP_END), r0, r14
	cmp	r14, r10
	bl	.Lsky			/* active picture */
	DBG_AT	2
	in.h	0x600[r0], r14		/* KING's register select, see below */
	andi	0x7F, r14, r14
	ld.w	4[r11], r12
	movea	0x21, r0, r10		/* BG0 CG */
	out.h	r10, 0x600[r0]
	out.h	r12, 0x604[r0]
	add	2, r10			/* 0x23: BG0 sub CG */
	out.h	r10, 0x600[r0]
	out.h	r12, 0x604[r0]
	ld.w	8[r11], r12
	addi	0x0E, r10, r10		/* 0x31: BG0 y scroll */
	out.h	r10, 0x600[r0]
	out.h	r12, 0x604[r0]
	ld.w	12[r11], r12
	out.b	r12, 0x200[r0]		/* RAINBOW pan */
	out.h	r14, 0x600[r0]
	st.w	r0, 0[r11]
.Lsky:
	movhi	hi(_g_pcfx_rainbow_blocks), r0, r11
	movea	lo(_g_pcfx_rainbow_blocks), r11, r11
	ld.w	0[r11], r12		/* blocks, 0 = sky off */
	cmp	0, r12
	be	.Lout

	/* Once per field: the last arm was a few ticks ago, or a field ago. */
	movhi	hi(_g_ms_irq), r0, r13
	movea	lo(_g_ms_irq), r13, r13
	ld.w	0[r13], r13
	ld.w	4[r11], r10
	mov	r13, r14
	sub	r10, r14
	cmp	8, r14
	bl	.Lout

	/* A single raster read can be garbage (pcfx_tetsu_raster_stable), and an arm
	 * in mid-picture kills the field: want two equal reads inside the window. */
.Lread:
	in.h	0x300[r0], r10
	in.h	0x300[r0], r14
	shl	18, r10
	shr	23, r10
	shl	18, r14
	shr	23, r14
	cmp	r10, r14
	bne	.Lread
	addi	-RB_LAST, r10, r10
	movea	RB_WINDOW_OUT, r0, r14
	cmp	r14, r10
	bl	.Lout
	st.w	r13, 4[r11]
	DBG_AT	3

	/* The interrupted code may be streaming to KRAM through KING's data port:
	 * put its register select back afterwards. */
	in.h	0x600[r0], r14
	andi	0x7F, r14, r14
	movea	0x40, r0, r10
	out.h	r10, 0x600[r0]		/* transfer control: off */
	out.h	r0, 0x604[r0]
	add	1, r10			/* 0x41: KRAM address (KRAM_RAINBOW_WORD) */
	out.h	r10, 0x600[r0]
	out.w	r0, 0x604[r0]
	add	1, r10			/* 0x42: start raster */
	out.h	r10, 0x600[r0]
	mov	PCFX_SKY_TRANSFER_START, r13
	out.h	r13, 0x604[r0]
	add	1, r10			/* 0x43: block count */
	out.h	r10, 0x600[r0]
	out.h	r12, 0x604[r0]
	add	1, r10			/* 0x44: raster monitor, unused */
	out.h	r10, 0x600[r0]
	out.h	r0, 0x604[r0]
	add	-4, r10			/* transfer control: on */
	out.h	r10, 0x600[r0]
	mov	1, r13
	out.h	r13, 0x604[r0]
	out.h	r14, 0x600[r0]
.Lout:
#ifndef DEV_HWDEBUG_LIGHT
	DBG_AT	0
#endif
	ld.w	0[sp], r12
	ld.w	4[sp], r13
	ld.w	8[sp], r14
	add	12, sp
#ifdef DEV_HWDEBUG_LIGHT
	jr	_pcfx_dbg_light
#endif
	ld.w	0[sp], r10
	ld.w	4[sp], r11
	add	8, sp
	reti
	.size	_pcfx_rainbow_arm, .-_pcfx_rainbow_arm

/* pcfx_watch_kick in platform/pcfx_support.c.  Same frame as above, for the panel. */
	.type	_pcfx_watch_check, @function
	.section .text._pcfx_watch_check,"ax"
_pcfx_watch_check:
	add	-12, sp
	st.w	r12, 0[sp]
	st.w	r13, 4[sp]
	st.w	r14, 8[sp]
	movhi	hi(_g_pcfx_watch), r0, r11
	ld.w	lo(_g_pcfx_watch)[r11], r12
	cmp	0, r12
	be	.Lawake
	movhi	hi(_g_ms_irq), r0, r13
	ld.w	lo(_g_ms_irq)[r13], r13
	sub	r12, r13		/* ms since then */
	movea	PCFX_WATCH_MS, r0, r14
	cmp	r14, r13
	blt	.Lawake			/* signed: the kick is rounded up */
	jr	_pcfx_stuck_entry
.Lawake:
	ld.w	0[sp], r12
	ld.w	4[sp], r13
	ld.w	8[sp], r14
	add	12, sp
	jr	_pcfx_watch_back
	.size	_pcfx_watch_check, .-_pcfx_watch_check

/* The game has stopped inside something: say where, on the fatal error panel.  No way
 * back.  EIPC is the interrupted instruction; r10..r14 and the 20 bytes they are saved in
 * are this handler's. */
	.type	_pcfx_stuck_entry, @function
	.section .text._pcfx_stuck_entry,"ax"
_pcfx_stuck_entry:
	stsr	eipc, r6
	mov	lp, r7
	addi	20, sp, r8
	movhi	hi(__stack), r0, sp
	movea	lo(__stack), sp, sp
	addi	-0x1000, sp, sp		/* below what pcfx_stuck reads; the frames there are done for */
	jr	_pcfx_stuck
	.size	_pcfx_stuck_entry, .-_pcfx_stuck_entry

#ifdef DEV_HWDEBUG_LIGHT
/* The end of the handler, behind its work with KING: record, then return.  r10 and r11
 * are saved. */
	.macro	DBG_HEX_ON	digits
	mov	\digits, r11
1:	mov	r10, r12
	shr	28, r12
	add	r13, r12
	out.h	r12, 0x504[r0]
	shl	4, r10
	add	-1, r11
	bne	1b
	.endm
	.macro	DBG_SEEK	cell
	out.h	r0, 0x500[r0]
	movea	\cell, r0, r11
	out.h	r11, 0x504[r0]
	mov	2, r11
	out.h	r11, 0x500[r0]
	.endm
	.type	_pcfx_dbg_light, @function
	.section .text._pcfx_dbg_light,"ax"
_pcfx_dbg_light:
	movhi	hi(_g_dbg_gate), r0, r10
	ld.w	lo(_g_dbg_gate)[r10], r11
	cmp	0, r11
	be	2f
	mov	2, r11
	st.w	r11, lo(_g_dbg_gate)[r10]
	add	-8, sp
	st.w	r12, 0[sp]
	st.w	r13, 4[sp]
	movea	DBG_BAT - 0x10000, r0, r13
	stsr	eipc, r10
	shl	8, r10
	DBG_SEEK DBG_ISR_PC
	DBG_HEX_ON 6
	mov	lp, r10
	shl	8, r10
	DBG_SEEK DBG_ISR_LP
	DBG_HEX_ON 6
	DBG_SEEK DBG_LIGHT_AT
	out.h	r13, 0x504[r0]		/* 0: the handler is through */
	addi	36, r13, r12
	out.h	r12, 0x504[r0]		/* two blanks */
	out.h	r12, 0x504[r0]
	movhi	hi(_g_ms_irq), r0, r10
	ld.w	lo(_g_ms_irq)[r10], r10
	shl	24, r10
	DBG_HEX_ON 2
	DBG_SEEK DBG_LIGHT_AT		/* for DBG_AT in the next one */
	ld.w	0[sp], r12
	ld.w	4[sp], r13
	add	8, sp
2:	ld.w	0[sp], r10
	ld.w	4[sp], r11
	add	8, sp
	reti
	.size	_pcfx_dbg_light, .-_pcfx_dbg_light
#elif defined(DEV_HWDEBUG)
/* PC, LP and SP of the interrupted code and a count, straight into VDC-B's text cells. */
	.macro	DBG_HEX	cell, digits
	out.h	r0, 0x500[r0]
	movea	\cell, r0, r11
	out.h	r11, 0x504[r0]
	mov	2, r11
	out.h	r11, 0x500[r0]
	mov	\digits, r11
1:	mov	r10, r12
	shr	28, r12
	add	r13, r12
	out.h	r12, 0x504[r0]
	shl	4, r10
	add	-1, r11
	bne	1b
	.endm
	.type	_pcfx_dbg_irq, @function
	.section .text._pcfx_dbg_irq,"ax"
_pcfx_dbg_irq:
	movhi	hi(_g_dbg_gate), r0, r11
	ld.w	lo(_g_dbg_gate)[r11], r11
	cmp	0, r11
	be	2f
	add	-8, sp
	st.w	r12, 0[sp]
	st.w	r13, 4[sp]
	movea	DBG_BAT - 0x10000, r0, r13
	stsr	eipc, r10
	shl	8, r10
	DBG_HEX	DBG_ISR_PC, 6
	mov	lp, r10
	shl	8, r10
	DBG_HEX	DBG_ISR_LP, 6
	addi	16, sp, r10
	shl	8, r10
	DBG_HEX	DBG_ISR_SP, 6
	movhi	hi(_g_ms_irq), r0, r10
	ld.w	lo(_g_ms_irq)[r10], r10
	shl	24, r10
	DBG_HEX	DBG_ISR_TT, 2
	ld.w	0[sp], r12
	ld.w	4[sp], r13
	add	8, sp
2:	jr	_pcfx_dbg_irq_back
	.size	_pcfx_dbg_irq, .-_pcfx_dbg_irq

	.global	_dbg_irq_save
	.type	_dbg_irq_save, @function
	.section .text._dbg_irq_save,"ax"
_dbg_irq_save:
	mov	lp, r6
	jr	_dbg_irq_saved
	.size	_dbg_irq_save, .-_dbg_irq_save
#endif

	.global	_g_pcfx_rainbow_blocks
	.global	_g_pcfx_quiet
	.section .bss._g_pcfx_quiet,"aw",@nobits
	.balign	4
_g_pcfx_quiet:
	.space	4
	.section .bss._g_pcfx_rainbow_blocks,"aw",@nobits
	.balign	4
_g_pcfx_rainbow_blocks:
	.space	8			/* the count, then g_ms_irq at the last arm */
