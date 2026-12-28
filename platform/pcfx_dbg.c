/* pcfx_dbg.c -- the freeze recorder of -DDEV_HWDEBUG; see pcfx_dbg.h. */
#ifdef DEV_HWDEBUG
#include "pcfx_dbg.h"
#include "pcfx_low.h"

extern volatile uint32_t g_pcfx_nmi_count, g_pcfx_div0_pc;
extern const char _etext[];

volatile uint32_t g_dbg_gate;
static int s_on;

/* '0'-'9', 'A'-'Z', blank: 3x5, five rows of three bits */
static const uint16_t FONT[37] = {
    075557, 026227, 071747, 071717, 055711, 074717, 074757, 071222, 075757, 075717,
    025755, 065656, 034443, 065556, 074647, 074644, 034553, 055755, 072227, 011152,
    055655, 044447, 057755, 057775, 025552, 065644, 025573, 065655, 034216, 072222,
    055557, 055552, 055775, 055255, 055222, 071247, 0
};

static inline uint32_t off(void)
{
    uint32_t psw;
    __asm__ volatile ("stsr psw, %0" : "=r"(psw));
    __asm__ volatile ("ldsr %0, psw" : : "r"(psw | 0x1000u) : "memory");
    return psw;
}
static inline void back(uint32_t psw) { __asm__ volatile ("ldsr %0, psw" : : "r"(psw) : "memory"); }
static inline void seek(int chip, unsigned a)
{
    if (chip)
        __asm__ volatile ("out.h r0, 0x500[r0]\n\tout.h %0, 0x504[r0]\n\tout.h %1, 0x500[r0]" : : "r"(a), "r"(2));
    else
        __asm__ volatile ("out.h r0, 0x400[r0]\n\tout.h %0, 0x404[r0]\n\tout.h %1, 0x400[r0]" : : "r"(a), "r"(2));
}
static inline void put(int chip, unsigned v)
{
    if (chip) __asm__ volatile ("out.h %0, 0x504[r0]" : : "r"(v));
    else      __asm__ volatile ("out.h %0, 0x404[r0]" : : "r"(v));
}

#ifndef DEV_HWDEBUG_LIGHT
/* interrupts are off here */
static void hex_at(unsigned cell, uint32_t v, int digits)
{
    if (!g_dbg_gate) return;
    seek(1, cell);
    for (v <<= 32 - 4 * digits; digits--; v <<= 4)
        put(1, DBG_BAT + (v >> 28));
}
static __attribute__((noinline)) void hex(unsigned cell, uint32_t v, int digits)
{
    uint32_t psw = off();
    hex_at(cell, v, digits);
    back(psw);
}
#endif
static void label(unsigned cell, const char *s)
{
    uint32_t psw = off();
    seek(1, cell);
    for (; *s; s++)
        put(1, DBG_BAT + (*s >= 'A' ? *s - 'A' + 10 : 36));
    back(psw);
}

void dbg_init(void)
{
    uint32_t psw = off();
    seek(1, DBG_TILE * 16);
    for (int g = 0; g < 37; g++) {
        for (int y = 0; y < 8; y++) put(1, 0);      /* planes 0 and 1 */
        for (int y = 0; y < 8; y++) {
            unsigned three = y >= 1 && y < 6 ? (FONT[g] >> (15 - 3 * y)) & 7 : 0, line = 0;
            for (int b = 0; b < 3; b++)
                if (three & (4 >> b)) line |= 0xC0 >> (2 * b);
            put(1, line | (~line & 0xFF) << 8);     /* 2, 3: PLAYPAL 4 white, 8 black */
        }
    }
    back(psw);
}

#ifndef DEV_HWDEBUG_LIGHT
/* ---- what should not change ---- */
#define LOW_BYTES   (PCFX_LOW_BASE - PCFX_LOW_VIEWANGLETOX)
#define CHUNK       1024u
static uint32_t s_vec[64], s_low[LOW_BYTES / CHUNK], s_text[256];
static unsigned s_ntext, s_have, s_low_have, s_at, s_bad[3];
static uint32_t s_where;

static uint32_t sum(uint32_t at)
{
    uint32_t s = 0;
    for (const uint32_t *p = (const uint32_t *)at, *e = p + CHUNK / 4; p < e; p++)
        s = (s << 1 | s >> 31) ^ *p;
    return s;
}

void dbg_low_filled(void)
{
    for (unsigned i = 0; i < LOW_BYTES / CHUNK; i++)
        s_low[i] = sum(PCFX_LOW_VIEWANGLETOX + i * CHUNK);
    s_low_have = 1;
}

