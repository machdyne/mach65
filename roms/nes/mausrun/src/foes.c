/*
 * Maus Run for the NES -- who lives in a level, and the things that
 * move in it besides the mouse.
 *
 * Foes. Jumping on one never hurts it: it goes dizzy, then naps, then
 * gets up again. Only a foe that is up and about hurts, and the bell
 * sends those running.
 *
 *   cat      walks its beat, turning at walls and at the edge of a drop
 *   sleeper  a cat asleep -- until the mouse lands too near
 *   frog     sits, then hops, never far from home
 *   owl      flies to and fro, bobbing, and never lands
 *
 * As on most NES games, a foe off the screen waits where it is until
 * the camera comes near: there is not the time to move them all.
 *
 * Presents. A ? box bumped from below pops one out: a heart if the
 * mouse is short of them, else the next of five in turn.
 *
 * Biscuits (CRUMBLE) crack when stood on, crumble, and come back.
 * Planks ride to and fro along a track (TRACK, three cells or more).
 *
 * Sources: MAUSRUN (mausrun.c: foes_reset, foe_update, foes_touch,
 * stomp, qbox_open, items_update, crumbles_update, plats_*).
 */
#include "game.h"

/* In bank 0, with main.c (mausrun.cfg). */
#pragma code-name ("CODE2")

enum { FS_WALK, FS_DIZZY, FS_NAP, FS_SLEEP, FS_SIT, FS_HOP, FS_FLY };

u8 foe_n;
static u8 f_kind[MAX_FOES], f_state[MAX_FOES], f_alive[MAX_FOES];
static u8 f_left[MAX_FOES], f_ground[MAX_FOES], f_anim[MAX_FOES];
static u8 f_near[MAX_FOES];     /* near the screen this frame */
static u16 f_x[MAX_FOES], f_home_x[MAX_FOES];
static s16 f_y[MAX_FOES], f_home_y[MAX_FOES], f_vy[MAX_FOES];
static s8 f_vx[MAX_FOES], f_dir[MAX_FOES];
static u16 f_timer[MAX_FOES];

#define DIZZY_FRAMES 90

static u8 seed = 0x5A;
static u8 rnd(void)
{
    /* a small pseudo-random number: shift, and feed back */
    seed = (seed << 1) ^ ((seed & 0x80) ? 0x1D : 0);
    return seed;
}

void foes_reset(void)
{
    const u8 *s = lv->foes;
    u8 i;
    foe_n = lv->nfoes;
    if (foe_n > MAX_FOES) foe_n = MAX_FOES;
    for (i = 0; i < foe_n; ++i, s += 3) {
        f_kind[i] = s[0];
        f_home_x[i] = (u16)s[1] << 4;
        f_home_y[i] = (s16)s[2] << 4;
        f_x[i] = f_home_x[i] << 4;
        f_y[i] = f_home_y[i] << 4;
        f_vy[i] = 0;
        f_alive[i] = 1;
        f_ground[i] = 0;
        f_anim[i] = 0;
        f_timer[i] = 0;
        f_dir[i] = (i & 1) ? 1 : -1;
        f_vx[i] = 0;
        switch (f_kind[i]) {
        case FOE_SLEEPER: f_state[i] = FS_SLEEP; break;
        case FOE_FROG:    f_state[i] = FS_SIT; f_timer[i] = 40 + (i * 37) % 80; break;
        case FOE_OWL:     f_state[i] = FS_FLY; break;
        default:
            /* every other cat starts walking right */
            f_state[i] = FS_WALK;
            f_vx[i] = (i & 1) ? cat_speed : -cat_speed;
            break;
        }
        f_left[i] = f_dir[i] < 0;
        if (f_state[i] == FS_WALK) f_left[i] = f_vx[i] < 0;
    }
}

/* Up again after a nap, or woken: back on its beat -- a sleeping cat
 * woken by a landing mouse comes for it. */
