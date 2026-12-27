/* lz4_depack.S -- LZ4 block decompressor for the NEC V810 (PC-FX), GAS syntax.
 *
 * Derived from Rusty's port/pcfx/src/lz4.S (with a 2-byte LE clen wrapper for lz4_depack).
 *   unsigned lz4_depack(const void *src, void *dst);                      [u16 clen][raw LZ4 block]
 *   unsigned lz4_unpack(const void *src, unsigned srclen, void *dst);     returns the bytes written
 *
 * Any LZ4 block whose last sequence is literals, as every encoder makes them; matches may go back into the blocks before it. It writes nothing
 * outside the block, and reads up to 3 bytes behind src's end. Half the clocks of the byte loops it replaces (Martin Wendt's lz4_v810_decode):
 *  - up to 14 literals, or a match of up to 16, are all loaded, then all stored: a jump into the middle of a row of loads, another into the row
 *    of stores. No loop, so no branch that waits for flags, and DRAM changes its page three times a sequence and not twice a byte. The offset
 *    and the next token come in with the literals.
 *  - the lengths that go on in further bytes land in the same rows, on a jump out of them: the usual ones are not tested for it.
 *  - longer ones go 16 bytes a step, by words; where source and destination do not share an alignment the words are shifted together (wide).
 *  - a pattern of 1, 2 or 4 bytes is stored as words, without reading it again (fill).
 *  - from mshort to the end is less than 1 KB, the instruction cache: it cannot evict itself, wherever it is linked. What a block needs once, and
 *    the rare nearw, are in front of it. Keep it so.
 *
 * r6 src, r7 dst, r8 Lend (the other addresses are counted from it), r9 offset, r11 end of src, r12 literal length, then the next token,
 * r13 match length, r14-r29 data, r1 r10 r30 r31 scratch.
 */
	.text
	.balign	4
/* ---- a match over itself, 8 bytes back or more and a multiple of 4 ---- */
nearw:	ld.b	0[r10], r14
	ld.b	1[r10], r15
	ld.b	2[r10], r16
	ld.b	3[r10], r17
	cmp	4, r9
	be	fill
	andi	3, r7, r18
	mov	4, r19
	sub	r18, r19
	st.b	r14, 0[r7]
	st.b	r15, 1[r7]
	st.b	r16, 2[r7]
	st.b	r17, 3[r7]
	add	r19, r7
	add	r19, r10
	sub	r19, r13
	add	-8, r13
	blt	9f
1:	ld.w	0[r10], r14
	ld.w	4[r10], r15
	add	-8, r13
	st.w	r14, 0[r7]
	st.w	r15, 4[r7]
	movea	8, r10, r10
	movea	8, r7, r7
	bge	1b
9:	add	8, r13
	jr	mshort
final:	shr	2, r12			/* the block's last literals */
	be	2f
	mov	r6, r10
	sub	r12, r10
	mov	r7, r14
	sub	r12, r14
1:	ld.b	0[r10], r15
	add	1, r10
	add	-1, r12
	st.b	r15, 0[r14]
	movea	1, r14, r14
	bne	1b
2:	ld.w	44[sp], r10
	ld.w	0[sp], r20
	ld.w	4[sp], r21
	ld.w	8[sp], r22
	ld.w	12[sp], r23
	ld.w	16[sp], r24
	ld.w	20[sp], r25
	ld.w	24[sp], r26
	ld.w	28[sp], r27
	ld.w	32[sp], r28
	ld.w	36[sp], r29
	ld.w	40[sp], lp
	addi	48, sp, sp
	sub	r10, r7
	mov	r7, r10
	jmp	[lp]
	.global	_lz4_depack
_lz4_depack:
	ld.b	0[r6], r10
	ld.b	1[r6], r11
	mov	r7, r8
	andi	0xff, r10, r10
	andi	0xff, r11, r11
	shl	8, r11
	or	r11, r10
	bne	1f
	jmp	[lp]
1:	add	2, r6
	mov	r10, r7
	.global	_lz4_unpack
_lz4_unpack:
	addi	-48, sp, sp
	st.w	r20, 0[sp]
	st.w	r21, 4[sp]
	st.w	r22, 8[sp]
	st.w	r23, 12[sp]
	st.w	r24, 16[sp]
	st.w	r25, 20[sp]
	st.w	r26, 24[sp]
	st.w	r27, 28[sp]
	st.w	r28, 32[sp]
	st.w	r29, 36[sp]
	st.w	lp, 40[sp]
	st.w	r8, 44[sp]
	mov	r6, r11
	add	r7, r11
	mov	r8, r7
	movhi	hi(Lend), r0, r8
	movea	lo(Lend), r8, r8
	ld.b	0[r6], r12
	add	1, r6
	andi	0xff, r12, r12
	jr	next

	.balign	4
	.balign	4
	/* ---- match: up to 16 bytes, all loads, then all stores ---- */
mshort:	movea	Mend-Lend, r8, r31
	mov	r7, r10
