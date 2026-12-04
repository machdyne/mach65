/*
 * Maus Run for the NES -- the screens, and the main loop.
 *
 * Mausrun is a game from Zeitlos (sw/apps/mausrun): a mouse runs
 * through eight levels for the cheese, jumping on cats -- who only get
 * dizzy, and nap, and get up again -- and finds a hidden star in each.
 * This is it on the NES, with its art, its levels and its physics.
 *
 *   title   PLAY, CONTINUE (from the last level open), SKILL
 *   intro   the level's number and name
 *   play    until the cheese wheel (cleared) or no hearts left (over)
 *   clear   the cheese, the stars won; on to the next
 *   over    try the level again, or back to the title
 *   done    every level finished
 *
 * The text screens are drawn with the PPU off; play turns it on and
 * goes round the loop in play_level() once a frame.
 *
 * Sources: MAUSRUN (mausrun.c: the screens, the skills' numbers).
 */
#include "game.h"

/* This file's code goes in bank 0 (mausrun.cfg): there is not room for
 * all of the game's code in bank 3. */
#pragma code-name ("CODE2")

u8 lives;
u8 cheese;
u8 star_found;
u8 cat_speed;

/* the skills: easy, normal, hard */
const u8 lives_for[3] = { 5, 3, 3 };
const u16 nap_frames[3] = { 600, 420, 300 };
const u16 power_frames[3] = { 1800, 1200, 900 };
const u8 wake_dist[3] = { 24, 40, 56 };
const u8 crumble_frames[3] = { 60, 40, 30 };
static const u8 cat_speeds[3] = { 6, 9, 12 };
static const char *const skill_name[3] = { "EASY  ", "NORMAL", "HARD  " };

/* Frames the game took too long for: the NMI came round twice while
 * it was still working. (For testing: the model's runner can read it.) */
u8 lag_frames;

static void frame(void)
{
    static u8 last;
    sound_update();
    frame_done();
    if ((u8)(frame_count - last) > 1) ++lag_frames;
    last = frame_count;
}

/* ---- text screens ---- */

static void hide_sprites(void)
{
    u8 i = 0;
    do {
        OAM[i] = 0xFF;
        i += 4;
    } while (i);
}

/* The PPU off, a clean sky in the level's colours, no status line;
 * everything above the ground strip in the text palette (world.c,
 * palette_load(); status.c says how the attribute table works). */
static void screen_begin(void)
{
    u8 i;
    ppu_off();
    cls();
    palette_load();
    vram_adr(0x23C0);
    for (i = 0; i < 48; ++i) vram_put(0x55);
    for (i = 0; i < 8; ++i) vram_put(0x05);
    split_on = 0;
    scroll_x = 0;
    hide_sprites();
}

/* A strip of the level's ground along the bottom of a text screen. */
static void ground_strip(void)
{
    const u8 *look = theme_tiles + lv->theme * T_COUNT;
    u8 g = look[T_GRASS], d = look[T_GROUND], x;
    vram_adr(0x2000 + 26 * 32);
    for (x = 0; x < 32; x += 2) { vram_put(mt_tl[g]); vram_put(mt_tr[g]); }
    for (x = 0; x < 32; x += 2) { vram_put(mt_bl[g]); vram_put(mt_br[g]); }
    for (x = 0; x < 32; x += 2) { vram_put(mt_tl[d]); vram_put(mt_tr[d]); }
    for (x = 0; x < 32; x += 2) { vram_put(mt_bl[d]); vram_put(mt_br[d]); }
}

/* Wait for A or Start; B and Select too, if `any`. */
static u8 wait_press(u8 any)
{
    u8 want = any ? (PAD_A | PAD_B | PAD_START | PAD_SELECT) : (PAD_A | PAD_START);
    do frame(); while (!(pad_new & want));
    sfx(SFX_SELECT);
    return pad_new;
}

/* The stars of a level, as three icons: lit, or a dot. */
static void stars_at(u8 x, u8 y, u8 bits)
{
    vram_adr(0x2000 + ((u16)y << 5) + x);
    vram_put((bits & STAR_DONE) ? P_ICON_STAR : '.');
    vram_put(' ');
    vram_put((bits & STAR_CHEESE) ? P_ICON_STAR : '.');
    vram_put(' ');
    vram_put((bits & STAR_HIDDEN) ? P_ICON_STAR : '.');
}

/* ---- the title ---- */

