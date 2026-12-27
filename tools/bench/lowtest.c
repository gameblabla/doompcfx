/* Does the BIOS's file system use low RAM?  Append to platform/pcfx_save.c, call
 * LowTest() before D_DoomMainSetup's PCFX_SaveInit, and read g_lowtest from a RAM
 * dump.  2026-12-27, retail BIOS in pcfxemu: every call succeeds, nchg all 0. */
typedef unsigned char byte;
struct lowtest { int magic, rc[8]; unsigned nchg[4], first[4], last[4]; int same; } g_lowtest;
static byte lt_a[3000], lt_b[3000];

static byte lt_pat(unsigned i) { return (byte)(i * 7 + (i >> 8) + 0x35); }

static void lt_scan(int k)
{
    volatile byte *m = (volatile byte *)0;
    for (unsigned i = 0; i < 0x7f00; i++)
        if (m[i] != lt_pat(i))
        {
            if (!g_lowtest.nchg[k]++) g_lowtest.first[k] = i;
            g_lowtest.last[k] = i;
            m[i] = lt_pat(i);
        }
}

void LowTest(void)
{
    volatile byte *m = (volatile byte *)0;
    unsigned i;
    for (i = 0; i < 0x7f00; i++) m[i] = lt_pat(i);
    for (i = 0; i < sizeof lt_a; i++) lt_a[i] = (byte)(i * 13 + 5);
    lt_scan(0);
    g_lowtest.rc[0] = PCFX_SaveInit(); lt_scan(1);
    g_lowtest.rc[1] = PCFX_SaveDeviceAvailable(0);
    g_lowtest.rc[2] = PCFX_SaveDeviceAvailable(1);
    PCFX_SaveSetDevice(0); lt_scan(2);
    g_lowtest.rc[3] = PCFX_SaveStore("LOWTEST.DAT", lt_a, sizeof lt_a);
    g_lowtest.rc[4] = PCFX_SaveLoad("LOWTEST.DAT", lt_b, sizeof lt_b);
    g_lowtest.same = !memcmp(lt_a, lt_b, sizeof lt_a); lt_scan(3);
    g_lowtest.magic = 0x4c4f5754;
}
