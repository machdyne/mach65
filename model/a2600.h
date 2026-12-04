/*
 * mach65 -- reference model of the Atari 2600: the processor (m65 with
 * decimal mode), the TIA (picture, sound, inputs), the RIOT (memory,
 * ports, timer) and the cartridge's bank switching. A colour clock at a
 * time; rtl/a2600 follows it function for function, so that what is
 * tested against this is what is built.
 *
 * What is in it and what is not: docs/a2600.md.
 * Sources: A26-FACTS (and through it SPG, TOWERS, 6532-DS, HORTON,
 * 2K6SPECS, MOTT-1998, JIGO-DOC); docs/cleanroom.md.
 */
#ifndef A2600_H
#define A2600_H
#include <stdint.h>
#include "m65.h"

/* a movable object: players 0 and 1, missiles 0 and 1, the ball */
typedef struct {
    uint8_t c;          /* the position counter, 0 to 159: its count times 4 plus its quarter */
    uint8_t hold;       /* a reset under way: clocks left (a strobe: 4, two of any clock, then two motion clocks) */
    uint8_t pend;       /* a start decoded and waiting for the next count: 1 the main copy, 2 to 4 the close, medium, far */
    uint8_t r;          /* motion steps since the start began; 255: none */
    int8_t  scan;       /* players: -1 started, 0 to 7 the bit drawn, 8 idle */
    uint8_t main;       /* players: the scan is the main copy's (for RESMP) */
    uint8_t mlatch;     /* more motion */
} a26_obj_t;

typedef struct {
    uint16_t bits;      /* the nine bits, C0 bit 0 .. C8 bit 8 */
    uint8_t cnt;        /* the divider */
} a26_aud_t;

typedef struct {
    int hc;             /* colour clock in the line, 0 to 227 */
    uint8_t hblank, hmove_latch, wsync;
    uint8_t rsync_cnt;  /* RSYNC: clocks to the restart */
    uint8_t hmove_pend, hmove_age;
    uint8_t ripple, rip_run;
    /* write registers */
    uint8_t vsync, vblank, nusiz[2], colup[2], colupf, colubk, ctrlpf, refp[2], pf0, pf1, pf2;
    uint8_t grp_new[2], grp_old[2], enam[2], enabl_new, enabl_old, hm[5], vdelp[2], vdelbl, resmp[2];
    uint8_t audc[2], audf[2], audv[2];
    /* what the picture path sees a clock late */
    uint8_t gd[2], vb_d;
    /* the playfield cell being drawn */
    uint8_t pf_cur, pf_cell;
    uint8_t pf_smp, pf_smp_cell;    /* taken two clocks before the cell starts */
    a26_obj_t o[5];
    uint8_t cx[8];      /* the collision latches: register n's D7 in bit 1, D6 in bit 0 */
    a26_aud_t aud[2];
    uint8_t level;      /* the sound: AUDV0 x bit0 + AUDV1 x bit1, 0 to 30 */
    /* inputs */
    uint8_t fire_pin[2];    /* 1: released */
    uint8_t fire_latch[2];
    /* what the clock just put out: bit 8 blank, else the colour register's bits 7 to 1 */
    uint16_t out;
    /* lines since the first line start with VSYNC on (the frame's own line number) */
    int fline;
    uint8_t vs_prev;
} a26_tia_t;

typedef struct {
    uint8_t ram[128];
    uint8_t ora, ddra, orb, ddrb;
    uint8_t count;      /* the timer */
    uint16_t pre;       /* cycles to its next decrement, less one */
    uint8_t shift;      /* 0, 3, 6, 10: divide by 1, 8, 64, 1024 */
    uint8_t tflag, uflow_now, free;
    uint8_t pa7_flag, pa7_pos, pa7_prev;
} a26_riot_t;

#include "a26_board.h"     /* the boards, A26_2K ... A26_F0, and how an image's is guessed */

typedef struct a2600 {
    m65_t cpu;
    a26_tia_t tia;
    a26_riot_t riot;
    uint8_t bus;        /* the last byte on the data bus */
    /* the cartridge */
    const uint8_t *rom; uint32_t rom_mask;
    int scheme, sc;     /* A26_*, and the Superchip's 128 bytes on F8, F6, F4 */
    int bank;           /* the 4 KB bank (F8 ... F0); E7's 2 KB one; 3F's 2 KB slice */
    int slice[3];       /* E0: the 1 KB slices in $1000, $1400, $1800 */
    int e7_ram, e7_sel; /* E7: its 1 KB RAM at $1000 instead of ROM; which 256 bytes at $1800 */
    uint8_t cram[2048]; /* the Superchip's 128, FA's 256, E7's 1 KB + 4 x 256 bytes (at 1024) */
    /* the outside */
    uint8_t pad[2];     /* bit 0 A, 1 B, 2 Select, 3 Start, 4 Up, 5 Down, 6 Left, 7 Right (as the NES's) */
    uint8_t sw_bw, sw_diff[2];  /* 1: black and white; 1: difficulty A */
    /* for the tests */
    void (*trace)(uint16_t a, int w, uint8_t v);
    void (*clock_out)(void *ctx, uint16_t pix, int hc, int fline);
    void *clock_ctx;
    long clocks;
} a2600_t;

#ifdef __cplusplus
extern "C" {
#endif
/* the TIA alone, for tests that drive it without a processor */
void a26_tia_init(a26_tia_t *t);
void a26_tia_clock(a26_tia_t *t);
void a26_tia_write(a26_tia_t *t, int reg, uint8_t v);
uint8_t a26_tia_read(a26_tia_t *t, int reg, uint8_t bus);
/* the machine */
int  a2600_scheme_of(uint32_t size, const uint8_t *rom, int *sc);   /* the board for an image, by its size and filler */
void a2600_init(a2600_t *m, const uint8_t *rom, uint32_t size);
/* the same, the board given (as a file's name may give it) */
void a2600_init_as(a2600_t *m, const uint8_t *rom, uint32_t size, int scheme, int sc);
void a2600_run_cycle(a2600_t *m);  /* one instruction */
#ifdef __cplusplus
}
#endif
#endif
