/*
 * Maus Run for the NES -- how things move, and the mouse.
 *
 * This is Mausrun's physics (Zeitlos, sw/apps/mausrun/phys.c), number
 * for number, so the levels play as they were built to: gravity 6, a
 * run of 32 and a jump of -96 in 1/16 pixel a frame give 32 frames in
 * the air, four tiles across and three up. The levels keep to that: no
 * gap wider than three tiles, no step taller than two.
 *
 * Everything that falls and bumps into walls -- the mouse, cats, frogs,
 * the presents from ? boxes -- moves with move_actor(): copy it into the
 * a_ globals, call, copy it back out.
 *
 * Sources: MAUSRUN (phys.c; mausrun.c: update_player, take, hurt).
 */
#include "game.h"

u16 a_x;
s16 a_y;
s8 a_vx;
s16 a_vy;
u8 a_w, a_h, a_ground;

u16 m_x;
s16 m_y;
s8 m_vx;
s16 m_vy;
u8 m_ground, m_left, m_water, m_alive, m_anim, m_air_jumps;
s16 m_prev_y;
u16 check_x;
s16 check_y;
u8 hurt_frames;
u8 won;
u16 pw_left[PW_TIMED];
u8 pw_bubble;
static u8 centre_tile;          /* under the middle of the mouse, last frame */

/* Is any of the box a_w x a_h at pixel (box_x, box_y) in something
 * solid? Its corners, and the middle of its sides: a 16-pixel tile
 * cannot hide between those. (box_y is unsigned: above the top of the
 * map is a huge number, off the map, sky.) */
u16 box_x, box_y;
u8 box_hits_solid(void)
{
    u16 x1 = box_x + a_w - 1;
    probe_y = box_y;
    probe_x = box_x; if (solid[probe()]) return 1;
    probe_x = x1;    if (solid[probe()]) return 1;
    probe_y = box_y + a_h - 1;
    if (solid[probe()]) return 1;
    probe_x = box_x; if (solid[probe()]) return 1;
    probe_y = box_y + (a_h >> 1);
    if (solid[probe()]) return 1;
    probe_x = x1;    if (solid[probe()]) return 1;
    return 0;
}

/* The leading edge of the box only, when it moves: the side it moves
 * towards. (Its other points were in the clear before the move, and a
 * move is shorter than the box, so they still are.) Across: the top,
 * the middle and the bottom of that side. Down or up: the two corners. */
static u8 edge_x_hits(void)
{
    probe_x = box_x;
    if (a_vx > 0) probe_x += a_w - 1;
    probe_y = box_y;
    if (solid[probe()]) return 1;
    probe_y += a_h >> 1;
    if (solid[probe()]) return 1;
    probe_y = box_y + a_h - 1;
    return solid[probe()];
}

static u8 edge_y_hits(void)
{
    probe_y = box_y;
    if (a_vy > 0) probe_y += a_h - 1;
    probe_x = box_x;
    if (solid[probe()]) return 1;
    probe_x += a_w - 1;
    return solid[probe()];
}

/* Under the feet: standing on something? (Something solid, or the top
 * edge of a shelf.) */
static void ground_probe(void)
{
    u8 t1, t2;
    probe_x = box_x;
    probe_y = (a_y >> 4) + a_h;
    t1 = probe();
    probe_x += a_w - 1;
    t2 = probe();
    a_ground = solid[t1] || solid[t2] ||
        ((probe_y & 15) == 0 && (t1 == T_ONEWAY || t2 == T_ONEWAY));
}

/* Move the actor by its speed, across then down -- one axis at a time,
 * so that it slides along a wall instead of sticking to it -- stopping
 * at whatever is solid. A shelf (ONEWAY) is solid only from above: it
 * stops you if your feet were above it before the move. Then look
 * under the feet: standing on something? */
