/* Low RAM: r0-relative renderer state.
 *
 * The program is loaded at 0x8000.  An address below that needs no base
 * register: `ld.w 0x7000[r0]` is one instruction where a global takes `movhi`
 * and a wait for the base.  Everything here also lies in ONE 2 KiB DRAM page, so
 * the wall loop and the run list do not close each other's page.
 *
 * What the BIOS keeps there once a program runs is 0x7F00-0x7FFF (its RAM vector
 * table is at 0x7FD8); no linker script puts anything below 0x7C00.
 * tools/bench/lowtest.c fills 0x0000-0x7EFF with a pattern, then has the BIOS
 * probe, write and read backup RAM: it changes none of it.
 *
 *   0x1C00  viewangletox   8 KiB   |
 *   0x3C00  zlight         8 KiB   |  tables, filled by R_LowTables
 *   0x5C00  scalelight     3 KiB   |
 *   0x6800  projtab        2 KiB   |
 *   0x7000  the state and run list of the view being drawn
 *   0x7800  free
 *   0x7F00  BIOS
 *
 * All of it can be lost at any time a view is not being drawn: pcfx_low_valid = 0
 * has it filled again.  PCFX_SaveInit does that before the BIOS's file system is
 * used. */
#ifndef PCFX_LOW_H
#define PCFX_LOW_H

#define PCFX_LOW_VIEWANGLETOX   0x1C00
#define PCFX_LOW_ZLIGHT         0x3C00
#define PCFX_LOW_SCALELIGHT     0x5C00
#define PCFX_LOW_PROJTAB        0x6800

#define PCFX_LOW_BASE   0x7000
#define PCFX_LOW_SIZE   0x0800
#define PCFX_LOW_SAVE   0x77C0      /* registers of the kernels, 11 words */

#ifndef __ASSEMBLER__
extern int pcfx_low_valid;
#endif

#endif