static void wake(u8 i, u8 toward_mouse)
{
    s8 d;
    f_state[i] = f_kind[i] == FOE_FROG ? FS_SIT : f_kind[i] == FOE_OWL ? FS_FLY : FS_WALK;
    f_timer[i] = 60;
    if (f_state[i] == FS_WALK) {
        d = f_dir[i] ? f_dir[i] : 1;
        if (toward_mouse) d = (m_x >> 4) < (f_x[i] >> 4) ? -1 : 1;
        f_vx[i] = d < 0 ? -cat_speed : cat_speed;
        f_left[i] = d < 0;
    }
    sfx(SFX_WAKE);
}

void foes_wake_near(void)
{
    u8 i;
    s16 dx, dy;
    for (i = 0; i < foe_n; ++i) {
        if (f_state[i] != FS_SLEEP || !f_alive[i]) continue;
        dx = (s16)(f_x[i] >> 4) + 8 - (s16)(m_x >> 4) - MOUSE_W / 2;
        dy = (f_y[i] >> 4) + 8 - (m_y >> 4) - MOUSE_H / 2;
        if (dx < 0) dx = -dx;
        if (dy < 0) dy = -dy;
        if (dx < wake_dist[skill] + 8 && dy < 32) wake(i, 1);
    }
}

/* A gentle bob for the owls, pixels. */
static const s8 owl_bob[16] = { 0, 2, 4, 5, 6, 5, 4, 2, 0, -2, -4, -5, -6, -5, -4, -2 };

/* One foe, one frame. The foe's fields are copied into plain variables
 * first and back at the end: f_x[i] costs cc65 an index calculation
 * every time; a plain variable does not. */
static u8 fi;                   /* the foe being updated */
static void foe_update(void)
{
    u8 i = fi, st = f_state[i], kind = f_kind[i], anim = ++f_anim[i];
    u8 fleeing = pw_left[PW_BELL] && m_alive;
    u16 timer = f_timer[i], before, fx, mx;
    s8 dir = f_dir[i], cs;
    s16 d;
    u8 t;

    if (timer) --timer;
    fx = f_x[i] >> 4;
    mx = m_x >> 4;

    switch (st) {
    case FS_DIZZY:
        if (!timer) {
            st = FS_NAP;
            timer = nap_frames[skill];
        }
        break;
    case FS_NAP:
    case FS_SLEEP:
        if ((anim & 63) == 0)
        {
            part_x = fx + 10;
            part_y = (f_y[i] >> 4) + 2;
            part_add(PART_ZZZ);
        }
        if (st == FS_NAP && !timer) {
            f_state[i] = st;
            wake(i, 0);
            return;
        }
        break;
    case FS_SIT:
        if (!timer) {
            d = (s16)fx - (s16)f_home_x[i];
            if (d > 24) dir = -1;
            else if (d < -24) dir = 1;
            else if (fleeing) dir = mx < fx ? 1 : -1;
            else dir = -dir;
            f_vy[i] = -72;
            f_vx[i] = dir * 12;
            f_left[i] = dir < 0;
            f_ground[i] = 0;
            st = FS_HOP;
        }
        break;
    case FS_FLY:
        f_x[i] += dir * (fleeing ? 14 : 8);
        d = (s16)(f_x[i] >> 4) - (s16)f_home_x[i];
        if (d > 48) dir = -1;
        if (d < -48) dir = 1;
        f_left[i] = dir < 0;
        f_y[i] = (f_home_y[i] + (fleeing ? -24 : 0) + owl_bob[(anim >> 3) & 15]) << 4;
        f_dir[i] = dir;
        f_timer[i] = timer;
        return;
    case FS_WALK:
        /* the bell: away from the mouse, half as fast again */
        if (fleeing) {
            cs = cat_speed + (cat_speed >> 1);
            f_vx[i] = mx < fx ? cs : -cs;
        } else {
            f_vx[i] = f_vx[i] < 0 ? -cat_speed : cat_speed;
        }
        f_left[i] = f_vx[i] < 0;
        break;
    }
    f_state[i] = st;
    f_timer[i] = timer;
    f_dir[i] = dir;

    /* an owl dizzy or asleep hangs where it was */
    if (kind == FOE_OWL) return;
    /* A foe standing still on the ground -- a frog between hops, a cat
     * asleep -- stays put: it is enough to look whether the ground is
     * still there one frame in eight. */
    if (st != FS_WALK && st != FS_HOP && f_ground[i] && ((anim ^ i) & 7)) return;

    a_x = f_x[i]; a_y = f_y[i]; a_vy = f_vy[i]; a_ground = f_ground[i];
    a_vx = (st == FS_WALK || st == FS_HOP) ? f_vx[i] : 0;
    a_w = 16; a_h = 16;
    a_vy += GRAVITY;
    if (a_vy > MAX_FALL) a_vy = MAX_FALL;
    before = a_x;
    move_actor();
    if (st == FS_WALK) {
        /* turn round at a wall... */
        if (a_x == before && a_vy == 0) a_vx = f_vx[i] < 0 ? cat_speed : -cat_speed;
        /* ... and at a drop: is there floor just past the leading foot? */
        if (a_ground) {
            probe_x = (a_x >> 4) + (a_vx < 0 ? -2 : 17);
            probe_y = (a_y >> 4) + 18;
            t = probe();
            if (!solid[t] && t != T_ONEWAY) a_vx = -a_vx;
        }
        f_left[i] = a_vx < 0;
    } else if (st == FS_HOP && a_ground) {
        f_state[i] = FS_SIT;
        f_timer[i] = 90 + (rnd() & 63);
        a_vx = 0;
    }
    f_x[i] = a_x; f_y[i] = a_y; f_vx[i] = a_vx; f_vy[i] = a_vy; f_ground[i] = a_ground;
    if ((a_y >> 4) > ROWS * TILE) f_alive[i] = 0;
}

