/*
 * Maus Run for the NES -- putting everything into the sprite table.
 *
 * NES sprites are 8 x 8 (in the mode we use), so each of Mausrun's
 * 16 x 16 pictures is four of them. The art faces right; facing left,
 * each 8 x 8 is mirrored and the left and right halves swap.
 *
 * The PPU can show only eight sprites on any one line; the ninth and
 * later in the table are not drawn. Three cats and the mouse in a row
 * is already eight. So the table is filled starting at a different
 * place each frame: when there are too many on a line, a different one
 * goes missing each frame and they all flicker a little, instead of
 * one disappearing altogether. Every NES player has seen it.
 *
 * Sprite 0 is kept for the status line's split (status.c).
 *
 *     oam_begin();                 every sprite hidden
 *     spr_x = ...; spr_y = ...; spr_attr = palette | flip;
 *     spr16(S_CAT1);               ... and so on, for everything
 *
 * Little "particles" -- sparkles, the z's of a sleeping cat -- are a
 * single 8 x 8 each.
 *
 * Sources: NESDEV-PPU (the sprite table, eight sprites a line).
 */
#include "game.h"

static u8 first = 4;    /* where this frame started */

u16 spr_x;
s16 spr_y;
u8 spr_attr;

void oam_begin(void)
{
    /* sprite 0: one row of pixels, behind the background, under the
     * status line's cheese -- see status.c */
    OAM[0] = split_on ? 7 : 0xFF;
    OAM[1] = P_SPRITE0;
    OAM[2] = SPR_BEHIND;
    OAM[3] = 8;
    first += 17 * 4;            /* a step that visits every slot */
    if (first < 17 * 4) first += 4;     /* (passing 0, skip sprite 0) */
    oam_i = first;
    oam_clear();                /* what is not used this frame is hidden */
}

/* spr16() and spr8() are in oam.s: they run so often that they are
 * written in assembly. More than 63 sprites in a frame and the latest
 * go over the first ones. */

/* ---- particles ----
 *
 * Set part_x, part_y (world pixels), then part_add(kind). Each kind
 * says how a particle moves, what it looks like and how long it lasts. */

#define MAX_PARTS 8
static u16 p_x[MAX_PARTS];
static u8 p_y[MAX_PARTS];
static u8 p_kind[MAX_PARTS], p_life[MAX_PARTS];
static u8 p_next, p_count;
u16 part_x;
s16 part_y;

/*                                 zzz   up-l  up-r  dn-l  dn-r  left  right */
static const s8 kind_vx[PART_KINDS] = { 0,   -1,    1,   -1,    1,   -1,    1 };
static const s8 kind_vy[PART_KINDS] = { -1,  -1,   -1,    1,    1,    0,    0 };
static const u8 kind_life[PART_KINDS] = { 40, 12,   12,   12,   12,   12,   12 };

void parts_reset(void)
{
    u8 i;
    for (i = 0; i < MAX_PARTS; ++i) p_life[i] = 0;
    p_count = 0;
}

void __fastcall__ part_add(u8 kind)
{
    u8 i = p_next;
    if (part_y < 0 || part_y > 231) return;
    if (++p_next == MAX_PARTS) p_next = 0;
    if (!p_life[i]) ++p_count;
    p_x[i] = part_x;
    p_y[i] = (u8)part_y;
    p_kind[i] = kind;
    p_life[i] = kind_life[kind];
}

/* four sparkles flying apart from the middle of a 16 x 16 at (wx, wy) */
void sparkle(u16 wx, s16 wy)
{
    part_x = wx + 4;
    part_y = wy + 4;
    part_add(PART_UL);
    part_add(PART_UR);
    part_add(PART_DL);
    part_add(PART_DR);
}

void parts_update(void)
{
    u8 i, k;
    if (!p_count) return;
    for (i = 0; i < MAX_PARTS; ++i) {
        if (!p_life[i]) continue;
        if (!--p_life[i]) {
            --p_count;
            continue;
        }
        k = p_kind[i];
        /* the z's drift up slowly, sparkles fly */
        if (k == PART_ZZZ && (p_life[i] & 3)) continue;
        p_x[i] += kind_vx[k];
        p_y[i] += kind_vy[k];
    }
}

void parts_draw(void)
{
    u8 i;
    if (!p_count) return;
    spr_attr = 0;
    for (i = 0; i < MAX_PARTS; ++i)
        if (p_life[i]) {
            spr_x = p_x[i];
            spr_y = p_y[i];
            spr8(p_kind[i] == PART_ZZZ ? P_ZZZ : P_SPARKLE);
        }
}
