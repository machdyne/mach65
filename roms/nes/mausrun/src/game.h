/*
 * Maus Run for the NES -- what the parts of the game share.
 *
 *   crt0.s     power-on, the NMI, the pad (nes.h says what it offers)
 *   world.c    the level: its map in cartridge RAM, drawing it, scrolling
 *   mouse.c    how things move (Mausrun's physics), and the mouse
 *   foes.c     cats, frogs, owls; presents from ? boxes; biscuits; planks
 *   sprites.c  putting everything into the sprite table
 *   status.c   the status line, and text
 *   sound.c    the sound effects
 *   save.c     progress, kept in the cartridge's battery-backed RAM
 *   main.c     the screens, and the game's main loop
 *
 * A word on how this C is written. cc65 compiles C for a CPU with three
 * 8-bit registers and a 256-byte stack, and C's habits cost there:
 * arguments and locals live on a software stack, every int is two
 * bytes of work, a pointer to a struct is a slow way to reach a field.
 * So, throughout:
 *
 *   - unsigned char wherever a value fits in 0..255;
 *   - globals instead of arguments in the busy paths (the "actor being
 *     moved" is a set of globals, a_x, a_y ... below);
 *   - arrays of fields instead of arrays of structs (foe_x[i], not
 *     foe[i].x): cc65 reaches foe_x[i] with one indexed instruction.
 *
 * Sources: MAUSRUN (the numbers: phys.h, mausrun.c).
 *
 * Units: positions and speeds in 1/16 pixel ("fixed point", as in
 * Mausrun), x unsigned (the level is at most 2560 pixels: 40960 units),
 * y signed (a jump can go above the top of the map).
 */
#ifndef GAME_H
#define GAME_H

#include "nes.h"
#include "gen_data.h"

typedef unsigned char u8;
typedef signed char s8;
typedef unsigned int u16;
typedef signed int s16;

#define TILE 16                 /* a map cell is 16 x 16 pixels */
#define ROWS 15                 /* and a map is 15 cells tall */
#define VIEW_W 256

/* ---- world.c: the level ---- */

/* The map, unpacked into the cartridge's RAM: column by column, 16
 * bytes a column (15 cells and one spare), so the cell at pixel (x, y)
 * is MAP[(x & 0xFFF0) | (y >> 4)] -- no multiplying. */
#define MAP ((u8 *)0x6000)

extern const level_t *lv;       /* the level in play */
extern u8 level_no;             /* its number, 0.. */
extern u16 world_w;             /* its width, pixels */
extern u16 cam_x;               /* the camera: the world x at the left edge */
extern u8 night;

/* The tile at pixel (probe_x, probe_y). Off the map is empty sky --
 * and because both are unsigned, "left of 0" and "above 0" are huge
 * numbers, off the map too. */
extern u16 probe_x, probe_y;
u8 probe(void);
extern const u8 solid[T_COUNT];         /* walls and floors */
extern const u8 takeable[T_COUNT];      /* cheese, presents, the star */

void level_select(void);        /* level level_no: lv, its colours */
void level_load(void);          /* ... and unpack its map */
void world_draw(void);          /* the whole view, the PPU off */
void world_update(void);        /* each frame: columns, changed tiles */
void set_tile(u8 c, u8 r, u8 t);        /* change the map, and the screen */
void palette_load(void);        /* the level's colours, into the NMI's list */
void camera_follow(void);

/* ---- mouse.c: movement ---- */

/* The actor being moved: copied in, stepped, copied out. */
extern u16 a_x;                 /* 1/16 pixel, left of the hitbox */
extern s16 a_y;                 /* 1/16 pixel, top of the hitbox */
extern s8 a_vx;
extern s16 a_vy;
extern u8 a_w, a_h;             /* the hitbox, pixels */
extern u8 a_ground;             /* standing on something */
extern u16 box_x, box_y;        /* pixels */
u8 box_hits_solid(void);        /* the box a_w x a_h at box_x, box_y */
void move_actor(void);

#define GRAVITY      6
#define RUN_SPEED   32
#define FAST_SPEED  44
#define JUMP_SPEED (-96)
#define MAX_FALL   112
#define SPRING_SPEED (-132)
#define BOUNCE_SPEED (-72)
#define SWIM_GRAVITY 2
#define SWIM_FALL   28
#define SWIM_SPEED  20
#define SWIM_STROKE (-44)
#define BREACH_SPEED (-64)

#define MOUSE_W 10              /* the hitbox, inside the 16-pixel sprite */
#define MOUSE_H 14
#define MOUSE_XOFF 3

