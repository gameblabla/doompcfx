/* rainbow_trellis.c -- rate/distortion HuC6271 RAINBOW encoder for the Doom sky.
 *
 * Host only; built and driven by gen_pcfx_sky.py, which also generates
 * rainbow_tables.h (Huffman codes, zigzag, DCT basis).  Reduced from the
 * toolchain's tools/rainbow/field.c (Time Gal PC-FX).
 *
 * MPCONV rounds every coefficient and offers 16 fixed quality steps.  This one
 * sends its own quantization tables for a continuous "strength" and picks, per
 * block, the AC levels (and per strip, the DC levels) with the lowest
 * error + lambda * bits: about 5 dB better luma on SKY1 at equal size. */
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "rainbow_tables.h"

#define MCUS 16                 /* 16x16 macroblocks in a 256-pixel strip   */
#define STRIP_BLOCKS (MCUS * 6) /* Y0 Y1 Y2 Y3 U V per macroblock           */

typedef struct { unsigned bits, count, pos; uint8_t *out; } Writer;

static void put(Writer *w, unsigned code, int n)
{
    w->bits = (w->bits << n) | code;
    w->count += n;
    while (w->count >= 8) {
        uint8_t b = w->bits >> (w->count -= 8);
        w->out[w->pos++] = b;
        if (b == 255) w->out[w->pos++] = 0;      /* byte stuffing */
    }
}

static int size_of(int v) { return v ? 32 - __builtin_clz(abs(v)) : 0; }

/* A run/size symbol and its magnitude bits; 0 if the chip has no such code. */
static int value(Writer *w, const int table[][2], int run, int v)
{
    int size = size_of(v), i = run * 16 + size;
    if (size > 9 || !table[i][1]) return 0;
    put(w, table[i][0], table[i][1]);
    if (size) put(w, v < 0 ? v + (1 << size) - 1 : v, size);
    return 1;
}

/* Shortest path through the nonzero AC positions.  A jump pays for the zeros
 * it skips; distortion is relative to dropping the coefficient. */
static void ac_block(Writer *w, const float *a, const uint8_t *q, float lambda,
                     const int ac[][2])
{
    float cost[64] = {0}, best = 5 * lambda;     /* 5 bits: end of block */
    int pos[64] = {0}, prev[64], level[64], levels[64] = {0};
    int n = 1, end = 0, last = 0;

    for (int i = 1; i < 64; i++) {
        int j = zig[i];
        float x = fabsf(a[j]), step = q[j], low = 1e30f;
        if (x * 2 <= step || x * x < lambda * 2) continue;
        int v = (int)(x / step + 0.5f);
        if (v > 511) v = 511;                    /* category 9 is the last */
        /* Also try the largest magnitude in the next cheaper category. */
        for (int m = v; m;) {
            int bits = size_of(m);
            float d = m * step, error = d * (d - 2 * x);
            for (int k = n - 1; k >= 0; k--) {
                int run = i - pos[k] - 1, len = ac[run % 16 * 16 + bits][1];
                if (!len) continue;
                float score = cost[k] + error
                            + lambda * (bits + len + run / 16 * ac[16][1]);
                if (score < low) {
                    low = score;
                    prev[n] = k;
                    level[n] = a[j] < 0 ? -m : m;
                }
            }
            if (m != v) break;
            m = (1 << (bits - 1)) - 1;
        }
        if (low == 1e30f) continue;
        pos[n] = i;
        cost[n] = low;
        if (low + (i == 63 ? 0 : 5 * lambda) < best) {
            best = low + (i == 63 ? 0 : 5 * lambda);
            end = n;
        }
        n++;
    }
    for (int k = end; k; k = prev[k]) levels[pos[k]] = level[k];
    for (int i = 1; i < 64; i++) {
        if (!levels[i]) continue;
        int run = i - last - 1;
        for (; run >= 16; run -= 16) put(w, ac[16][0], ac[16][1]);
        value(w, ac, run, levels[i]);
        last = i;
    }
    if (last != 63) put(w, 31, 5);
}

/* DC is differential, so rounding one block changes the cost of the next:
 * search three levels per block for plane c across a whole strip. */
