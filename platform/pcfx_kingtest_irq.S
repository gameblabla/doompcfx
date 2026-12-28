/* pcfx_kingtest_irq.S -- the timer interrupt of the KING hang test (pcfx_kingtest.c).
 * kt_irq: count, wait kt_pre rounds, do what kt_job points to, wait kt_post rounds. */
#ifdef DEV_KINGTEST
#include "pcfx_kingtest.h"
#include "pcfx_sky.h"

	.macro	LOADV	sym, r
	movhi	hi(\sym), r0, \r
	ld.w	lo(\sym)[\r], \r
	.endm
	.macro	KREG	reg			/* select */
	movea	\reg, r0, r10
	out.h	r10, 0x600[r0]
	.endm

	.section .text._kt_irq,"ax"
	.global	_kt_irq
	.balign	4
_kt_irq:
	addi	-20, sp, sp
	st.w	r10, 0[sp]
	st.w	r11, 4[sp]
	st.w	r12, 8[sp]
	st.w	r13, 12[sp]
	st.w	r14, 16[sp]
	mov	3, r10
	out.h	r10, 0xF00[r0]
	movhi	hi(_kt_ticks), r0, r11
	ld.w	lo(_kt_ticks)[r11], r10
	add	1, r10
	st.w	r10, lo(_kt_ticks)[r11]
	LOADV	_kt_streaming, r12		/* 1 = the test is inside a KING stream */
	movhi	hi(_kt_cuts), r0, r11
	ld.w	lo(_kt_cuts)[r11], r10
	add	r12, r10
	st.w	r10, lo(_kt_cuts)[r11]
	LOADV	_kt_pre, r10
	cmp	0, r10
	be	2f
1:	add	-1, r10
	bne	1b
2:	LOADV	_kt_job, r10
	jmp	[r10]

	.global	_kt_job_none
_kt_job_none:
.Ldone:
	LOADV	_kt_post, r10
	cmp	0, r10
	be	2f
1:	add	-1, r10
	bne	1b
2:	ld.w	0[sp], r10
	ld.w	4[sp], r11
	ld.w	8[sp], r12
	ld.w	12[sp], r13
	ld.w	16[sp], r14
	addi	20, sp, sp
	reti

/* leaves KING's select on KRAMRA: what a lost restore looks like, and harmless */
	.global	_kt_job_bad
_kt_job_bad:
	KREG	0x0C
	jr	.Ldone

/* only read the select and write it back */
	.global	_kt_job_select
_kt_job_select:
	in.h	0x600[r0], r14
	andi	0x7F, r14, r14
	out.h	r14, 0x600[r0]
	jr	.Ldone

/* the page flip of pcfx_timer_irq.S, to the page that is shown already */
	.global	_kt_job_flip
_kt_job_flip:
	in.h	0x600[r0], r14
	andi	0x7F, r14, r14
	LOADV	_kt_cg, r12
	KREG	0x21
	out.h	r12, 0x604[r0]
	KREG	0x23
	out.h	r12, 0x604[r0]
	KREG	0x31
	out.h	r0, 0x604[r0]
	out.b	r0, 0x200[r0]
	out.h	r14, 0x600[r0]
	jr	.Ldone

/* the sky arm of pcfx_timer_irq.S with the transfer left off */
	.global	_kt_job_sky
_kt_job_sky:
	in.h	0x600[r0], r14
	andi	0x7F, r14, r14
	KREG	0x40
	out.h	r0, 0x604[r0]
	KREG	0x41
	out.w	r0, 0x604[r0]
	KREG	0x42
	movea	PCFX_SKY_TRANSFER_START, r0, r13
	out.h	r13, 0x604[r0]
	KREG	0x43
	movea	PCFX_SKY_BLOCK_COUNT, r0, r12
	out.h	r12, 0x604[r0]
	KREG	0x44
	out.h	r0, 0x604[r0]
	KREG	0x40
	out.h	r0, 0x604[r0]
	out.h	r14, 0x600[r0]
	jr	.Ldone

/* no KING: address and data pairs to VDC-B, as the freeze recorder does. Word n of all
 * goes to KT_VRAM + n % KT_VRAM_WORDS. */
	.global	_kt_job_vdc
_kt_job_vdc:
	movhi	hi(_kt_vdc_n), r0, r11
	ld.w	lo(_kt_vdc_n)[r11], r12
	mov	KT_VDC_WRITES, r13
	mov	2, r14
1:	out.h	r0, 0x500[r0]
	andi	KT_VRAM_WORDS - 1, r12, r10
	addi	KT_VRAM, r10, r10
	out.h	r10, 0x504[r0]
	out.h	r14, 0x500[r0]
	out.h	r12, 0x504[r0]
	add	1, r12
	add	-1, r13
	bne	1b
	st.w	r12, lo(_kt_vdc_n)[r11]
	jr	.Ldone