void foes_update(void)
{
    u8 i;
    u16 fx, lo = cam_x > 48 ? cam_x - 48 : 0, hi = cam_x + VIEW_W + 32;
    for (i = 0; i < foe_n; ++i) {
        f_near[i] = 0;
        if (!f_alive[i]) continue;
        fx = f_x[i] >> 4;
        if (fx < lo || fx > hi) continue;       /* far off: it waits */
        f_near[i] = 1;
        fi = i;
        foe_update();
    }
}

/* Where the foe's head is, from the top of its 16 x 16. */
static u8 foe_top(u8 i)
{
    u8 st = f_state[i];
    if (f_kind[i] == FOE_OWL) return 2;
    if (f_kind[i] == FOE_FROG) return st == FS_HOP ? 2 : 6;
    return (st == FS_NAP || st == FS_SLEEP) ? 8 : 3;
}

/* The mouse came down on its head. Never hurt: dizzy, then a nap. */
static void stomp(u8 i)
{
    m_vy = BOUNCE_SPEED;
    m_ground = 0;
    sfx(SFX_STOMP);
    sparkle((f_x[i] >> 4) + 4, f_y[i] >> 4);
    switch (f_state[i]) {
    case FS_SLEEP:
        break;                  /* sound asleep: a bounce, that is all */
    case FS_NAP:
        f_timer[i] = nap_frames[skill];
        break;
    case FS_DIZZY:
        f_timer[i] = DIZZY_FRAMES;
        break;
    default:
        if (f_vx[i]) f_dir[i] = f_vx[i] < 0 ? -1 : 1;
        f_state[i] = FS_DIZZY;
        f_timer[i] = DIZZY_FRAMES;
        score_add(20);
        status_dirty = 1;
        break;
    }
    f_vx[i] = 0;
}

