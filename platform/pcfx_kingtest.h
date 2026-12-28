/* pcfx_kingtest.h -- -DDEV_KINGTEST: hardware test, docs/king-hang-test.md */
#ifndef PCFX_KINGTEST_H
#define PCFX_KINGTEST_H
#define KT_VRAM         0x5600      /* VDC-B words the VDC handler writes: free there */
#define KT_VRAM_WORDS   512
#define KT_VDC_WRITES   8           /* one interrupt */
#ifndef __ASSEMBLER__
void PCFX_KingTest(void);           /* does not return */
#endif
#endif