void move_actor(void)
{
    u16 nx;
    s16 ny, ob, nb, top, py;
    u8 k;

    py = a_y >> 4;
    if (a_vx) {
        if (a_vx < 0 && a_x < (u16)-a_vx) nx = 0;     /* not off the left */
        else nx = a_x + a_vx;
        box_x = nx >> 4;
        box_y = py;
        if (edge_x_hits()) a_vx = 0;
        else a_x = nx;
    }
    box_x = a_x >> 4;

    /* Standing on something, and not jumping: is there still something
     * under the feet? Then that is all -- gravity would only push the
     * feet into the floor and be stopped. (A short cut: two looks at
     * the map instead of four.) */
    if (a_ground && a_vy >= 0) {
        ground_probe();
        if (a_ground) {
            a_vy = 0;
            return;
        }
    }

    ny = a_y + a_vy;
    box_y = ny >> 4;
    if (a_vy && edge_y_hits()) {
        a_vy = 0;
    } else {
        if (a_vy > 0) {
            ob = py + a_h;                      /* the feet: before */
            nb = (s16)box_y + a_h;              /* and after */
            probe_y = nb - 1;
            for (k = 0; k < 2; ++k) {
                probe_x = box_x + (k ? a_w - 1 : 0);
                if (probe() == T_ONEWAY) {
                    top = (nb - 1) & ~15;
                    if (ob <= top) {
                        ny = (top - a_h) << 4;
                        a_vy = 0;
                        break;
                    }
                }
            }
        }
        a_y = ny;
    }
    ground_probe();
}

void mouse_reset(u16 x, s16 y)
{
    m_x = x << 4;
    m_y = y << 4;
    m_vx = 0;
    m_vy = 0;
    m_ground = 0;
    m_left = 0;
    m_anim = 0;
    m_alive = 1;
    m_air_jumps = 0;
    m_water = 0;
    centre_tile = T_EMPTY;
    riding = -1;
}

/* A foe, or the thorns: a heart less, and a couple of seconds of
 * blinking when nothing hurts. The bubble takes the bump instead. */
void hurt(void)
{
    if (!m_alive || hurt_frames) return;
    if (pw_bubble) {
        pw_bubble = 0;
        hurt_frames = 60;
        status_dirty = 1;
        sfx(SFX_BUMP);
        sparkle(m_x >> 4, m_y >> 4);
        return;
    }
    --lives;
    status_dirty = 1;
    sfx(SFX_OUCH);
    m_vy = -56;
    m_ground = 0;
    hurt_frames = 120;
    if (!lives) m_alive = 0;
}

/* Ran into a cheese, a present or the star. */
void take(u8 t)
{
    u8 pw = 0xFF;
    status_dirty = 1;
    switch (t) {
    case T_CHEESE:
        score_add(10);
        ++cheese;
        sfx(SFX_CHEESE);
        return;
    case T_STAR:
        star_found = 1;
        score_add(100);
        sfx(SFX_GOAL);
        status_say("YOU FOUND THE STAR!");
        return;
    case T_HEART:
        if (lives < HEARTS_MAX) ++lives;
        else score_add(50);
        sfx(SFX_HEART);
        status_say("A HEART!");
        return;
    case T_BUBBLE:
        pw_bubble = 1;
        status_say("A BUBBLE: ONE BUMP FREE");
        break;
    case T_FEATHER:
        pw = PW_FEATHER;
        status_say("FEATHER: JUMP IN THE AIR");
        break;
    case T_MAGNET:
        pw = PW_MAGNET;
        status_say("A MAGNET FOR THE CHEESE!");
        break;
    case T_BELL:
        pw = PW_BELL;
        status_say("A BELL: ALL RUN AWAY!");
        break;
    case T_SNEAKER:
        pw = PW_SNEAKERS;
        status_say("FAST SHOES!");
        break;
    default:
        return;
    }
    if (pw != 0xFF) pw_left[pw] = power_frames[skill];
    score_add(25);
    sfx(SFX_POWER);
}

