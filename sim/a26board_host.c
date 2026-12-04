/*
 * mach65 -- the 2600's board guess and name tags (model/a26_board.h),
 * on images made here for the purpose: code-like bytes aimed at each
 * board's hotspots, padding elsewhere; the Superchip's filler; names
 * with and without a tag.
 * Sources: none but our own code.
 */
#include <stdio.h>
#include <string.h>
#include "a26_board.h"

static int bad;
static unsigned char img[65536];
static void put3(unsigned at, unsigned char op, unsigned addr) { img[at] = op; img[at + 1] = (unsigned char)addr; img[at + 2] = (unsigned char)(addr >> 8); }
static int guess(unsigned size, int *sc)
{
    a26_guess_t g; a26_guess_init(&g);
    for (unsigned i = 0; i < size; i++) a26_guess_byte(&g, img[i]);
    return a26_guess_end(&g, sc);
}
static void want(const char *what, unsigned size, int b, int sc)
{
    int s, g = guess(size, &s);
    if (g != b || s != sc) { printf("  %s: board %d%s, not %d%s\n", what, g, s ? "+SC" : "", b, sc ? "+SC" : ""); bad = 1; }
}
static void fill(unsigned size) { for (unsigned i = 0; i < size; i++) img[i] = (unsigned char)(i * 7 + (i >> 9)); }

int main(void)
{
    int sc;
    /* F8: lda $1FF8, lda $1FF9 (and a mirror, $FFF9) */
    fill(8192); put3(0x100, 0xAD, 0x1FF8); put3(0x200, 0xAD, 0x1FF9); put3(0x1100, 0x2C, 0xFFF9);
    want("F8", 8192, A26_F8, 0);
    /* E0: its three windows, more than F8's */
    put3(0x300, 0xAD, 0x1FE1); put3(0x400, 0x8D, 0x1FEA); put3(0x500, 0x2C, 0xFFF3); put3(0x600, 0xAD, 0x1FE5);
    want("E0", 8192, A26_E0, 0);
    /* aimed at one window only (as the stress program's $1FE0,X looks): not E0 */
    fill(8192); put3(0x100, 0xBD, 0x1FF0); put3(0x200, 0x9D, 0x1FF0); put3(0x300, 0xBD, 0x1FF1); put3(0x400, 0xAD, 0x1FF2);
    want("one window", 8192, A26_F8, 0);
    /* F8 with the Superchip's filler */
    fill(8192); memset(img, 0xff, 256); memset(img + 4096, 0xff, 256); put3(0x300, 0xAD, 0x1FF8);
    want("F8SC", 8192, A26_F8, 1);
    memset(img + 4096, 0x00, 256);
    want("filler that differs between banks still counts", 8192, A26_F8, 1);
    img[4096 + 77] = 1;
    want("a filler with a hole: no Superchip", 8192, A26_F8, 0);
    /* E7 against F6 */
    fill(16384); put3(0x100, 0xAD, 0x1FF6); put3(0x200, 0xAD, 0x1FF7); put3(0x300, 0xAD, 0x1FF9);
    want("F6", 16384, A26_F6, 0);
    put3(0x400, 0xAD, 0x1FE0); put3(0x500, 0xAD, 0x1FE3); put3(0x600, 0xAD, 0x1FE7);
    want("E7", 16384, A26_E7, 0);
    /* 3F: STA $3F twice, at 8 and 32 KB; once is not enough; 12 KB cannot be */
    fill(8192); img[0x100] = 0x85; img[0x101] = 0x3F;
    want("STA $3F once", 8192, A26_F8, 0);
    img[0x700] = 0x86; img[0x701] = 0x3F;
    want("3F", 8192, A26_3F, 0);
    fill(32768); img[0x100] = 0x85; img[0x101] = 0x3F; img[0x7000] = 0x84; img[0x7001] = 0x3F;
    want("3F, 32 KB", 32768, A26_3F, 0);
    fill(12288); img[0x100] = 0x85; img[0x101] = 0x3F; img[0x700] = 0x85; img[0x701] = 0x3F;
    want("12 KB with STA $3F: FA", 12288, A26_FA, 0);
    fill(65536);
    want("64 KB: F0", 65536, A26_F0, 0);
    fill(2048); want("2K", 2048, A26_2K, 0);
    fill(4096); want("4K", 4096, A26_4K, 0);
    fill(6000);
    if (guess(6000, &sc) != -1) { printf("  6000 bytes had a board\n"); bad = 1; }
    /* tags */
    struct { const char *n; int b, sc; } t[] = {
        { "Gyruss [e0].a26", A26_E0, 0 }, { "Dig Dug (1983) [F6SC].bin", A26_F6, 1 }, { "Miner 2049er [3F]", A26_3F, 0 },
        { "Pac-Man.a26", -1, 0 }, { "[E]", -1, 0 }, { "x[F8SC", -1, 0 }, { "[f0]", A26_F0, 0 }, { "a [b] [E7] c", A26_E7, 0 } };
    for (unsigned k = 0; k < sizeof t / sizeof t[0]; k++) {
        int s = 0, b = a26_board_tag(t[k].n, &s);
        if (b != t[k].b || (b >= 0 && s != t[k].sc)) { printf("  tag of \"%s\": %d\n", t[k].n, b); bad = 1; }
    }
    if (!a26_board_fits(A26_3F, 16384) || a26_board_fits(A26_3F, 12288) || a26_board_fits(A26_E0, 16384) || !a26_board_fits(A26_F0, 65536)) { printf("  fits\n"); bad = 1; }
    printf(bad ? "a26board: FAILED\n" : "a26board: passed\n");
    return bad;
}
