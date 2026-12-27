/* Block copies between KING KRAM and main RAM. */

/* Hit/replay path: cached words are contiguous, so four external-RAM loads
 * share a page and no packed-coordinate extraction remains. */
	.section .text._pcfx_span_cached16,"ax"
	.global	_pcfx_span_cached16
	.type	_pcfx_span_cached16, @function
_pcfx_span_cached16:
	cmp	0, r6
	be	19f
	cmp	4, r6
	bl	18f
17:
	ld.h	0[r7], r10
	ld.h	2[r7], r11
	ld.h	4[r7], r12
	ld.h	6[r7], r13
	add	8, r7

	out.h	r10, 0x604[r0]
	out.h	r11, 0x604[r0]
	out.h	r12, 0x604[r0]
	out.h	r13, 0x604[r0]

	add	-4, r6
	cmp	4, r6
	bnl	17b
18:	cmp	0, r6
	be	19f
20:	ld.h	0[r7], r10
	add	2, r7
	out.h	r10, 0x604[r0]
	add	-1, r6
	bne	20b
19:	jmp	[lp]
	.size	_pcfx_span_cached16, .-_pcfx_span_cached16

/* Restore a vertical framebuffer interval from the row-major opaque background
 * cache.  The caller programs KING's write cursor for one-row increments and
 * passes the source stride in bytes (256 for the 128-word logical view). */
	.section .text._pcfx_column_cached16,"ax"
	.global	_pcfx_column_cached16
	.type	_pcfx_column_cached16, @function
_pcfx_column_cached16:
	cmp	0, r6
	be	24f
23:
	ld.h	0[r7], r10
	add	r8, r7
	out.h	r10, 0x604[r0]
	add	-1, r6
	bne	23b
24:
	jmp	[lp]
	.size	_pcfx_column_cached16, .-_pcfx_column_cached16

/* Snapshot a sequential KRAM run into external RAM.  king_kram_set_read() has
 * already programmed KRAMRA; select the shared data register once here instead
 * of repeating that out.h for every read as the general read_kram() helper must. */
	.section .text._pcfx_kram_read_cached16,"ax"
	.global	_pcfx_kram_read_cached16
	.type	_pcfx_kram_read_cached16, @function
_pcfx_kram_read_cached16:
	mov	0x0e, r10
	out.h	r10, 0x600[r0]
	cmp	0, r6
	be	29f
	cmp	4, r6
	bl	28f
27:
	in.h	0x604[r0], r10
	in.h	0x604[r0], r11
	in.h	0x604[r0], r12
	in.h	0x604[r0], r13
	st.h	r10, 0[r7]
	st.h	r11, 2[r7]
	st.h	r12, 4[r7]
	st.h	r13, 6[r7]
	add	8, r7
	add	-4, r6
	cmp	4, r6
	bnl	27b
28:	cmp	0, r6
	be	29f
30:	in.h	0x604[r0], r10
	st.h	r10, 0[r7]
	add	2, r7
	add	-1, r6
	bne	30b
29:	jmp	[lp]
	.size	_pcfx_kram_read_cached16, .-_pcfx_kram_read_cached16