mgo:	add	r13, r7
	add	r13, r10
	shl	2, r13
	sub	r9, r10
	sub	r13, r31
	movea	Mst-Mend, r31, r30
	jmp	[r31]
	.balign	4
	jr	mbig			/* 19: more bytes of length follow */
	jr	mbig			/* 18 */
	jr	mbig			/* 17 */
	ld.b	-16[r10], r29
	ld.b	-15[r10], r28
	ld.b	-14[r10], r27
	ld.b	-13[r10], r26
	ld.b	-12[r10], r25
	ld.b	-11[r10], r24
	ld.b	-10[r10], r23
	ld.b	-9[r10], r22
	ld.b	-8[r10], r21
	ld.b	-7[r10], r20
	ld.b	-6[r10], r19
	ld.b	-5[r10], r18
	ld.b	-4[r10], r17
	ld.b	-3[r10], r16
	ld.b	-2[r10], r15
	ld.b	-1[r10], r14
Mend:	jmp	[r30]
	.balign	4
	st.b	r29, -16[r7]
	st.b	r28, -15[r7]
	st.b	r27, -14[r7]
	st.b	r26, -13[r7]
	st.b	r25, -12[r7]
	st.b	r24, -11[r7]
	st.b	r23, -10[r7]
	st.b	r22, -9[r7]
	st.b	r21, -8[r7]
	st.b	r20, -7[r7]
	st.b	r19, -6[r7]
	st.b	r18, -5[r7]
	st.b	r17, -4[r7]
	st.b	r16, -3[r7]
	st.b	r15, -2[r7]
	st.b	r14, -1[r7]
Mst:
next:	andi	15, r12, r13
	shr	4, r12
	ld.b	0[r6], r9		/* in the shift's flag wait; the offset, if there are no literals */
	be	nolit
	mov	r8, r31
litgo:	add	r12, r6
	add	r12, r7
	shl	2, r12
	sub	r12, r31
	cmp	r11, r6
	movea	Lst-Lend, r31, r30
	bnl	final
	jmp	[r31]
	.balign	4
	jr	litext			/* 15: more bytes of length follow */
	ld.b	-14[r6], r27
	ld.b	-13[r6], r26
	ld.b	-12[r6], r25
	ld.b	-11[r6], r24
	ld.b	-10[r6], r23
	ld.b	-9[r6], r22
	ld.b	-8[r6], r21
	ld.b	-7[r6], r20
	ld.b	-6[r6], r19
	ld.b	-5[r6], r18
	ld.b	-4[r6], r17
	ld.b	-3[r6], r16
	ld.b	-2[r6], r15
	ld.b	-1[r6], r14
Lend:	ld.b	0[r6], r9
	ld.b	1[r6], r1
	ld.b	2[r6], r12
	jmp	[r30]
	.balign	4
	st.b	r27, -14[r7]
	st.b	r26, -13[r7]
	st.b	r25, -12[r7]
	st.b	r24, -11[r7]
	st.b	r23, -10[r7]
	st.b	r22, -9[r7]
	st.b	r21, -8[r7]
	st.b	r20, -7[r7]
	st.b	r19, -6[r7]
	st.b	r18, -5[r7]
	st.b	r17, -4[r7]
	st.b	r16, -3[r7]
	st.b	r15, -2[r7]
	st.b	r14, -1[r7]
Lst:
join:	andi	0xff, r1, r1
	andi	0xff, r9, r9
	shl	8, r1
	or	r1, r9
	andi	0xff, r12, r12		/* the next token, or the match length's first extension byte */
	add	3, r6
	add	4, r13
	cmp	r13, r9
	movea	Mend-Lend, r8, r31
	mov	r7, r10
	bnl	mgo
overlap:
	addi	-19, r13, r0
	be	mext
	jr	near
nolit:	ld.b	1[r6], r1
	ld.b	2[r6], r12
	andi	0xff, r1, r1
	andi	0xff, r9, r9
	shl	8, r1
	or	r1, r9
	andi	0xff, r12, r12		/* the next token, or the match length's first extension byte */
	add	3, r6
	add	4, r13
	cmp	r13, r9
	movea	Mend-Lend, r8, r31
	mov	r7, r10
	bnl	mgo
	br	overlap

	.balign	4
	/* ---- a match of 17 bytes or more ---- */
mbig:	shr	2, r13			/* undo */
	sub	r13, r7
	addi	-19, r13, r0
	be	mext
mlong:	movea	20, r0, r10
	cmp	r10, r9
	bl	near
	mov	r7, r10
	sub	r9, r10
	movea	mshort-Lend, r8, r1
	/* ---- wide: r13 (17 or more) bytes from r10 to r7; leaves the last 0..15 in r13; returns to r1; keeps r6 r8 r9 r11 r12 r30 r31 ---- */