/* the mouse */
extern u16 m_x;
extern s16 m_y;
extern s8 m_vx;
extern s16 m_vy;
extern u8 m_ground, m_left, m_water, m_alive, m_anim, m_air_jumps;
extern s16 m_prev_y;
extern u16 check_x;             /* pixels: where it comes back after a pit */
extern s16 check_y;
extern u8 hurt_frames;
extern u8 won;
void mouse_reset(u16 x, s16 y);         /* pixels, the hitbox's corner */
void mouse_update(void);
void hurt(void);
void take(u8 t);

/* the power-ups: four on a clock, the bubble until it pops */
enum { PW_FEATHER, PW_MAGNET, PW_BELL, PW_SNEAKERS, PW_TIMED };
extern u16 pw_left[PW_TIMED];
extern u8 pw_bubble;

/* ---- foes.c ---- */
#define MAX_FOES 8
extern u8 foe_n;
void foes_reset(void);
void foes_update(void);
void foes_touch(void);
void foes_wake_near(void);      /* the mouse landed: sleeping cats nearby? */
void foes_draw(void);
#define MAX_ITEMS 4
void items_reset(void);
void qbox_open(u8 c, u8 r);
void items_update(void);
void items_draw(void);
void crumbles_reset(void);
void crumble_start(u8 c, u8 r);
void crumbles_update(void);
void plats_reset(void);
void plats_update(void);
u8 plats_land(void);            /* after the mouse moved: on a plank? */
void plats_draw(void);
extern s8 riding;               /* the plank the mouse stands on, or -1 */

/* ---- sprites.c ---- */
/* Where the next sprite goes (world pixels), its palette and flip:
 * set these, then call spr16() or spr8(). */
extern u16 spr_x;
extern s16 spr_y;
extern u8 spr_attr;
extern u8 oam_i;                /* oam.s: the next free slot */
#pragma zpsym ("oam_i")
void oam_begin(void);
void __fastcall__ spr16(u8 sprite);     /* a 16 x 16, S_ number */
void __fastcall__ spr8(u8 pattern);     /* one 8 x 8 */
void parts_reset(void);
enum { PART_ZZZ, PART_UL, PART_UR, PART_DL, PART_DR, PART_LEFT, PART_RIGHT, PART_KINDS };
extern u16 part_x;              /* where the next particle starts */
extern s16 part_y;
void __fastcall__ part_add(u8 kind);
void parts_update(void);
void parts_draw(void);
void sparkle(u16 wx, s16 wy);   /* a little burst */

/* ---- status.c ---- */
extern u8 status_dirty;
void status_draw_now(void);     /* the PPU off */
void status_update(void);       /* each frame of play */
void status_push(void);         /* into vbuf, if changed */
void text_at(u8 x, u8 y, const char *s);  /* the PPU off */
void number_at(u8 x, u8 y, u8 v);      /* two digits */
void score_at(u8 x, u8 y);
void score_add(u8 n);
extern u8 score_d[5];           /* the score: five decimal digits */
void cls(void);                 /* both nametables to sky; the PPU off */
void status_say(const char *s); /* a message in the status line */

/* ---- sound.c ---- */
enum { SFX_JUMP = 1, SFX_CHEESE, SFX_STOMP, SFX_OUCH, SFX_SPRING, SFX_BUMP,
       SFX_POWER, SFX_HEART, SFX_GOAL, SFX_CHECK, SFX_FALL, SFX_CRUMBLE,
       SFX_SELECT, SFX_SPLASH, SFX_WAKE, SFX_COUNT };
void sound_init(void);
void sfx(u8 n);
void sound_update(void);

/* ---- save.c ---- */
extern u8 save_unlocked;        /* levels open: 1.. */
extern u8 save_stars[8];        /* STAR_ bits per level */
extern u8 skill;
void save_load(void);
void save_store(void);
#define STAR_DONE   1
#define STAR_CHEESE 2
#define STAR_HIDDEN 4

/* ---- main.c: the game's state ---- */
enum { SKILL_EASY, SKILL_NORMAL, SKILL_HARD };
extern u8 lives;
extern u8 cheese;               /* collected in this level */
extern u8 star_found;
extern u8 cat_speed;
#define HEARTS_MAX 7
extern const u8 lives_for[3];
extern const u16 nap_frames[3];
extern const u16 power_frames[3];
extern const u8 wake_dist[3];
extern const u8 crumble_frames[3];

#endif