/* The mouse against everyone, after both have moved. Coming down onto
 * a head is a stomp; any other touch of a foe up and about, a bump. */
void foes_touch(void)
{
    u16 px = m_x >> 4, fx;
    s16 py = m_y >> 4, top, pbot0 = (m_prev_y >> 4) + MOUSE_H;
    u8 i, st, head, falling = m_y > m_prev_y;
    for (i = 0; i < foe_n && m_alive; ++i) {
        if (!f_near[i] || !f_alive[i]) continue;
        /* Overlapping across? The mouse's left edge between the foe's
         * left - 8 and its left + 13: px - fx + 8 from 0 to 21. As an
         * unsigned number, "less than 0" is huge, so one compare does
         * both ends. */
        fx = f_x[i] >> 4;
        if ((u16)(px - fx + 8) >= 22) continue;
        /* ... and up and down: the mouse's top between the foe's head
         * - 13 and its bottom - 3 */
        head = foe_top(i);
        top = (f_y[i] >> 4) + head;
        if ((u16)(py - top + MOUSE_H - 1) >= (u16)(14 - head + MOUSE_H - 1)) continue;
        if (falling && pbot0 <= top + 6) {
            stomp(i);
            continue;
        }
        st = f_state[i];
        if (!pw_left[PW_BELL] &&
            (st == FS_WALK || st == FS_SIT || st == FS_HOP || st == FS_FLY))
            hurt();
    }
}

void foes_draw(void)
{
    u8 i, s, pal, st, a;
    for (i = 0; i < foe_n; ++i) {
        if (!f_near[i] || !f_alive[i]) continue;
        st = f_state[i];
        a = f_anim[i];
        switch (f_kind[i]) {
        case FOE_FROG:
            s = st == FS_HOP ? S_FROG2 : S_FROG1;
            pal = 2;
            break;
        case FOE_OWL:
            s = (a & 8) ? S_OWL2 : S_OWL1;
            pal = 0;
            break;
        default:
            s = (st == FS_NAP || st == FS_SLEEP) ? S_CAT_SLEEP :
                st == FS_DIZZY ? S_CAT1 : (a & 8) ? S_CAT2 : S_CAT1;
            pal = 1;
            break;
        }
        if (f_left[i]) pal |= SPR_FLIP;
        spr_x = f_x[i] >> 4;
        spr_y = f_y[i] >> 4;
        spr_attr = pal;
        spr16(s);
        if (st == FS_DIZZY && (a & 15) == 0)
        {
            part_x = spr_x + 4;
            part_y = spr_y - 2;
            part_add((a & 16) ? PART_RIGHT : PART_LEFT);
        }
    }
}

/* ---- presents ---- */

static u8 it_tile[MAX_ITEMS], it_ground[MAX_ITEMS], it_age[MAX_ITEMS];
static u16 it_x[MAX_ITEMS];
static s16 it_y[MAX_ITEMS], it_vy[MAX_ITEMS];
static s8 it_vx[MAX_ITEMS];
static u8 qbox_next;

void items_reset(void)
{
    u8 i;
    for (i = 0; i < MAX_ITEMS; ++i) it_tile[i] = 0;
    qbox_next = 0;
}

void qbox_open(u8 c, u8 r)
{
    static const u8 gifts[5] = { T_FEATHER, T_BUBBLE, T_SNEAKER, T_MAGNET, T_BELL };
    u8 i;
    set_tile(c, r, T_USEDBOX);
    sfx(SFX_BUMP);
    for (i = 0; i < MAX_ITEMS && it_tile[i]; ++i)
        ;
    if (i == MAX_ITEMS) i = 0;
    if (lives < lives_for[skill]) {
        it_tile[i] = T_HEART;
    } else {
        it_tile[i] = gifts[qbox_next];
        if (++qbox_next == 5) qbox_next = 0;
    }
    it_x[i] = ((u16)c << 8) + (2 << 4);
    it_y[i] = ((s16)r << 8) - (14 << 4);
    it_vy[i] = -64;
    it_vx[i] = m_left ? -10 : 10;
    it_ground[i] = 0;
    it_age[i] = 0;
}

