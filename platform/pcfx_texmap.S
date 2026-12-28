/* Software texture-mapping kernels for the NEC V810 / KING KRAM framebuffer.
 *
 *   pcfx_draw_walls    dense 64-row wall columns, wrapping
 *   pcfx_draw_posts    Doom posts, up to 128 texels        (sprites, masked walls)
 *   pcfx_draw_spans    dense 32x64 flats                   (floors, ceilings)
 *
 *   void pcfx_draw_xxx(const pcfx_run_t *first, const pcfx_run_t *end);
 *
 * Each draws a list of runs (pcfx_texmap.h; first < end, every count > 0).
 * Drawing from a list keeps the 1 KiB instruction cache: a kernel called for one
 * column at a time and its caller throw each other out on every column.
 *
 * WHAT SETS THE SPEED (see docs/v810-optimization.md)
 *   - The KRAM write latch takes 12 clk a word.  The I/O queue is two deep: a
 *     write waits until the write two before it is done.  So a pixel costs at
 *     least 12 clk whatever the CPU does, `out.h` in a row wait for most of
 *     that, and work placed between the writes is free.
 *   - One 2 KiB DRAM page is open at a time (+3 clk a change), and a load
 *     behind another load is 1 clk cheaper.  Texels and colormap words are
 *     therefore each read in groups of eight (walls) or four.
 *   - A branch waits for the flags of an ALU instruction right before it; the
 *     loop counter is stepped in front of the colormap loads.
 *
 * The loops are two-stage pipelines: they write the pixels of the previous
 * group while they compute the addresses of the next.  Some addresses go
 * through spare registers so that the last writes can wait until behind the
 * texel loads.  The count is rounded up to a group for the loads (the addresses
 * always lie in the texture page, or a few texels behind a post) and is exact
 * for the writes.
 *
 * COLORMAPS are indexed with the SIGNED texel (ld.b sign-extends): see
 * R_InitColormaps.  That saves a mask per pixel here.
 *
 * INTERRUPTS are off from the cursor of a run to its last pixel: the timer interrupt
 * uses KING too (flip, sky), and on a console it must not come between a select and its
 * data (pcfx.h).  It gets in between two runs, where KING's state is not needed: a run
 * is 192 pixels at most, about 0.1 ms, and a tick is 1 ms.
 *
 * REGISTERS  r29/r30 PSW with interrupts off / as it was
 *            r6 count  r7 position  r8 step  r9 texels  r10 colormap
 *            r11-r18 pixels  r19 r24 r25 r26 r28 spare addresses  r27 scratch
 *            r20 next run  r21 end  r22/r23 = 0x0D/0x0E, KING's KRAMWA/KRAMWD */

#include "pcfx_low.h"

	/* texel address of one pixel of a column; \sh = 32 - log2(rows) */
	.macro	col_addr d, sh
	mov	r7, \d
	shr	\sh, \d
	add	r9, \d
	add	r8, r7
	.endm

	/* the same for a span: ((pos >> 5) & 0x07e0) | (pos >> 27) */
	.macro	span_addr d, sh
	andi	0xfc00, r7, \d
	mov	r7, r27
	shr	5, \d
	shr	27, r27
	add	r27, \d
	add	r9, \d
	add	r8, r7
	.endm

	.macro	cmap_addr d
	add	\d, \d
	add	r10, \d
	.endm

	.macro	put r
	out.h	\r, 0x604[r0]
	.endm

	/* The registers go to low RAM, once for a whole list. */
	.macro	enter name
	.section .text._\name,"ax"
	.global	_\name
	.type	_\name, @function
_\name:
	st.w	r20, PCFX_LOW_SAVE+0[r0]
	st.w	r21, PCFX_LOW_SAVE+4[r0]
	st.w	r22, PCFX_LOW_SAVE+8[r0]
	st.w	r23, PCFX_LOW_SAVE+12[r0]
	st.w	r24, PCFX_LOW_SAVE+16[r0]
	st.w	r25, PCFX_LOW_SAVE+20[r0]
	st.w	r26, PCFX_LOW_SAVE+24[r0]
	st.w	r27, PCFX_LOW_SAVE+28[r0]
	st.w	r28, PCFX_LOW_SAVE+32[r0]
	st.w	r29, PCFX_LOW_SAVE+36[r0]
	st.w	r30, PCFX_LOW_SAVE+40[r0]
	stsr	psw, r30
	ori	0x1000, r30, r29
	mov	r6, r20
	mov	r7, r21
	mov	0x0d, r22
	mov	0x0e, r23
	.endm

	.macro	leave name
	ld.w	PCFX_LOW_SAVE+0[r0], r20
	ld.w	PCFX_LOW_SAVE+4[r0], r21
	ld.w	PCFX_LOW_SAVE+8[r0], r22
	ld.w	PCFX_LOW_SAVE+12[r0], r23
	ld.w	PCFX_LOW_SAVE+16[r0], r24
	ld.w	PCFX_LOW_SAVE+20[r0], r25
	ld.w	PCFX_LOW_SAVE+24[r0], r26
	ld.w	PCFX_LOW_SAVE+28[r0], r27
	ld.w	PCFX_LOW_SAVE+32[r0], r28
	ld.w	PCFX_LOW_SAVE+36[r0], r29
	ld.w	PCFX_LOW_SAVE+40[r0], r30
	jmp	[lp]
	.size	_\name, .-_\name
	.endm

	.macro	load_run
	ld.w	0[r20], r26		/* cursor */
	ld.w	4[r20], r6
	ld.w	8[r20], r7
	ld.w	12[r20], r8
	ld.w	16[r20], r9
	ld.w	20[r20], r10
	addi	24, r20, r20
	ldsr	r29, psw		/* interrupts off */
	.endm

