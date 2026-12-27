/* memset and memcpy, in front of the C library's.
 *
 * newlib-nano's memset stores one byte at a time (~3 clk a byte), and its memcpy
 * goes to and fro between two 2 KiB DRAM pages every second word (+3 clk each
 * way).  These work in blocks of eight words. */

	.section .text._memset,"ax"
	.global	_memset
	.type	_memset, @function
_memset:				/* r6 dest, r7 value, r8 bytes -> r10 dest */
	mov	r6, r10
	andi	0xff, r7, r7
	mov	r7, r9
	shl	8, r9
	or	r9, r7
	mov	r7, r9
	shl	16, r9
	or	r9, r7
	cmp	4, r8
	bl	5f
1:	andi	3, r6, r0		/* bytes up to a word address */
	be	2f
	st.b	r7, 0[r6]
	add	1, r6
	add	-1, r8
	br	1b
2:	addi	-32, r8, r8
	bn	4f
3:	st.w	r7, 0[r6]
	st.w	r7, 4[r6]
	st.w	r7, 8[r6]
	st.w	r7, 12[r6]
	st.w	r7, 16[r6]
	st.w	r7, 20[r6]
	addi	-32, r8, r8
	st.w	r7, 24[r6]
	st.w	r7, 28[r6]
	addi	32, r6, r6
	addi	0, r8, r0
	bp	3b
4:	addi	32, r8, r8		/* 0..31 bytes left */
	add	-4, r8
	bn	6f
7:	st.w	r7, 0[r6]
	add	4, r6
	add	-4, r8
	bp	7b
6:	add	4, r8
5:	cmp	0, r8
	be	9f
8:	st.b	r7, 0[r6]
	add	1, r6
	add	-1, r8
	bne	8b
9:	jmp	[lp]
	.size	_memset, .-_memset

	.section .text._memcpy,"ax"
	.global	_memcpy
	.type	_memcpy, @function
_memcpy:				/* r6 dest, r7 source, r8 bytes -> r10 dest */
	mov	r6, r10
	mov	r6, r9
	or	r7, r9
	andi	3, r9, r0
	bne	5f			/* not both at a word address: bytes */
	addi	-32, r8, r8
	bn	4f
3:	ld.w	0[r7], r9
	ld.w	4[r7], r11
	ld.w	8[r7], r12
	ld.w	12[r7], r13
	ld.w	16[r7], r14
	ld.w	20[r7], r15
	ld.w	24[r7], r16
	ld.w	28[r7], r17
	addi	32, r7, r7
	st.w	r9, 0[r6]
	st.w	r11, 4[r6]
	st.w	r12, 8[r6]
	st.w	r13, 12[r6]
	st.w	r14, 16[r6]
	st.w	r15, 20[r6]
	addi	-32, r8, r8
	st.w	r16, 24[r6]
	st.w	r17, 28[r6]
	addi	32, r6, r6
	addi	0, r8, r0
	bp	3b
4:	addi	32, r8, r8		/* 0..31 bytes left */
	add	-4, r8
	bn	6f
7:	ld.w	0[r7], r9
	add	4, r7
	add	-4, r8
	st.w	r9, 0[r6]
	add	4, r6
	addi	0, r8, r0
	bp	7b
6:	add	4, r8
5:	cmp	0, r8
	be	9f
8:	ld.b	0[r7], r9
	add	1, r7
	add	-1, r8
	st.b	r9, 0[r6]
	add	1, r6
	cmp	0, r8
	bne	8b
9:	jmp	[lp]
	.size	_memcpy, .-_memcpy
