/* CPU exceptions.  The BIOS sends each of them through a jump in RAM (0x7FEC..0x7FFC)
 * to a dead end: whatever the cause, the picture just stood still.
 *
 *   NMI       A console raises one, now and then, after a load or store at a misaligned
 *             address (measured on hardware: pcfxemu's v810_cpu.c, v810_misalign), and
 *             nothing in the game wants an NMI.  The access is complete: return.
 *             An exception inside an interrupt or an exception comes here too (ECR's upper
 *             half has its code): returning would run into it again for ever, so it is
 *             shown like the others.
 *   DIV by 0  The registers are unchanged; go on behind the 2-byte instruction.
 *   others    Show what happened on the fatal error panel (pcfx_crash).
 *
 * Installed by pcfx_fault_init (platform/pcfx_support.c). */
	.global	_pcfx_nmi_entry
	.type	_pcfx_nmi_entry, @function
	.section .text._pcfx_nmi_entry,"ax"
_pcfx_nmi_entry:
	add	-8, sp
	st.w	r10, 0[sp]
	st.w	r11, 4[sp]
	stsr	ecr, r10
	shr	16, r10
	ori	0xFFD0, r0, r11
	cmp	r11, r10
	bne	.Ldouble
	movhi	hi(_g_pcfx_nmi_count), r0, r11
	movea	lo(_g_pcfx_nmi_count), r11, r11
	ld.w	0[r11], r10
	add	1, r10
	st.w	r10, 0[r11]
	ld.w	0[sp], r10
	ld.w	4[sp], r11
	add	8, sp
	reti				/* PSW.NP is set: from FEPC/FEPSW */
.Ldouble:
	stsr	fepc, r7
	mov	r10, r6
	jr	_pcfx_crash_double
	.size	_pcfx_nmi_entry, .-_pcfx_nmi_entry

	.global	_pcfx_div0_entry
	.type	_pcfx_div0_entry, @function
	.section .text._pcfx_div0_entry,"ax"
_pcfx_div0_entry:
	add	-8, sp
	st.w	r10, 0[sp]
	st.w	r11, 4[sp]
	movhi	hi(_g_pcfx_div0_pc), r0, r11
	movea	lo(_g_pcfx_div0_pc), r11, r11
	stsr	eipc, r10		/* the division itself */
	st.w	r10, 0[r11]
	add	2, r10
	ldsr	r10, eipc
	ld.w	0[sp], r10
	ld.w	4[sp], r11
	add	8, sp
	reti
	.size	_pcfx_div0_entry, .-_pcfx_div0_entry

/* No way back: the registers of the interrupted code are lost. */
	.global	_pcfx_crash_entry
	.type	_pcfx_crash_entry, @function
	.section .text._pcfx_crash_entry,"ax"
_pcfx_crash_entry:
	stsr	ecr, r6
	stsr	eipc, r7
_pcfx_crash_double:
	stsr	psw, r10
	movhi	0xF, r0, r11		/* NP and EP off, ID on: with NP set another */
	movea	0x3FFF, r11, r11	/* exception stops the CPU */
	and	r11, r10
	ori	0x1000, r10, r10
	ldsr	r10, psw
	mov	lp, r8
	mov	sp, r9
	movhi	hi(__stack), r0, sp	/* the old one may be what went wrong */
	movea	lo(__stack), sp, sp
	add	-16, sp
	jr	_pcfx_crash
	.size	_pcfx_crash_entry, .-_pcfx_crash_entry
