/* pcfx_kingtest.c -- -DDEV_KINGTEST: can an interrupt hang KING?  docs/king-hang-test.md
 *
 * Main thread: streams a pattern to (or from) KRAM and compares it with interrupts off.
 * Timer interrupt: one of the jobs in pcfx_kingtest_irq.S, or the game's own handler.
 * Each test changes one thing.  The screen is VDC background only and names the test
 * before it starts, so it stays readable when KING or the CPU is dead. */
#ifdef DEV_KINGTEST
#include <stdint.h>
#include <pcfx/std.h>
#include <pcfx/v810.h>
#include <pcfx/timer.h>
#include <pcfx/contrlr.h>
#include "pcfx.h"
#include "pcfx_kram.h"
#include "pcfx_time.h"
#include "pcfx_text.h"
#include "pcfx_present.h"
#include "pcfx_kingtest.h"
#include "sounds.h"

extern void pcfx_timer_irq(void), kt_irq(void);
extern void kt_job_none(void);
extern void V_SetPalette(int pal);
extern int  I_StartSound(int id, int channel, int vol, int sep, int is_player);
extern void I_SetRainbowActive_e32(int on);
extern void I_PlaySong(int handle, int looping);
extern void I_SetMusicVolume(int volume);
extern void pcfx_cdda_pump(void);
extern uint32_t kt_pad(void);                   /* i_system_pcfx.c */
extern volatile uint32_t g_pcfx_nmi_count;

volatile uint32_t kt_ticks, kt_streaming, kt_cuts, kt_pre, kt_post, kt_cg, kt_vdc_n, kt_armed, kt_vdc_busy;
void (*volatile kt_job)(void) = kt_job_none;

enum { WRITE, SHORT, READ, ATOMIC, ALU };       /* what the main thread does */
enum { SND = 1, SKY = 2, GAME = 4, NOPUMP = 8 };        /* sounds, sky on, the game's handler */

/* 358 timer ticks of 15 clk = 4 kHz, four times the game's rate.  The first round (tests
 * at 9.6 kHz that touched KING from the interrupt, git history or docs/king-hang-test.md)
 * ran clean on the console; only the game's own handler hung it.  So: that handler first,
 * then its parts, then the game's handler with one thing changed. */
extern void kt_irq_raster(void), kt_irq_flip(void), kt_irq_arm(void), kt_irq_both(void),
            kt_game_wait(void), kt_game_vdc(void);
static const struct test {
    const char *name;
    void (*irq)(void);
    uint16_t period, secs;
    uint8_t main, flags, expect;                /* expect: errors are right here */
} T[] = {
    { "GAME IRQ, HUNG LAST TIME", pcfx_timer_irq, 358, 60, WRITE,  SND | SKY | GAME, 0 },
    { "IRQ ONLY COUNTS",        kt_irq,         358,  40, WRITE,  SND | SKY, 0 },
    { "READS RASTER",           kt_irq_raster,  358,  60, WRITE,  SND | SKY, 0 },
    { "RASTER, FLIP",           kt_irq_flip,    358,  60, WRITE,  SND | SKY, 0 },
    { "RASTER, SKY ARM",        kt_irq_arm,     358,  60, WRITE,  SND | SKY, 0 },
    { "RASTER, FLIP, ARM",      kt_irq_both,    358,  60, WRITE,  SND | SKY, 0 },
    { "GAME, IRQ OFF IN RUNS",  pcfx_timer_irq, 358,  60, ATOMIC, SND | SKY | GAME, 0 },
    { "GAME, WAIT FIRST",       kt_game_wait,   358,  60, WRITE,  SND | SKY | GAME, 0 },
    { "GAME, VDC WRITE FIRST",  kt_game_vdc,    358,  60, WRITE,  SND | SKY | GAME, 0 },
    { "GAME, WAIT + OFF IN RUNS", kt_game_wait, 358,  60, ATOMIC, SND | SKY | GAME, 0 },
    { "GAME, NO SOUNDS",        pcfx_timer_irq, 358,  60, WRITE,  SKY | GAME, 0 },
    { "GAME, NO SKY",           pcfx_timer_irq, 358,  60, WRITE,  SND | GAME, 0 },
    { "GAME, NO MUSIC PUMP",    pcfx_timer_irq, 358,  60, WRITE,  SND | SKY | GAME | NOPUMP, 0 },
    { "GAME, NO KRAM WRITES",   pcfx_timer_irq, 358,  60, ALU,    SND | SKY | GAME, 0 },
};
#define NT ((int)(sizeof T / sizeof *T))

struct result { uint32_t runs, bad, cuts; };
struct kt_state {                               /* for a RAM dump: symbol g_kt */
    uint32_t magic, now, pass;
    struct result r[NT];
    uint32_t bad_at, bad_got, bad_want, bad_test;
} g_kt;

#define CG_UNIT 1024u           /* KRAM words, KRAM_CG_UNIT in i_system_pcfx.c */
#define RUN     192u
#define RUNS    8u                              /* in one chunk */
static uint16_t s_buf[RUN];
static uint32_t s_seed = 1;