void items_update(void)
{
    u8 i;
    s16 px = m_x >> 4, py = m_y >> 4, ix, iy;
    for (i = 0; i < MAX_ITEMS; ++i) {
        if (!it_tile[i]) continue;
        if (it_age[i] < 255) ++it_age[i];
        else it_age[i] = 248;
        /* lying on the ground: only look one frame in eight whether the
         * ground has gone (a biscuit), but always whether it is taken */
        if (it_ground[i] && ((it_age[i] ^ i) & 7)) goto touch;
        a_x = it_x[i]; a_y = it_y[i]; a_vx = it_vx[i]; a_vy = it_vy[i];
        a_w = 12; a_h = 14; a_ground = it_ground[i];
        a_vy += GRAVITY;
        if (a_vy > MAX_FALL) a_vy = MAX_FALL;
        if (a_ground) a_vx = 0;
        move_actor();
        it_x[i] = a_x; it_y[i] = a_y; it_vx[i] = a_vx; it_vy[i] = a_vy; it_ground[i] = a_ground;
    touch:
        ix = it_x[i] >> 4;
        iy = it_y[i] >> 4;
        if (iy > ROWS * TILE) { it_tile[i] = 0; continue; }
        if (m_alive && it_age[i] > 12 &&
            px < ix + 12 && px + MOUSE_W > ix && py < iy + 14 && py + MOUSE_H > iy) {
            sparkle(ix, iy);
            take(it_tile[i]);
            it_tile[i] = 0;
        }
    }
}

void items_draw(void)
{
    u8 i;
    spr_attr = 3;
    for (i = 0; i < MAX_ITEMS; ++i)
        if (it_tile[i]) {
            spr_x = (it_x[i] >> 4) - 2;
            spr_y = it_y[i] >> 4;
            spr16(S_ITEM_CHEESE + 1 + (it_tile[i] - T_FEATHER));
        }
}

/* ---- biscuits ---- */

#define MAX_CRUMBLES 8
static u8 cr_c[MAX_CRUMBLES], cr_r[MAX_CRUMBLES], cr_used[MAX_CRUMBLES], cr_gone[MAX_CRUMBLES];
static u16 cr_t[MAX_CRUMBLES];

void crumbles_reset(void)
{
    u8 i;
    for (i = 0; i < MAX_CRUMBLES; ++i) cr_used[i] = 0;
}

void crumble_start(u8 c, u8 r)
{
    u8 i, free_i = 0xFF;
    for (i = 0; i < MAX_CRUMBLES; ++i) {
        if (cr_used[i] && cr_c[i] == c && cr_r[i] == r) return;
        if (!cr_used[i] && free_i == 0xFF) free_i = i;
    }
    if (free_i == 0xFF) return;
    cr_c[free_i] = c;
    cr_r[free_i] = r;
    cr_t[free_i] = crumble_frames[skill];
    cr_gone[free_i] = 0;
    cr_used[free_i] = 1;
}

void crumbles_update(void)
{
    u8 i, half = crumble_frames[skill] >> 1;
    u16 x0;
    s16 y0, px, py;
    for (i = 0; i < MAX_CRUMBLES; ++i) {
        if (!cr_used[i]) continue;
        if (--cr_t[i]) {
            if (!cr_gone[i] && cr_t[i] == half)
                set_tile(cr_c[i], cr_r[i], T_CRACKED);
            continue;
        }
        x0 = (u16)cr_c[i] << 4;
        y0 = (s16)cr_r[i] << 4;
        if (!cr_gone[i]) {
            set_tile(cr_c[i], cr_r[i], T_EMPTY);
            cr_gone[i] = 1;
            cr_t[i] = 300;
            sfx(SFX_CRUMBLE);
            sparkle(x0, y0);
        } else {
            /* baked again -- unless the mouse is in the way */
            px = m_x >> 4;
            py = m_y >> 4;
            if (m_alive && px < (s16)x0 + TILE && px + MOUSE_W > (s16)x0 &&
                py < y0 + TILE && py + MOUSE_H > y0) {
                cr_t[i] = 30;
                continue;
            }
            set_tile(cr_c[i], cr_r[i], T_CRUMBLE);
            cr_used[i] = 0;
        }
    }
}