/* ---- groups of eight (columns) ---------------------------------------------------- */
	.macro	kernel8 name, addr, sh
	enter	\name
	.balign	8
1:
	load_run
	out.h	r22, 0x600[r0]
	\addr	r11, \sh
	out.w	r26, 0x604[r0]
	\addr	r12, \sh
	\addr	r13, \sh
	\addr	r14, \sh
	out.h	r23, 0x600[r0]
	\addr	r15, \sh
	\addr	r16, \sh
	\addr	r17, \sh
	\addr	r18, \sh
	ld.b	0[r11], r11
	ld.b	0[r12], r12
	ld.b	0[r13], r13
	ld.b	0[r14], r14
	ld.b	0[r15], r15
	ld.b	0[r16], r16
	ld.b	0[r17], r17
	ld.b	0[r18], r18
	cmap_addr r11
	cmap_addr r12
	cmap_addr r13
	cmap_addr r14
	cmap_addr r15
	cmap_addr r16
	cmap_addr r17
	cmap_addr r18
	add	-8, r6
	ld.h	0[r11], r11
	ld.h	0[r12], r12
	ld.h	0[r13], r13
	ld.h	0[r14], r14
	ld.h	0[r15], r15
	ld.h	0[r16], r16
	ld.h	0[r17], r17
	ld.h	0[r18], r18
	ble	3f
2:	/* pixels 0..7 of the next group: r11 r19 r24 r12 r25 r26 r13 r28 */
	put	r11
	\addr	r11, \sh
	\addr	r19, \sh
	\addr	r24, \sh
	put	r12
	\addr	r12, \sh
	\addr	r25, \sh
	\addr	r26, \sh
	put	r13
	\addr	r13, \sh
	put	r14
	mov	r7, r28
	shr	\sh, r28
	put	r15
	add	r9, r28
	add	r8, r7
	add	-8, r6
	ld.b	0[r11], r11
	ld.b	0[r19], r19
	ld.b	0[r24], r24
	ld.b	0[r12], r12
	ld.b	0[r25], r25
	ld.b	0[r26], r26
	ld.b	0[r13], r13
	ld.b	0[r28], r28
	put	r16
	cmap_addr r11
	cmap_addr r19
	cmap_addr r24
	cmap_addr r12
	put	r17
	cmap_addr r25
	cmap_addr r26
	cmap_addr r13
	put	r18
	cmap_addr r28
	cmp	0, r6
	ld.h	0[r11], r11
	ld.h	0[r12], r14
	ld.h	0[r19], r12
	ld.h	0[r13], r17
	ld.h	0[r24], r13
	ld.h	0[r25], r15
	ld.h	0[r26], r16
	ld.h	0[r28], r18
	bgt	2b
3:	/* the last one to eight pixels: r6 = pixels - 8 */
	put	r11
	cmp	-7, r6
	be	9f
	put	r12
	cmp	-6, r6
	be	9f
	put	r13
	cmp	-5, r6
	be	9f
	put	r14
	cmp	-4, r6
	be	9f
	put	r15
	cmp	-3, r6
	be	9f
	put	r16
	cmp	-2, r6
	be	9f
	put	r17
	cmp	-1, r6
	be	9f
	put	r18
9:
	ldsr	r30, psw		/* and on: also changes the flags */
	cmp	r21, r20
	be	8f
	jr	1b
8:
	leave	\name
	.endm

/* ---- groups of four -----------------------------------------------------
 * Groups of eight for the spans gain 0.4 clk a pixel in the loop and lose it again
 * at the ends (measured): their cost is the seven instructions of an address. */
	.macro	kernel4 name, addr, sh
	enter	\name
	.balign	8
1:
	load_run
	out.h	r22, 0x600[r0]
	\addr	r11, \sh
	out.w	r26, 0x604[r0]
	\addr	r12, \sh
	\addr	r13, \sh
	\addr	r14, \sh
	out.h	r23, 0x600[r0]
	add	-4, r6
	mov	r0, r0
	ld.b	0[r11], r11
	ld.b	0[r12], r12
	ld.b	0[r13], r13
	ld.b	0[r14], r14
	cmap_addr r11
	cmap_addr r12
	cmap_addr r13
	cmap_addr r14
	cmp	0, r6
	ld.h	0[r11], r11
	ld.h	0[r12], r12
	ld.h	0[r13], r13
	ld.h	0[r14], r14
	ble	3f
2:
	put	r11
	\addr	r11, \sh
	put	r12
	\addr	r12, \sh
	put	r13
	\addr	r13, \sh
	\addr	r19, \sh
	ld.b	0[r11], r11
	ld.b	0[r12], r12
	ld.b	0[r13], r13
	ld.b	0[r19], r19
	put	r14
	cmap_addr r11
	cmap_addr r12
	cmap_addr r13
	cmap_addr r19
	add	-4, r6
	ld.h	0[r11], r11
	ld.h	0[r12], r12
	ld.h	0[r13], r13
	ld.h	0[r19], r14
	bgt	2b
3:	/* the last one to four pixels: r6 = pixels - 4 */
	put	r11
	cmp	-3, r6
	be	9f
	put	r12
	cmp	-2, r6
	be	9f
	put	r13
	cmp	-1, r6
	be	9f
	put	r14
9:
	ldsr	r30, psw		/* and on: also changes the flags */
	cmp	r21, r20
	bne	1b
	leave	\name
	.endm

	kernel8	pcfx_draw_walls, col_addr, 26
	kernel4	pcfx_draw_posts, col_addr, 25
	kernel4	pcfx_draw_spans, span_addr, 0