/* ---- screen ---- */
static void num(int col, int row, uint32_t v, int digits)
{
    char s[12];
    int i = digits;
    s[i] = 0;
    while (i--) { s[i] = (char)('0' + v % 10u); v /= 10u; }
    pcfx_text_puts(col, row, s);
}
static void hex4(int col, int row, uint32_t v)
{
    char s[5];
    for (int i = 3; i >= 0; i--, v >>= 4) s[i] = "0123456789ABCDEF"[v & 15u];
    s[4] = 0;
    pcfx_text_puts(col, row, s);
}

static void screen(int now, int cursor, uint32_t secs)
{
    pcfx_text_begin();
    pcfx_text_puts(1, 1, "KING HANG TEST 2   PASS");
    num(25, 1, g_kt.pass, 3);
    if (now >= 0) {
        pcfx_text_puts(1, 3, "NOW");
        num(5, 3, (uint32_t)now + 1, 2);
        pcfx_text_puts(8, 3, T[now].name);
        num(5, 4, secs, 3);
        pcfx_text_puts(9, 4, "OF");
        num(12, 4, T[now].secs, 3);
        pcfx_text_puts(16, 4, "S  II:NEXT");
    } else {
        pcfx_text_puts(1, 3, "UP DOWN: FIRST TEST  RUN: GO");
        pcfx_text_puts(1, 4, "STARTS BY ITSELF IN");
        num(21, 4, secs, 2);
    }
    pcfx_text_puts(1, 6, "NR RESULT  BAD    CUT");
    for (int i = 0; i < NT; i++) {
        const struct result *r = &g_kt.r[i];
        int row = 7 + i;
        num(1, row, (uint32_t)i + 1, 2);
        if (i == cursor) pcfx_text_puts(0, row, ">");
        if (r->runs) {
            pcfx_text_puts(4, row, (r->bad != 0) == T[i].expect ? "OK" : "WRONG");
            num(10, row, r->bad > 99999u ? 99999u : r->bad, 5);
            if (T[i].flags & GAME) pcfx_text_puts(17, row, "GAME IRQ");
            else if (T[i].irq == kt_irq) num(17, row, r->cuts, 8);     /* the others do not count */
        }
    }
    if (g_kt.bad_test) {
        pcfx_text_puts(1, 23, "LAST BAD: TEST");
        num(16, 23, g_kt.bad_test, 2);
        pcfx_text_puts(1, 24, "AT      GOT      NOT");
        hex4(4, 24, g_kt.bad_at);
        hex4(13, 24, g_kt.bad_got);
        hex4(22, 24, g_kt.bad_want);
    }
    pcfx_text_puts(1, 25, "NMI");
    num(5, 25, g_pcfx_nmi_count, 6);
    /* the VDC jobs use VDC-B as well */
    uint32_t psw = pcfx_irq_save();
    kt_vdc_busy = 1;
    pcfx_text_present();
    kt_vdc_busy = 0;
    pcfx_irq_restore(psw);
}

/* ---- the work ---- */
static void bad(int t, uint32_t at, uint32_t got, uint32_t want)
{
    g_kt.r[t].bad++;
    if (T[t].expect) return;
    g_kt.bad_test = (uint32_t)t + 1;
    g_kt.bad_at = at; g_kt.bad_got = got; g_kt.bad_want = want;
}

static inline uint32_t step(uint32_t s) { return s * 25173u + 13849u; }

/* eight words computed, then written as fast as KING takes them */
static __attribute__((noinline)) uint32_t stream(uint32_t base, unsigned len, uint32_t s)
{
    kt_streaming = 1;
    king_kram_set_cursor(base, 1);
    for (unsigned n = 0; n < len; n += 4) {
        uint32_t a = step(s), b = step(a), c = step(b), d = step(c);
        write_kram((uint16_t)a);
        write_kram((uint16_t)b);
        write_kram((uint16_t)c);
        write_kram((uint16_t)d);
        s = d;
    }
    kt_streaming = 0;
    return s;
}

static __attribute__((noinline)) void fetch(uint32_t base)
{
    king_kram_set_read(base, 1);
    king_out_idx(KING_REG_KRAMWD);
    for (unsigned n = 0; n < RUN; n++) {
        uint16_t v;
        __asm__ volatile ("in.h 0x604[r0], %0" : "=r"(v));
        s_buf[n] = v;
    }
}

static uint32_t compare(int t, uint32_t base, uint32_t s)
{
    for (unsigned n = 0; n < RUN; n++) {
        s = step(s);
        if (s_buf[n] != (uint16_t)s) bad(t, base + n, s_buf[n], s & 0xFFFFu);
    }
    return s;
}