/* ---- planks ---- */

#define MAX_PLATS 6
#define PLAT_W 32
#define PLAT_SPEED 8
static u16 pl_x[MAX_PLATS], pl_x0[MAX_PLATS], pl_x1[MAX_PLATS];
static s16 pl_y[MAX_PLATS];
static s8 pl_vx[MAX_PLATS];
static u8 plat_n;
s8 riding = -1;

void plats_reset(void)
{
    u8 r, c, n;
    plat_n = 0;
    riding = -1;
    for (r = 0; r < ROWS; ++r)
        for (c = 0; c < lv->width; ) {
            n = 0;
            while (c + n < lv->width && MAP[((u16)(c + n) << 4) | r] == T_TRACK) ++n;
            if (n >= 3 && plat_n < MAX_PLATS) {
                pl_x0[plat_n] = (u16)c << 8;
                pl_x1[plat_n] = (((u16)(c + n) << 4) - PLAT_W) << 4;
                pl_x[plat_n] = pl_x0[plat_n];
                pl_y[plat_n] = (s16)r << 4;
                pl_vx[plat_n] = PLAT_SPEED;
                ++plat_n;
            }
            c += n ? n : 1;
        }
}

/* Move every plank, and the mouse with the one it stands on. */
void plats_update(void)
{
    u8 i;
    u16 nx, before;
    for (i = 0; i < plat_n; ++i) {
        before = pl_x[i];
        pl_x[i] += pl_vx[i];
        if (pl_x[i] >= pl_x1[i]) { pl_x[i] = pl_x1[i]; pl_vx[i] = -PLAT_SPEED; }
        if (pl_x[i] <= pl_x0[i]) { pl_x[i] = pl_x0[i]; pl_vx[i] = PLAT_SPEED; }
        if (i == (u8)riding && m_alive) {
            nx = m_x + (pl_x[i] - before);
            a_w = MOUSE_W; a_h = MOUSE_H;
            box_x = nx >> 4;
            box_y = m_y >> 4;
            if (!box_hits_solid()) m_x = nx;
        }
    }
}

/* After the mouse has moved: did it come down on a plank, or leave
 * one? A plank is a shelf: only from above. */
u8 plats_land(void)
{
    u8 i;
    s8 was = riding;
    s16 px = m_x >> 4, qx;
    s16 ob = (m_prev_y >> 4) + MOUSE_H, nb = (m_y >> 4) + MOUSE_H;
    riding = -1;
    if (m_vy < 0) return 0;
    for (i = 0; i < plat_n; ++i) {
        qx = pl_x[i] >> 4;
        if (px + MOUSE_W <= qx || px >= qx + PLAT_W) continue;
        if (ob <= pl_y[i] && nb >= pl_y[i]) {
            m_y = (pl_y[i] - MOUSE_H) << 4;
            m_vy = 0;
            m_ground = 1;
            riding = i;
            return was != (s8)i;
        }
    }
    return 0;
}

void plats_draw(void)
{
    u8 i, p = spr_base[S_PLANK];
    spr_attr = 3;
    for (i = 0; i < plat_n; ++i) {
        spr_x = pl_x[i] >> 4;
        spr_y = pl_y[i];
        spr8(p);
        spr_x += 8;
        spr8(p + 1);
        spr_x += 8;
        spr8(p);
        spr_x += 8;
        spr8(p + 1);
    }
}