static int dc_levels(const float a[][64], int c, int step, float lambda, int *levels)
{
    const int (*huff)[2] = c ? HUFF_DC_UV : HUFF_DC_Y;
    int index[MCUS * 4], parent[MCUS * 4][3], n = 0, last = 0, i = 1;
    float cost[3] = {1e30f, 0, 1e30f};           /* the predictor starts at 0 */

    for (int b = 0; b < STRIP_BLOCKS; b++) {
        if ((b % 6 < 4 ? 0 : b % 6 - 3) != c) continue;
        int center = lrintf(a[b][0] / step);
        float next[3];
        for (int k = 0; k < 3; k++) {
            int v = center + k - 1;
            float error = v * step - a[b][0];
            next[k] = 1e30f;
            for (int j = 0; j < 3; j++) {
                int bits = size_of(v - (last + j - 1));
                if (bits > 9 || !huff[bits][1]) continue;
                float score = cost[j] + error * error + lambda * (bits + huff[bits][1]);
                if (score < next[k]) { next[k] = score; parent[n][k] = j; }
            }
        }
        memcpy(cost, next, sizeof cost);
        index[n++] = b;
        levels[b] = last = center;
    }
    if (cost[0] < cost[i]) i = 0;
    if (cost[2] < cost[i]) i = 2;
    if (cost[i] >= 1e30f) return 0;
    while (n--) {
        levels[index[n]] += i - 1;
        i = parent[n][i];
    }
    return 1;
}

/* Forward DCT of one 8x8 block, centred on 128. */
static void fdct(const uint8_t *src, int pitch, float *out)
{
    float tmp[8][8];
    for (int i = 0; i < 8; i++) for (int j = 0; j < 8; j++) {
        tmp[i][j] = 0;
        for (int k = 0; k < 8; k++) tmp[i][j] += basis[j][k] * (src[i * pitch + k] - 128);
    }
    for (int i = 0; i < 8; i++) for (int j = 0; j < 8; j++) {
        out[i * 8 + j] = 0;
        for (int k = 0; k < 8; k++) out[i * 8 + j] += basis[i][k] * tmp[k][j];
    }
}

/* Encode a 256 x 16*strips picture (Y, then half-size U and V).  Returns the
 * stream length, or 0 if it does not fit `budget` bytes / `max_strip` bytes a
 * strip or needs a code the chip does not have. */
int rainbow_encode(const uint8_t *yuv, int strips, float strength, int budget,
                   int max_strip, uint8_t *out)
{
    const uint8_t *u = yuv + 256 * 16 * strips, *v = u + 128 * 8 * strips;
    const float lambda[2] = {strength * strength * .24f, strength * strength * .46f};
    uint8_t table[2][64];
    Writer w = {0, 0, 0, out};

    for (int c = 0; c < 2; c++) for (int j = 1; j < 64; j++) {
        int x = j % 8, y = j / 8;
        float step = strength * (c ? 1.35f : 1.f) * (1.4f + 0.003f * (x * x + y * y));
        table[c][j] = fminf(254, fmaxf(1, roundf(step)));
    }
    /* Rescale control 4 (below) keeps the tables as sent, except that the chip
     * always divides the chroma DC step by four. */
    table[0][0] = fminf(10, fmaxf(1, roundf(strength * .85f)));
    table[1][0] = 4 * fminf(10, fmaxf(2, roundf(strength)));

    for (int row = 0; row < strips; row++) {
        float a[STRIP_BLOCKS][64];
        int levels[STRIP_BLOCKS], dc[3] = {0}, start = w.pos;

        for (int m = 0; m < MCUS; m++) {
            for (int k = 0; k < 4; k++)          /* TL, BL, TR, BR */
                fdct(yuv + (row * 16 + k % 2 * 8) * 256 + m * 16 + k / 2 * 8, 256, a[m * 6 + k]);
            fdct(u + row * 8 * 128 + m * 8, 128, a[m * 6 + 4]);
            fdct(v + row * 8 * 128 + m * 8, 128, a[m * 6 + 5]);
        }
        for (int c = 0; c < 3; c++)
            if (!dc_levels(a, c, c ? table[1][0] / 4 : table[0][0], lambda[!!c], levels))
                return 0;

        w.pos += 4;
        if (!row) {
            memcpy(out + w.pos, table, 128);
            w.pos += 128;
            put(&w, HUFF_DC_Y[0x14][0], HUFF_DC_Y[0x14][1]);
        }
        for (int b = 0; b < STRIP_BLOCKS; b++) {
            int c = b % 6 < 4 ? 0 : b % 6 - 3;
            if (!value(&w, c ? HUFF_DC_UV : HUFF_DC_Y, 0, levels[b] - dc[c])) return 0;
            dc[c] = levels[b];
            ac_block(&w, a[b], table[!!c], lambda[!!c], c ? HUFF_AC_UV : HUFF_AC_Y);
            if ((int)w.pos - start > max_strip || (int)w.pos > budget) return 0;
        }
        if (w.count) put(&w, 0, 8 - w.count);
        if (w.pos & 1) out[w.pos++] = 0;
        /* 2-byte inner dummy (counted in the size) + 6-byte KING prefetch guard. */
        memset(out + w.pos, 0, 8);
        w.pos += 8;
        if ((int)w.pos - start > max_strip || (int)w.pos > budget) return 0;
        int len = w.pos - start - 10;
        out[start] = 255;
        out[start + 1] = row ? 248 : 255;
        out[start + 2] = len >> 8;
        out[start + 3] = len;
    }
    return w.pos;
}