enum { MENU_PLAY, MENU_CONTINUE, MENU_SKILL };

static u8 title(void)
{
    u8 menu = MENU_PLAY, k, cat_x = 0;
    level_no = 0;
    level_select();
    screen_begin();
    ground_strip();
    text_at(11, 6, "MAUS  RUN");
    text_at(7, 9, "A GAME FROM ZEITLOS");
    text_at(12, 14, "PLAY");
    if (save_unlocked > 1) {
        text_at(12, 16, "CONTINUE");
        vram_put(' ');
        vram_put('0' + save_unlocked);
    }
    text_at(12, 18, "SKILL");
    text_at(18, 18, skill_name[skill]);
    text_at(8, 23, "MACHDYNE  MACH65");
    ppu_on();

    for (;;) {
        /* a cat strolls along the bottom; the mouse points at the menu */
        oam_begin();
        OAM[0] = 0xFF;                  /* no sprite 0 here */
        spr_x = 76;
        spr_y = (14 + 2 * menu) * 8 - 4;
        spr_attr = 0;
        spr16(S_MOUSE_STAND);
        spr_x = ++cat_x;
        spr_y = 26 * 8 - 16;
        spr_attr = 1;
        spr16((cat_x & 8) ? S_CAT2 : S_CAT1);
            frame();

        if (pad_new & PAD_UP) {
            if (menu == MENU_SKILL) menu = save_unlocked > 1 ? MENU_CONTINUE : MENU_PLAY;
            else if (menu == MENU_CONTINUE) menu = MENU_PLAY;
            sfx(SFX_SELECT);
        }
        if (pad_new & (PAD_DOWN | PAD_SELECT)) {
            if (menu == MENU_PLAY) menu = save_unlocked > 1 ? MENU_CONTINUE : MENU_SKILL;
            else if (menu == MENU_CONTINUE) menu = MENU_SKILL;
            else if (pad_new & PAD_SELECT) menu = MENU_PLAY;
            sfx(SFX_SELECT);
        }
        k = pad_new & (PAD_LEFT | PAD_RIGHT | PAD_A | PAD_START);
        if (menu == MENU_SKILL && k) {
            if (pad_new & PAD_LEFT) skill = skill ? skill - 1 : 2;
            else skill = skill == 2 ? 0 : skill + 1;
            save_store();
            sfx(SFX_SELECT);
            /* one line of text while the picture is showing: through
             * the NMI's list, like everything else */
            vbuf[0] = 0x22;
            vbuf[1] = 0x52;             /* row 18, column 18 */
            vbuf[2] = 6;
            for (k = 0; k < 6; ++k) vbuf[3 + k] = skill_name[skill][k];
            vbuf[9] = 0;
            vbuf_len = 9;
        } else if (pad_new & (PAD_A | PAD_START)) {
            sfx(SFX_SELECT);
            return menu == MENU_CONTINUE ? save_unlocked - 1 : 0;
        }
    }
}

static void intro(void)
{
    u8 i;
    level_select();
    screen_begin();
    ground_strip();
    text_at(12, 10, "LEVEL");
    vram_put(' ');
    vram_put('1' + level_no);
    for (i = 0; lv->name[i]; ++i)
        ;
    text_at(16 - (i >> 1), 13, lv->name);
    stars_at(13, 17, save_stars[level_no]);
    ppu_on();
    for (i = 0; i < 120; ++i) {
        frame();
        if (pad_new & (PAD_A | PAD_START)) break;
    }
}

/* ---- play ---- */

static void draw_sprites(void)
{
    u8 s;
    oam_begin();
    if (m_alive && !(hurt_frames & 4)) {
        if (!m_ground && riding < 0) s = S_MOUSE_JUMP;
        else if (m_vx) s = (m_anim & 4) ? S_MOUSE_RUN2 : S_MOUSE_RUN1;
        else s = S_MOUSE_STAND;
        spr_x = (m_x >> 4) - MOUSE_XOFF;
        spr_y = (m_y >> 4) - 2;
        spr_attr = m_left ? SPR_FLIP : 0;
        spr16(s);
    }
    plats_draw();
    foes_draw();
    items_draw();
    parts_draw();
}

/* Everything on the screen afresh, with the PPU off: at the start, and
 * when the mouse comes back to a mouse hole. */
static void view_redraw(void)
{
    camera_follow();
    cls();
    palette_load();
    world_draw();
    status_draw_now();
    split_on = 1;
    draw_sprites();
    ppu_on();
}