static void check(void)
{
    unsigned i;
    uint32_t v;
    for (i = 0; i < 64; i++)
        if ((v = ((volatile uint32_t *)0x7F00)[i]) != s_vec[i]) {
            s_vec[i] = v; s_bad[0]++; s_where = 0x7F00 + i * 4;
        }
    if (s_low_have && pcfx_low_valid) {
        i = s_at % (LOW_BYTES / CHUNK);
        v = sum(PCFX_LOW_VIEWANGLETOX + i * CHUNK);
        if (v != s_low[i]) { s_low[i] = v; s_bad[1]++; s_where = PCFX_LOW_VIEWANGLETOX + i * CHUNK; }
    }
    i = s_at % s_ntext;
    v = sum(0x8000 + i * CHUNK);
    if (v != s_text[i]) { s_text[i] = v; s_bad[2]++; s_where = 0x8000 + i * CHUNK; }
    s_at++;
}

#endif

/* ---- the display ---- */
int dbg_enabled(void) { return s_on; }

void pcfx_text_dbg_rows(void);

void dbg_enable(int on)
{
    if (on == s_on) return;
    s_on = on;
    g_dbg_gate = 0;
    if (!on) { pcfx_text_dbg_rows(); return; }
#ifndef DEV_HWDEBUG_LIGHT
    if (!s_have) {
        s_have = 1;
        s_ntext = ((uint32_t)_etext - 0x8000u) / CHUNK;
        if (s_ntext > 256) s_ntext = 256;
        for (unsigned i = 0; i < s_ntext; i++) s_text[i] = sum(0x8000 + i * CHUNK);
        for (unsigned i = 0; i < 64; i++) s_vec[i] = ((volatile uint32_t *)0x7F00)[i];
    }
#endif
    uint32_t psw = off();
    seek(0, DBG_CELL(0, 0));                /* the high nibbles: none */
    for (int i = 0; i < 32 * DBG_ROWS; i++) put(0, 0x40 + 63);
    back(psw);
#ifdef DEV_HWDEBUG_LIGHT
    label(DBG_CELL(0, 0), "PC       LP                     ");
#else
    label(DBG_CELL(0, 0), "PC       LP       SP            ");
    label(DBG_CELL(0, 1), "PH    IO        S      D        ");
    label(DBG_CELL(0, 2), "T          X      Y      A      ");
    label(DBG_CELL(0, 3), "V    L    C    N      W         ");
#endif
    g_dbg_gate = 1;
}

void dbg_vdc(int busy) { g_dbg_gate = s_on && !busy; }

#ifndef DEV_HWDEBUG_LIGHT
void dbg_phase(unsigned v)
{
    if (s_on) hex(DBG_CELL(3, 1), v & 0x80000000u ? 0x1F : v, 2);
}

void dbg_sound(int voice, int id) { hex(DBG_CELL(18, 1), (uint32_t)voice << 8 | id, 4); }

void dbg_frame(unsigned tic, int x, int y, unsigned angle)
{
    if (!s_on) return;
    check();
#ifdef DEV_HWDEBUG_FREEZE                   /* does the recorder show it?  1 CPU stopped, 2 loop with interrupts off,
                                             * 3 ordinary loop, 4 exception in an interrupt's state, 5 vectors and low RAM changed */
    if (tic >= 300) {
        if (DEV_HWDEBUG_FREEZE == 1) { off(); __asm__ volatile ("halt"); }
        if (DEV_HWDEBUG_FREEZE == 2) { dbg_irq_save(); for (;;) __asm__ volatile (""); }
        if (DEV_HWDEBUG_FREEZE == 3) for (;;) __asm__ volatile ("");
        if (DEV_HWDEBUG_FREEZE == 4) __asm__ volatile ("ldsr %0, psw\n\t.hword 0x6c00" : : "r"(0x5000));
        if (DEV_HWDEBUG_FREEZE == 5 && tic < 303) { *(volatile uint32_t *)0x7F10 ^= 1; *(volatile uint32_t *)0x3C00 ^= 1; }
    }
#endif
    hex(DBG_CELL(2, 2), tic, 8);
    hex(DBG_CELL(13, 2), x >> 16, 4);
    hex(DBG_CELL(20, 2), y >> 16, 4);
    hex(DBG_CELL(27, 2), angle >> 16, 4);
    hex(DBG_CELL(25, 1), g_pcfx_div0_pc, 6);
    hex(DBG_CELL(2, 3), s_bad[0], 2);
    hex(DBG_CELL(7, 3), s_bad[1], 2);
    hex(DBG_CELL(12, 3), s_bad[2], 2);
    hex(DBG_CELL(17, 3), g_pcfx_nmi_count, 4);
    hex(DBG_CELL(24, 3), s_where, 6);
}

/* pcfx_irq_save and pcfx_irq_restore of this build */
uint32_t dbg_irq_saved(uint32_t caller)    /* from _dbg_irq_save, pcfx_timer_irq.S */
{
    uint32_t psw = off();
    if (!(psw & 0x1000u))
        hex_at(DBG_CELL(9, 1), caller, 6);
    return psw;
}
__attribute__((noinline)) void dbg_irq_restore(uint32_t psw)
{
    if (!(psw & 0x1000u))
        hex_at(DBG_CELL(9, 1), 0, 6);
    back(psw);
}
#endif
#endif
