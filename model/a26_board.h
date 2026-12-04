/*
 * mach65 -- which board a 2600 image is for, from its bytes: shared by
 * the model (model/a2600.c) and the I/O processor's loader
 * (shell/fw/main.c), so that the two cannot differ. Plain C, no library;
 * the image is given a byte at a time, as the loader streams it.
 *
 * Most images carry no header. The size decides between the boards of
 * different sizes (A26-FACTS cartridge.md 9.1); among boards of one size
 * it is a guess, ours, from what the boards' descriptions say their
 * programs must do (HORTON, 2K6SPECS):
 *   - the Superchip: the first 256 bytes of every 4 KB bank one repeated
 *     byte, as its write port leaves them (cartridge.md 9.2);
 *   - E0 (8 KB): reads or writes of $xFE0-$xFF7, its slices' hotspots,
 *     outnumbering those of F8's $xFF8-$xFF9, and in at least two of
 *     its three windows' ranges (a game switches them all);
 *   - E7 (16 KB): of $xFE0-$xFE7, outnumbering F6's $xFF6-$xFF7;
 *   - 3F: STA, STX or STY $3F (zero page) twice or more: the bank
 *     register, which nothing else has reason to write (TIA $3F is no
 *     register);
 *   - F0: 64 KB, the only board of that size here.
 * "An instruction aimed at an address" is an absolute-mode opcode
 * followed by the address, with A8-A12 all ones (any mirror of $1Fxx).
 * A guess can be wrong; a file's name can say instead (a26_board_tag).
 *
 * Sources: A26-FACTS cartridge.md 9; HORTON (E0, E7, 3F, F0);
 * 2K6SPECS (3F's register, E7's fixed 2K).
 */
#ifndef A26_BOARD_H
#define A26_BOARD_H
#include <stdint.h>

/* the boards: CART bits 2:0 and 7 (scheme 8 and up has bit 7) */
enum { A26_2K, A26_4K, A26_F8, A26_F6, A26_F4, A26_FA, A26_E0, A26_E7, A26_3F, A26_F0 };

typedef struct {
	uint32_t n;		/* bytes seen */
	uint8_t p1, p2;		/* the one and two before */
	uint8_t first[16];	/* each 4 KB bank's first byte */
	uint8_t filler;		/* 1 while every bank's first 256 bytes are its first byte */
	uint16_t e0, f8, e7, f6, sta3f;
	uint8_t e0w;		/* E0's windows aimed at, a bit each */
} a26_guess_t;

static inline void a26_guess_init(a26_guess_t *g)
{
	uint8_t *p = (uint8_t *)g;
	for (unsigned i = 0; i < sizeof *g; i++) p[i] = 0;
	g->filler = 1;
}

static inline int a26_abs_op(uint8_t op)
{
	switch (op) {
	case 0xAD: case 0x8D: case 0x2C: case 0xBD: case 0x9D: case 0xB9: case 0x99:
	case 0xAE: case 0x8E: case 0xAC: case 0x8C: case 0xBE: case 0xBC: case 0x0C:
		return 1;
	default:
		return 0;
	}
}

static inline void a26_guess_byte(a26_guess_t *g, uint8_t v)
{
	uint32_t o = g->n & 0xfff;
	if (o == 0)
		g->first[(g->n >> 12) & 15] = v;
	else if (o < 256 && v != g->first[(g->n >> 12) & 15])
		g->filler = 0;
	if (g->n >= 2 && a26_abs_op(g->p2) && (v & 0x1f) == 0x1f) {
		uint8_t lo = g->p1;
		if (lo >= 0xE0 && lo <= 0xF7) { g->e0++; g->e0w |= (uint8_t)(1u << ((lo - 0xE0) >> 3)); }
		if (lo >= 0xE0 && lo <= 0xE7) g->e7++;
		if (lo == 0xF8 || lo == 0xF9) g->f8++;
		if (lo == 0xF6 || lo == 0xF7) g->f6++;
	}
	if (g->n >= 1 && v == 0x3F && (g->p1 == 0x85 || g->p1 == 0x86 || g->p1 == 0x84))
		g->sta3f++;
	g->p2 = g->p1;
	g->p1 = v;
	g->n++;
}

/* the board (A26_*), or -1 for a size no board has; *sc the Superchip */
static inline int a26_guess_end(const a26_guess_t *g, int *sc)
{
	uint32_t size = g->n;
	*sc = 0;
	if (size == 65536)
		return A26_F0;
	/* 3F: a power of two from 4 KB (its slices are 2 KB; the last is fixed) */
	if (g->sta3f >= 2 && size >= 4096 && size <= 32768 && !(size & (size - 1)))
		return A26_3F;
	switch (size) {
	case 2048: return A26_2K;
	case 4096: return A26_4K;
	case 12288: return A26_FA;
	case 8192:
		if (g->e0 >= 3 && g->e0 > g->f8 && (g->e0w == 3 || g->e0w >= 5)) return A26_E0;
		*sc = g->filler;
		return A26_F8;
	case 16384:
		if (g->e7 >= 3 && g->e7 > g->f6) return A26_E7;
		*sc = g->filler;
		return A26_F6;
	case 32768:
		*sc = g->filler;
		return A26_F4;
	default:
		return -1;
	}
}

/* a board named in a file's name, "[E0]", "[F8SC]" and so on, case
   ignored: the board, with *sc; -1 if the name names none */
static inline int a26_board_tag(const char *name, int *sc)
{
	static const struct { const char *t; int b, sc; } tags[] = {
		{ "[2K]", A26_2K, 0 }, { "[4K]", A26_4K, 0 }, { "[F8]", A26_F8, 0 }, { "[F6]", A26_F6, 0 },
		{ "[F4]", A26_F4, 0 }, { "[FA]", A26_FA, 0 }, { "[F8SC]", A26_F8, 1 }, { "[F6SC]", A26_F6, 1 },
		{ "[F4SC]", A26_F4, 1 }, { "[E0]", A26_E0, 0 }, { "[E7]", A26_E7, 0 }, { "[3F]", A26_3F, 0 },
		{ "[F0]", A26_F0, 0 } };
	for (const char *p = name; *p; p++) {
		if (*p != '[') continue;
		for (unsigned k = 0; k < sizeof tags / sizeof tags[0]; k++) {
			const char *a = p, *b = tags[k].t;
			while (*b) {
				char c = *a;
				if (c >= 'a' && c <= 'z') c = (char)(c - 32);
				if (c != *b) break;
				a++; b++;
			}
			if (!*b) { *sc = tags[k].sc; return tags[k].b; }
		}
	}
	return -1;
}

/* whether a board can be an image of this size */
static inline int a26_board_fits(int b, uint32_t size)
{
	switch (b) {
	case A26_2K: return size == 2048;
	case A26_4K: return size == 4096;
	case A26_F8: case A26_E0: return size == 8192;
	case A26_FA: return size == 12288;
	case A26_F6: case A26_E7: return size == 16384;
	case A26_F4: return size == 32768;
	case A26_F0: return size == 65536;
	case A26_3F: return size >= 4096 && size <= 32768 && !(size & (size - 1));
	default: return 0;
	}
}

#endif