/* ---- the game's handler (pcfx_timer_irq.S) taken apart ----------------------------
 * Same instructions in the same order up to the raster read, but it counts kt_ticks and
 * leaves the ms clock to the main thread.  flip: BG0 and pan registers in every tick in
 * vertical blanking.  arm: the sky transfer, once per field (32 ticks of 4 kHz = 8 ms). */
	.macro	GAMEIRQ	name, flip, arm
	.section .text._\name,"ax"
	.global	_\name
	.balign	4
_\name:
	add	-8, sp
	st.w	r10, 0[sp]
	st.w	r11, 4[sp]
	mov	3, r10
	out.h	r10, 0xF00[r0]
	movhi	hi(_kt_ticks), r0, r11
	movea	lo(_kt_ticks), r11, r11
	ld.w	0[r11], r10
	add	1, r10
	st.w	r10, 0[r11]
	in.h	0x300[r0], r10
	shl	18, r10
	shr	23, r10
	addi	-21, r10, r10
	movea	202, r0, r11			/* 21..222: nothing to do */
	cmp	r11, r10
	bnl	1f
	jr	.Lout_\name
1:	addi	-12, sp, sp
	st.w	r12, 0[sp]
	st.w	r13, 4[sp]
	st.w	r14, 8[sp]
.if \flip
2:	in.h	0x300[r0], r10
	in.h	0x300[r0], r14
	shl	18, r10
	shr	23, r10
	shl	18, r14
	shr	23, r14
	cmp	r10, r14
	bne	2b
	addi	-21, r10, r10
	movea	241, r0, r14
	cmp	r14, r10
	bl	3f
	LOADV	_kt_cg, r12
	in.h	0x600[r0], r14
	andi	0x7F, r14, r14
	KREG	0x21
	out.h	r12, 0x604[r0]
	KREG	0x23
	out.h	r12, 0x604[r0]
	KREG	0x31
	out.h	r0, 0x604[r0]
	out.b	r0, 0x200[r0]
	out.h	r14, 0x600[r0]
3:
.endif
.if \arm
	LOADV	_kt_ticks, r13
	movhi	hi(_kt_armed), r0, r11
	ld.w	lo(_kt_armed)[r11], r10
	mov	r13, r14
	sub	r10, r14
	movea	32, r0, r10
	cmp	r10, r14
	bl	5f
4:	in.h	0x300[r0], r10
	in.h	0x300[r0], r14
	shl	18, r10
	shr	23, r10
	shl	18, r14
	shr	23, r14
	cmp	r10, r14
	bne	4b
	addi	-(PCFX_SKY_TRANSFER_START - 1), r10, r10
	movea	(16 * PCFX_SKY_BLOCK_COUNT + 18), r0, r14
	cmp	r14, r10
	bl	5f
	st.w	r13, lo(_kt_armed)[r11]
	in.h	0x600[r0], r14
	andi	0x7F, r14, r14
	KREG	0x40
	out.h	r0, 0x604[r0]
	KREG	0x41
	out.w	r0, 0x604[r0]
	KREG	0x42
	movea	PCFX_SKY_TRANSFER_START, r0, r13
	out.h	r13, 0x604[r0]
	KREG	0x43
	movea	PCFX_SKY_BLOCK_COUNT, r0, r12
	out.h	r12, 0x604[r0]
	KREG	0x44
	out.h	r0, 0x604[r0]
	KREG	0x40
	mov	1, r13
	out.h	r13, 0x604[r0]
	out.h	r14, 0x600[r0]
5:
.endif
	ld.w	0[sp], r12
	ld.w	4[sp], r13
	ld.w	8[sp], r14
	addi	12, sp, sp
.Lout_\name:
	ld.w	0[sp], r10
	ld.w	4[sp], r11
	add	8, sp
	reti
	.endm

	GAMEIRQ	kt_irq_raster, 0, 0
	GAMEIRQ	kt_irq_flip, 1, 0
	GAMEIRQ	kt_irq_arm, 0, 1
	GAMEIRQ	kt_irq_both, 1, 1

/* The game's own handler behind a wait of about 300 clk, more than a KRAM write waits. */
	.section .text._kt_game_wait,"ax"
	.global	_kt_game_wait
	.balign	4
_kt_game_wait:
	add	-4, sp
	st.w	r10, 0[sp]
	movea	75, r0, r10
1:	add	-1, r10
	bne	1b
	ld.w	0[sp], r10
	add	4, sp
	jr	_pcfx_timer_irq

/* The game's own handler behind one harmless VDC-B write, as in both freeze recorders.
 * Not while the main thread uses VDC-B itself. */
	.section .text._kt_game_vdc,"ax"
	.global	_kt_game_vdc
	.balign	4
_kt_game_vdc:
	add	-4, sp
	st.w	r10, 0[sp]
	LOADV	_kt_vdc_busy, r10
	cmp	0, r10
	bne	1f
	out.h	r0, 0x500[r0]
1:	ld.w	0[sp], r10
	add	4, sp
	jr	_pcfx_timer_irq
#endif