wide:	ld.b	0[r10], r14
	ld.b	1[r10], r15
	ld.b	2[r10], r16
	ld.b	3[r10], r17
	andi	3, r7, r18
	mov	4, r19
	sub	r18, r19
	st.b	r14, 0[r7]
	st.b	r15, 1[r7]
	st.b	r16, 2[r7]
	st.b	r17, 3[r7]
	add	r19, r7
	add	r19, r10
	sub	r19, r13
	andi	3, r10, r18
	movea	32, r0, r19
	be	words
	sub	r18, r10
	shl	3, r18
	sub	r18, r19
	ld.w	0[r10], r21
	addi	-16, r13, r13
	blt	9f
1:	ld.w	4[r10], r22
	ld.w	8[r10], r23
	ld.w	12[r10], r24
	ld.w	16[r10], r25
	mov	r22, r26
	shr	r18, r21
	shl	r19, r26
	or	r26, r21
	mov	r23, r26
	shr	r18, r22
	shl	r19, r26
	or	r26, r22
	mov	r24, r26
	shr	r18, r23
	shl	r19, r26
	or	r26, r23
	mov	r25, r26
	shr	r18, r24
	shl	r19, r26
	or	r26, r24
	addi	-16, r13, r13
	st.w	r21, 0[r7]
	st.w	r22, 4[r7]
	st.w	r23, 8[r7]
	st.w	r24, 12[r7]
	mov	r25, r21
	movea	16, r10, r10
	movea	16, r7, r7
	bge	1b
9:	addi	16, r13, r13
	jmp	[r1]
	.balign	4
words:	addi	-16, r13, r13
	blt	9b
1:	ld.w	0[r10], r22
	ld.w	4[r10], r23
	ld.w	8[r10], r24
	ld.w	12[r10], r25
	addi	-16, r13, r13
	st.w	r22, 0[r7]
	st.w	r23, 4[r7]
	st.w	r24, 8[r7]
	st.w	r25, 12[r7]
	movea	16, r10, r10
	movea	16, r7, r7
	bge	1b
	addi	12, r13, r13
	blt	3f
2:	ld.w	0[r10], r22
	movea	4, r10, r10
	add	-4, r13
	st.w	r22, 0[r7]
	movea	4, r7, r7
	bge	2b
3:	add	4, r13
	jmp	[r1]

	/* ---- 15 literals or more ---- */
litext:	add	-15, r6
	add	-15, r7
	movea	15, r0, r12
1:	ld.b	0[r6], r10
	add	1, r6
	andi	0xff, r10, r10
	add	r10, r12
	addi	-255, r10, r0
	be	1b
	mov	r6, r30			/* the way from dst to src stays the same */
	sub	r7, r30
	mov	r6, r10
	mov	r13, r31		/* the token's match length */
	mov	r12, r13
	movea	litback-Lend, r8, r1
	mov	r31, r12
	jr	wide
litback: mov	r7, r6
	add	r30, r6
	mov	r13, r10
	cmp	15, r13
	mov	r12, r13
	bne	2f
	ld.b	0[r6], r14
	add	1, r6
	st.b	r14, 0[r7]
	add	1, r7
	add	-1, r10
2:	mov	r10, r12
	mov	r8, r31
	jr	litgo

mext:	addi	19, r12, r13
1:	addi	-255, r12, r0
	bne	2f
	ld.b	0[r6], r12
	add	1, r6
	andi	0xff, r12, r12
	add	r12, r13
	br	1b
2:	ld.b	0[r6], r12
	add	1, r6
	andi	0xff, r12, r12
	jr	mlong

	/* ---- offset below the length, or below 20 with a long one ---- */
near:	mov	r7, r10
	sub	r9, r10
	cmp	8, r13
	bl	bytes
	andi	3, r9, r0
	be	nearw
	cmp	2, r9
	bh	bytes
	ld.b	0[r10], r14
	mov	r14, r15
	be	1f
	br	2f
1:	ld.b	1[r10], r15
2:	mov	r14, r16
	mov	r15, r17
	br	fill
	/* a pattern of 1, 2 or 4 bytes: 8 of them, then a word of it again and again */
fill:	andi	3, r7, r18
	st.b	r14, 0[r7]
	st.b	r15, 1[r7]
	st.b	r16, 2[r7]
	st.b	r17, 3[r7]
	st.b	r14, 4[r7]
	st.b	r15, 5[r7]
	st.b	r16, 6[r7]
	st.b	r17, 7[r7]
	mov	8, r19
	sub	r18, r19		/* 5..8 bytes: to a word's start */
	add	r19, r7
	sub	r19, r13
	mov	4, r9
	ld.w	-4[r7], r14
	addi	-16, r13, r13
	blt	2f
1:	addi	-16, r13, r13
	st.w	r14, 0[r7]
	st.w	r14, 4[r7]
	st.w	r14, 8[r7]
	st.w	r14, 12[r7]
	movea	16, r7, r7
	bge	1b
2:	addi	12, r13, r13
	blt	4f
3:	add	-4, r13
	st.w	r14, 0[r7]
	movea	4, r7, r7
	bge	3b
4:	add	4, r13
	jr	mshort
bytes:	ld.b	0[r10], r14
	add	1, r10
	add	-1, r13
	st.b	r14, 0[r7]
	movea	1, r7, r7
	bne	bytes
	jr	next

