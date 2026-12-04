/*
 * Maus Run for the NES -- the status line, and text.
 *
 * The status line is the top 16 pixels of the screen: nametable 0's
 * rows 0 and 1 (row 0 is blank; many TVs hide it anyway). It must not
 * scroll while the level below it does, and the NES has one scroll for
 * the whole picture -- so we change it part way down. How do we know
 * when the PPU is there? Sprite 0: when the PPU draws one of its
 * pixels over a background pixel that is not see-through, it raises a
 * flag (bit 6 of PPUSTATUS). Sprite 0 sits behind the status line's
 * cheese icon, whose bottom row of pixels is solid, and its own pattern
 * is a single row of pixels at its bottom. The flag goes up on line 15;
 * the NMI (crt0.s) is waiting for it and sets the playfield's scroll
 * for line 16 on.
 *
 *   C12/40  H3  *  FMBSO         01230
 *   |       |   |  powers         score
 *   cheese  hearts  the star
 *
 * The line changes only when something happens (status_dirty), and is
 * then sent to the PPU whole: 32 bytes in the NMI's list.
 *
 * Text uses the font, patterns $20-$5F: ASCII, capitals.
 *
 * Sources: NESDEV-PPU (sprite-0 hit, attribute tables).
 */
#include <string.h>
#include "game.h"

u8 status_dirty;
static const char *msg;
static u8 msg_frames;
u8 score_d[5];

/* A message for a few seconds in place of the counts (0: none). */
void status_say(const char *s)
{
    msg = s;
    msg_frames = s ? 150 : 0;
    status_dirty = 1;
}

/* ---- numbers ----
 *
 * The 6502 has no divide, and printing a number in decimal is a lot of
 * dividing by ten. So the score is kept in decimal to begin with: five
 * digits, 0-9 each, added up the way you would on paper. */
void score_add(u8 n)
{
    u8 i = 4, tens = 0;
    while (n >= 10) {
        n -= 10;
        ++tens;
    }
    n += score_d[4];                    /* the units... */
    if (n >= 10) {
        n -= 10;
        ++tens;
    }
    score_d[4] = n;
    while (tens && i) {                 /* ... and carry into the tens */
        --i;
        tens += score_d[i];
        if (tens >= 10) {
            score_d[i] = tens - 10;
            tens = 1;
        } else {
            score_d[i] = tens;
            tens = 0;
        }
    }
    status_dirty = 1;
}

/* A number up to 99 as two digits. */
static void two_digits(u8 *o, u8 v)
{
    u8 t = '0';
    while (v >= 10) {
        v -= 10;
        ++t;
    }
    o[0] = t;
    o[1] = '0' + v;
}

/* The line, straight into the NMI's list at p. */
static void line_make(u8 *p)
{
    u8 i;
    const char *s;
    memset(p, ' ', 32);                 /* (cc65's memset is assembly: quick) */
    p[1] = P_ICON_CHEESE;               /* sprite 0 hits this one */
    if (msg_frames) {
        for (s = msg, i = 3; *s && i < 31; ++s, ++i) p[i] = *s;
        return;
    }
    two_digits(p + 2, cheese);
    p[4] = '/';
    two_digits(p + 5, lv->cheese);
    p[9] = P_ICON_HEART;
    p[10] = '0' + lives;
    if (star_found) p[13] = P_ICON_STAR;
    if (pw_left[PW_FEATHER]) p[16] = 'F';
    if (pw_left[PW_MAGNET]) p[17] = 'M';
    if (pw_left[PW_BELL]) p[18] = 'B';
    if (pw_left[PW_SNEAKERS]) p[19] = 'S';
    if (pw_bubble) p[20] = 'O';
    for (i = 0; i < 5; ++i) p[26 + i] = '0' + score_d[i];
}

/* With the PPU off. The status line is in the text palette (1): each
 * byte of the attribute table colours a 32 x 32 square, two bits for
 * each 16 x 16 quarter; $05 makes the top two quarters palette 1 --
 * the status line -- and leaves the bottom two, the level, palette 0. */
void status_draw_now(void)
{
    u8 i, line[32];
    line_make(line);
    vram_adr(0x2020);
    for (i = 0; i < 32; ++i) vram_put(line[i]);
    vram_adr(0x23C0);
    for (i = 0; i < 8; ++i) vram_put(0x05);
    status_dirty = 0;
}

/* Each frame of play: the powers run down (a tick when one runs out),
 * the message goes after a while, and the line is sent if it changed. */
void status_update(void)
{
    static u8 had;
    u8 i, have = 0;
    if (msg_frames && !--msg_frames) status_dirty = 1;
    for (i = 0; i < PW_TIMED; ++i)
        if (pw_left[i]) {
            if (!--pw_left[i]) sfx(SFX_BUMP);
            have |= 1 << i;
        }
    if (have != had) {
        had = have;
        status_dirty = 1;
    }
    status_push();
}

/* The line into the NMI's list, if it changed and there is room. */
void status_push(void)
{
    u8 *p;
    if (!status_dirty || vbuf_len + 35 > VBUF_BUDGET) return;
    p = vbuf + vbuf_len;
    p[0] = 0x20;                        /* $2020: nametable 0, row 1 */
    p[1] = 0x20;
    p[2] = 32;
    line_make(p + 3);
    p[35] = 0;
    vbuf_len += 35;
    status_dirty = 0;
}

/* ---- text, with the PPU off ---- */

void text_at(u8 x, u8 y, const char *s)
{
    vram_adr(0x2000 + ((u16)y << 5) + x);
    while (*s) vram_put(*s++);
}

/* A number up to 99, as two digits. */
void number_at(u8 x, u8 y, u8 v)
{
    u8 buf[2];
    two_digits(buf, v);
    vram_adr(0x2000 + ((u16)y << 5) + x);
    vram_put(buf[0]);
    vram_put(buf[1]);
}

/* The score. */
void score_at(u8 x, u8 y)
{
    u8 i;
    vram_adr(0x2000 + ((u16)y << 5) + x);
    for (i = 0; i < 5; ++i) vram_put('0' + score_d[i]);
}

/* Both nametables to sky (pattern 0), their attributes to palette 0. */
void cls(void)
{
    u16 i;
    vram_adr(0x2000);
    for (i = 0; i < 2048; ++i) vram_put(0);
}