/* The magnet pulls in the cheese up to four columns and three rows
 * away. Looking at all 63 cells every frame would take too long, so we
 * look at one column of them a frame: nine frames for the lot. */
static u8 magnet_k;
static void magnet(u8 c, u8 r)
{
    u8 cc, rr, r0, r1;
    if (++magnet_k == 9) magnet_k = 0;
    if (c + magnet_k < 4) return;
    cc = c + magnet_k - 4;
    if (cc >= lv->width) return;
    r0 = r > 3 ? r - 3 : 0;
    r1 = r + 3 < ROWS ? r + 3 : ROWS - 1;
    for (rr = r0; rr <= r1; ++rr)
        if (MAP[((u16)cc << 4) | rr] == T_CHEESE) {
            set_tile(cc, rr, T_EMPTY);
            sparkle((u16)cc << 4, rr << 4);
            take(T_CHEESE);
        }
}

/* One frame of the mouse: Mausrun's mr_player_step(), then what it
 * ran into (update_player()). */
void mouse_update(void)
{
    u8 was_water = m_water, was_air, landed, jumped = 0, k, t;
    u8 tl, tr, bl, br, tc;
    s8 speed;
    s16 vy_before, py;
    u16 px;

    if (!m_alive) return;
    if (riding >= 0) m_ground = 1;      /* a plank is ground to jump from */
    m_prev_y = m_y;

    a_x = m_x; a_y = m_y; a_vx = m_vx; a_vy = m_vy;
    a_w = MOUSE_W; a_h = MOUSE_H; a_ground = m_ground;

    /* in the water? (by the middle of the mouse, where it was) */
    m_water = centre_tile == T_WATER;
    if (m_water && !was_water && a_vy > 0) sfx(SFX_SPLASH);
    /* breaking the surface on the way up: a hop out onto the bank */
    if (was_water && !m_water && a_vy < 0 && a_vy > BREACH_SPEED) a_vy = BREACH_SPEED;

    speed = m_water ? SWIM_SPEED : pw_left[PW_SNEAKERS] ? FAST_SPEED : RUN_SPEED;
    a_vx = 0;
    if (pad & PAD_LEFT) { a_vx = -speed; m_left = 1; }
    else if (pad & PAD_RIGHT) { a_vx = speed; m_left = 0; }

    if (a_ground) m_air_jumps = pw_left[PW_FEATHER] ? 1 : 0;

    if (pad_new & (PAD_A | PAD_B)) {
        if (m_water) {
            /* a stroke -- or, with the head out at the surface, a whole
             * jump out of the water */
            probe_x = (a_x >> 4) + MOUSE_W / 2;
            probe_y = (a_y >> 4) - 4;
            a_vy = probe() == T_WATER ? SWIM_STROKE : JUMP_SPEED;
            a_ground = 0;
            jumped = 1;
        } else if (a_ground) {
            a_vy = JUMP_SPEED;
            a_ground = 0;
            jumped = 1;
        } else if (m_air_jumps) {
            --m_air_jumps;
            a_vy = JUMP_SPEED;
            jumped = 1;
            sparkle((a_x >> 4) + 5, (a_y >> 4) + 14);
        }
        if (jumped) sfx(SFX_JUMP);
    }

    was_air = !a_ground;
    if (m_water) {
        a_vy += SWIM_GRAVITY;
        if (a_vy > SWIM_FALL) a_vy = SWIM_FALL;
    } else {
        a_vy += GRAVITY;
        if (a_vy > MAX_FALL) a_vy = MAX_FALL;
    }
    vy_before = a_vy;
    move_actor();
    landed = was_air && a_ground;

    /* the head hit something on the way up: a ? box? */
    if (vy_before < 0 && a_vy == 0) {
        probe_y = ((a_y + vy_before) >> 4) - 1;
        for (k = 0; k < 3; ++k) {
            probe_x = (a_x >> 4) + (k == 0 ? MOUSE_W / 2 : k == 1 ? 0 : MOUSE_W - 1);
            if (probe() == T_QBOX) {
                qbox_open(probe_x >> 4, (u8)probe_y >> 4);
                break;
            }
        }
    }
    if (a_vx) ++m_anim;

    m_x = a_x; m_y = a_y; m_vx = a_vx; m_vy = a_vy; m_ground = a_ground;
    /* never past the right-hand end */
    if ((m_x >> 4) > world_w - 16) m_x = (world_w - 16) << 4;

    if (plats_land() && !jumped) landed = 1;

    /* What is the mouse on now? Its four corners and its middle, once,
     * for everything below. */
    px = m_x >> 4;
    py = m_y >> 4;
    probe_x = px;
    probe_y = py;
    tl = probe();
    probe_x += MOUSE_W - 1;
    tr = probe();
    probe_y += MOUSE_H - 1;
    br = probe();
    probe_x = px;
    bl = probe();
    probe_x += MOUSE_W / 2;
    probe_y = py + MOUSE_H / 2;
    tc = centre_tile = probe();

    /* Cheese and presents: taken when the middle of the mouse is on
     * them, not when a corner grazes one. */
    if (takeable[tc]) {
        set_tile(probe_x >> 4, (u8)probe_y >> 4, T_EMPTY);
        sparkle(probe_x & 0xFFF0, probe_y & 0xF0);
        take(tc);
    }
    if (pw_left[PW_MAGNET] && probe_y < ROWS * TILE) magnet(probe_x >> 4, (u8)probe_y >> 4);

    /* thorns: the bush's points are its lower ten rows */
    if ((tc == T_THORNS && (probe_y & 15) >= 6) ||
        ((bl == T_THORNS || br == T_THORNS) && ((py + MOUSE_H - 1) & 15) >= 6))
        hurt();

    /* a mouse hole: lit, and the mouse comes back here after a pit */
    for (k = 0; k < 4; ++k) {
        t = k == 0 ? tl : k == 1 ? tr : k == 2 ? bl : br;
        if (t == T_HOLE) {
            probe_x = px + ((k & 1) ? MOUSE_W - 1 : 0);
            probe_y = py + ((k & 2) ? MOUSE_H - 1 : 0);
            set_tile(probe_x >> 4, (u8)probe_y >> 4, T_HOLE_LIT);
            check_x = (probe_x & 0xFFF0) + (TILE - MOUSE_W) / 2;
            check_y = (probe_y & 0xF0) + TILE - MOUSE_H;
            sfx(SFX_CHECK);
        }
    }

    /* the end: the cheese wheel, or without one the last two columns */
    if (lv->flags & LF_GOAL) {
        if (tl == T_GOAL || tr == T_GOAL || bl == T_GOAL || br == T_GOAL || tc == T_GOAL) won = 1;
    } else if (px >= world_w - 2 * TILE) {
        won = 1;
    }
    if (won) sfx(SFX_GOAL);

    /* under the feet: a spring throws the mouse up and away; a biscuit
     * starts to crumble */
    if (m_ground) {
        probe_y = py + MOUSE_H;
        for (k = 0; k < 2; ++k) {
            probe_x = px + (k ? MOUSE_W - 1 : 0);
            t = probe();
            if (t == T_SPRING) {
                m_vy = SPRING_SPEED;
                m_ground = 0;
                landed = 0;
                riding = -1;
                sfx(SFX_SPRING);
                break;
            }
            if (t == T_CRUMBLE || t == T_CRACKED)
                crumble_start(probe_x >> 4, (u8)probe_y >> 4);
        }
    }

    if (landed) foes_wake_near();

    /* fell off the bottom of the world: a heart, and back to the last
     * mouse hole (main.c) */
    if (py > ROWS * TILE) {
        m_alive = 0;
        if (lives) --lives;
        status_dirty = 1;
        sfx(SFX_FALL);
    }
}