static void level_begin(void)
{
    u8 i;
    ppu_off();
    level_load();
    cheese = 0;
    star_found = 0;
    won = 0;
    for (i = 0; i < PW_TIMED; ++i) pw_left[i] = 0;
    pw_bubble = 0;
    hurt_frames = 0;
    status_say(0);
    check_x = ((u16)lv->start_c << 4) + MOUSE_XOFF;
    check_y = (s16)lv->start_r << 4;
    mouse_reset(check_x, check_y);
    foes_reset();
    items_reset();
    crumbles_reset();
    plats_reset();
    parts_reset();
    view_redraw();
}

static void pause(void)
{
    status_say("PAUSED");
    status_push();
    APU(0x00) = 0x30;
    do frame(); while (!(pad_new & PAD_START));
    status_say(0);
}

/* One level: 1 when it is cleared, 0 when the hearts ran out. */
static u8 play_level(void)
{
    u8 i;
    level_begin();
    for (;;) {
        if (pad_new & PAD_START) pause();

        plats_update();
        mouse_update();
        foes_update();
        if (m_alive) foes_touch();
        items_update();
        crumbles_update();
        parts_update();
        if (hurt_frames) --hurt_frames;

        camera_follow();
        world_update();
        status_update();
        draw_sprites();
        frame();

        if (won) {
            for (i = 0; i < 60; ++i) frame();
            return 1;
        }
        if (!m_alive) {
            /* a moment, then the end -- or back to the last mouse hole,
             * blinking for a while */
            for (i = 0; i < 60; ++i) {
                parts_update();
                draw_sprites();
                frame();
            }
            if (!lives) return 0;
            ppu_off();
            mouse_reset(check_x, check_y);
            hurt_frames = 120;
            view_redraw();
        }
    }
}

static void cleared(void)
{
    u8 stars = STAR_DONE;
    if (cheese >= lv->cheese) stars |= STAR_CHEESE;
    if (star_found) stars |= STAR_HIDDEN;
    save_stars[level_no] |= stars;
    if (level_no + 2 > save_unlocked && level_no + 1 < level_count)
        save_unlocked = level_no + 2;
    save_store();

    screen_begin();
    ground_strip();
    text_at(10, 7, "WELL DONE!");
    text_at(8, 11, "CHEESE");
    number_at(17, 11, cheese);
    text_at(19, 11, "/");
    number_at(20, 11, lv->cheese);
    text_at(8, 13, "SCORE");
    score_at(17, 13);
    stars_at(13, 17, stars);
    text_at(9, 21, "PRESS A");
    ppu_on();
    wait_press(0);
}

static u8 over(void)
{
    screen_begin();
    ground_strip();
    text_at(11, 9, "GAME OVER");
    text_at(7, 14, "A  TRY AGAIN");
    text_at(7, 16, "B  BACK TO THE TITLE");
    ppu_on();
    return !(wait_press(1) & (PAD_B | PAD_SELECT));
}

static void done(void)
{
    u8 i, n = 0;
    for (i = 0; i < level_count; ++i)
        n += (save_stars[i] & 1) + ((save_stars[i] >> 1) & 1) + ((save_stars[i] >> 2) & 1);
    screen_begin();
    ground_strip();
    text_at(10, 8, "YOU DID IT!");
    text_at(6, 12, "EVERY LEVEL FINISHED");
    text_at(10, 15, "STARS");
    number_at(16, 15, n);
    text_at(18, 15, "/");
    number_at(19, 15, level_count * 3);
    text_at(8, 20, "THANK YOU, MOUSE");
    ppu_on();
    wait_press(1);
}

static void game(u8 from)
{
    u8 start_score[5], i;
    for (i = 0; i < 5; ++i) score_d[i] = 0;
    lives = lives_for[skill];
    cat_speed = cat_speeds[skill];
    level_no = from;
    for (;;) {
        for (i = 0; i < 5; ++i) start_score[i] = score_d[i];
        intro();
        if (play_level()) {
            cleared();
            if (++level_no == level_count) {
                done();
                return;
            }
        } else {
            if (!over()) return;
            /* the same level again, every heart back, the score as it
             * was when the level began */
            for (i = 0; i < 5; ++i) score_d[i] = start_score[i];
            lives = lives_for[skill];
        }
    }
}

void main(void)
{
    sound_init();
    save_load();
    for (;;) game(title());
}