static void chunk(int t)
{
    const int kind = T[t].main;
    /* the two banks by turns: BG0 shows a page of one of them */
    static unsigned turn;
    uint32_t base = pcfx_fb_page_base(2u + (turn++ & 1u));
    uint32_t start = s_seed, s = start, psw;

    if (kind == ALU) {
        for (unsigned n = 0; n < 4000; n++) s = step(s);
        s_seed = s;
        return;
    }
    for (unsigned r = 0; r < RUNS; r++, base += RUN) {
        if (kind == WRITE)
            s = stream(base, RUN, s);
        else if (kind == SHORT)
            for (unsigned n = 0; n < RUN; n += 4) s = stream(base + n, 4, s);
        else {                                  /* ATOMIC; READ only fills here */
            psw = pcfx_irq_save();
            s = stream(base, RUN, s);
            pcfx_irq_restore(psw);
        }
    }
    base -= RUNS * RUN;
    s_seed = s;
    for (unsigned r = 0, c = start; r < RUNS; r++, base += RUN) {
        if (kind == READ) {
            kt_streaming = 1;
            fetch(base);
            kt_streaming = 0;
        } else {
            psw = pcfx_irq_save();
            fetch(base);
            pcfx_irq_restore(psw);
        }
        c = compare(t, base, c);
    }
}

static void handler(void (*h)(void), int period)
{
    uint32_t psw = pcfx_irq_save();
    irq_set_raw_handler(0x9, h);
    timer_set_period(period);
    timer_start(1);
    pcfx_irq_restore(psw);
}

static void run(int t)
{
    const struct test *p = &T[t];
    const int game = p->flags & GAME;
    uint32_t field = 0, shown = ~0u, ms0, snd = 0, held = kt_pad();
    unsigned last = 0;

    g_kt.now = (uint32_t)t + 1;
    screen(t, t, 0);
    video_wait_vsync();                         /* let it be seen before it starts */
    video_wait_vsync();
    if (p->flags & SKY) I_SetRainbowActive_e32(1);

    kt_ticks = kt_cuts = kt_vdc_n = 0;
    kt_pre = kt_post = 0;
    kt_cg = pcfx_fb_page_base(0) / CG_UNIT;
    ms0 = g_ms_irq;
    if (game) g_ms_irq = ms0 = 0;
    kt_armed = 0u - 1000u;
    handler(p->irq, p->period);

    /* time: fields of 59.94 Hz by the raster, which no handler can disturb */
    while (field / 60u < p->secs) {
        chunk(t);
        if (!game) g_ms_irq = ms0 + (uint32_t)(kt_ticks * (uint32_t)p->period) / 1432u;
        if (game && !g_pcfx_flip.pend) {        /* a flip is always waiting */
            g_pcfx_flip.cg = (int)kt_cg;
            g_pcfx_flip.scroll = 0;
            g_pcfx_flip.hscroll = (int)(field & 0xFFu);
            g_pcfx_flip.pend = 1;
        }
        unsigned r = pcfx_tetsu_raster_stable();
        if (r < last) field++;
        last = r;
        if ((p->flags & SND) && field - snd >= 10u) {   /* six a second, both voices */
            snd = field;
            I_StartSound(field & 1u ? sfx_pistol : sfx_shotgn, (int)(field & 1u), 60, 128, (int)(field & 1u));
        }
        if (!(p->flags & NOPUMP)) pcfx_cdda_pump();
        if (field / 60u != shown) {
            shown = field / 60u;
            g_kt.r[t].runs |= 1u;
            g_kt.r[t].cuts += kt_cuts; kt_cuts = 0;
            screen(t, t, shown);
            uint32_t pad = kt_pad();
            if (pad & ~held & JOY_II) break;        /* II */
            held = pad;
        }
    }
    g_kt.r[t].cuts += kt_cuts;

    if (game) while (g_pcfx_flip.pend && field++ < 2000000u) { }
    handler(pcfx_timer_irq, 1432);              /* the game's own again */
    if (p->flags & SKY) I_SetRainbowActive_e32(0);
    video_wait_vsync();
}

void PCFX_KingTest(void)
{
    int first = 0, wait = 8 * 60;
    uint32_t prev = kt_pad();

    V_SetPalette(0);
    pcfx_text_palette_now();
    pcfx_kram_fill_guarded(pcfx_fb_page_base(0), 0, KFB_PAGE_WORDS);
    g_kt.magic = 0x4B544553;                    /* "KTES" */
    I_SetRainbowActive_e32(1);                  /* reads the sky: before the music starts */
    I_SetRainbowActive_e32(0);
    I_SetMusicVolume(15);
    I_PlaySong(mus_e1m1, 1);

    while (wait > 0) {
        uint32_t pad = kt_pad(), down = pad & ~prev;
        prev = pad;
        if (down & JOY_UP) { first = (first + NT - 1) % NT; wait = 99 * 60; }   /* up */
        if (down & JOY_DOWN) { first = (first + 1) % NT; wait = 99 * 60; }        /* down */
        if (down & (JOY_RUN | JOY_I)) break;                                                /* RUN, I */
        pcfx_cdda_pump();
        screen(-1, first, (uint32_t)(wait-- + 59) / 60u);
        video_wait_vsync();
    }
    for (;;) {
        g_kt.pass++;
        for (int t = first; t < NT; t++) run(t);
        first = 0;
    }
}
#endif
