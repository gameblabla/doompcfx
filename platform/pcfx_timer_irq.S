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
 * That is 52 rasters or 3.3 ms, so at least two ticks land in it. Every tick
 * pays only for the raster read and compare below; the arm itself is out of line. */

/* The third job is the page flip that I_FinishUpdate_e32 left in g_pcfx_flip
 * (platform/pcfx_present.h): BG0's CG base and scroll and the sky's pan, in vertical
 * blanking, which is 23 rasters long where a tick comes every 16. */

#include "pcfx_sky.h"

#define FLIP_END	21	/* EVB = 22; the last line is margin */
#define TICK_IDLE	(RB_FIRST - FLIP_END)	/* rasters FLIP_END..RB_FIRST-1: nothing to do */

#define RB_FIRST	(PCFX_SKY_TRANSFER_START + 16 * PCFX_SKY_BLOCK_COUNT + 17)
#define RB_LAST		(PCFX_SKY_TRANSFER_START - 1)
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

	/* raster = port 0x300 bits 13..5 */
	in.h	0x300[r0], r10
	shl	18, r10
	shr	23, r10
	addi	-FLIP_END, r10, r10
	movea	TICK_IDLE, r0, r11
	cmp	r11, r10
	bnl	.Lrainbow
	ld.w	0[sp], r10
	ld.w	4[sp], r11
	add	8, sp
	reti
.Lrainbow:
	jr	_pcfx_rainbow_arm
	.size	_pcfx_timer_irq, .-_pcfx_timer_irq

/* Continuation of the handler: r10/r11 are already saved. */
	.type	_pcfx_rainbow_arm, @function
	.section .text._pcfx_rainbow_arm,"ax"
_pcfx_rainbow_arm:
	add	-12, sp
	st.w	r12, 0[sp]
	st.w	r13, 4[sp]
	st.w	r14, 8[sp]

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
	ld.w	0[sp], r12
	ld.w	4[sp], r13
	ld.w	8[sp], r14
	add	12, sp
	ld.w	0[sp], r10
	ld.w	4[sp], r11
	add	8, sp
	reti
	.size	_pcfx_rainbow_arm, .-_pcfx_rainbow_arm

	.global	_g_pcfx_rainbow_blocks
	.section .bss._g_pcfx_rainbow_blocks,"aw",@nobits
	.balign	4
_g_pcfx_rainbow_blocks:
	.space	8			/* the count, then g_ms_irq at the last arm */
