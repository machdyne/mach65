/*
 * Maus Run for the NES -- the sound effects.
 *
 * The NES's sound chip (the APU) has two square-wave channels, a
 * triangle, a noise channel and a sample player. The effects here use
 * the first square ("pulse 1") and the noise. An effect is a list of
 * steps; each step sets the channel's registers and lasts some frames.
 * sound_update(), once a frame, moves along.
 *
 * A step on pulse 1 is four bytes:
 *   frames, then the values for $4000 (duty and volume), $4002 and
 *   $4003 (the period: lower 8 bits, then the top 3).
 * A note's period for a frequency f is 1789773 / (16 f) - 1.
 * A step on the noise channel is three bytes: frames, $400C (volume),
 * $400E (the noise's pitch, 0 high to 15 low). A 0 ends a list.
 *
 * Sources: NESDEV-APU (the pulse and noise channels' registers).
 */
#include "game.h"

/* $4000: duty 50% ($80), length counter halted and volume constant ($30) */
#define SQ(v) (0xB0 | (v))
#define NZ(v) (0x30 | (v))

/* periods: a few notes */
#define C5 213
#define E5 169
#define G5 142
#define A5 126
#define C6 106
#define E6 84
#define G6 70
#define B6 56
#define C7 52
#define NOTE(p) (u8)(p), (u8)((p) >> 8)

static const u8 sq_jump[] = { 2, SQ(8), NOTE(C5), 2, SQ(7), NOTE(E5), 2, SQ(6), NOTE(G5), 2, SQ(4), NOTE(C6), 0 };
static const u8 sq_cheese[] = { 3, SQ(8), NOTE(E6), 6, SQ(6), NOTE(B6), 0 };
static const u8 sq_stomp[] = { 2, SQ(10), NOTE(G5), 3, SQ(8), NOTE(C5), 3, SQ(5), NOTE(400), 0 };
static const u8 sq_ouch[] = { 4, SQ(10), NOTE(300), 4, SQ(8), NOTE(400), 6, SQ(6), NOTE(500), 0 };
static const u8 sq_spring[] = { 2, SQ(8), NOTE(C5), 2, SQ(8), NOTE(G5), 2, SQ(7), NOTE(C6), 2, SQ(6), NOTE(G6), 3, SQ(4), NOTE(C7), 0 };
static const u8 sq_bump[] = { 3, SQ(9), NOTE(350), 3, SQ(6), NOTE(300), 0 };
static const u8 sq_power[] = { 3, SQ(8), NOTE(C6), 3, SQ(8), NOTE(E6), 3, SQ(8), NOTE(G6), 6, SQ(6), NOTE(C7), 0 };
static const u8 sq_heart[] = { 4, SQ(8), NOTE(G5), 4, SQ(8), NOTE(C6), 8, SQ(6), NOTE(E6), 0 };
static const u8 sq_goal[] = { 6, SQ(9), NOTE(C5), 6, SQ(9), NOTE(E5), 6, SQ(9), NOTE(G5), 6, SQ(9), NOTE(C6), 4, SQ(7), NOTE(G5), 16, SQ(9), NOTE(C6), 0 };
static const u8 sq_check[] = { 4, SQ(8), NOTE(G5), 8, SQ(8), NOTE(E6), 0 };
static const u8 sq_fall[] = { 4, SQ(9), NOTE(C6), 4, SQ(8), NOTE(A5), 4, SQ(8), NOTE(G5), 4, SQ(7), NOTE(E5), 8, SQ(6), NOTE(C5), 0 };
static const u8 sq_select[] = { 3, SQ(6), NOTE(C6), 0 };
static const u8 sq_wake[] = { 4, SQ(6), NOTE(E5), 4, SQ(6), NOTE(A5), 0 };
static const u8 nz_ouch[] = { 6, NZ(10), 12, 0 };
static const u8 nz_crumble[] = { 4, NZ(8), 9, 6, NZ(4), 11, 0 };
static const u8 nz_splash[] = { 4, NZ(8), 4, 8, NZ(4), 6, 0 };
static const u8 nz_stomp[] = { 3, NZ(6), 10, 0 };

static const u8 *const sq_of[SFX_COUNT] = {
    0, sq_jump, sq_cheese, sq_stomp, sq_ouch, sq_spring, sq_bump, sq_power,
    sq_heart, sq_goal, sq_check, sq_fall, 0, sq_select, 0, sq_wake
};
static const u8 *const nz_of[SFX_COUNT] = {
    0, 0, 0, nz_stomp, nz_ouch, 0, 0, 0, 0, 0, 0, 0, nz_crumble, 0, nz_splash, 0
};

static const u8 *sq, *nz;       /* where each channel is in its list */
static u8 sq_left, nz_left;     /* frames left of the step */

void sound_init(void)
{
    APU(0x15) = 0x09;           /* pulse 1 and noise on */
    APU(0x00) = 0x30;
    APU(0x01) = 0x08;           /* no sweep */
    APU(0x0C) = 0x30;
}

void sfx(u8 n)
{
    if (sq_of[n]) { sq = sq_of[n]; sq_left = 0; }
    if (nz_of[n]) { nz = nz_of[n]; nz_left = 0; }
}

void sound_update(void)
{
    if (sq && !sq_left) {
        if (!*sq) {
            APU(0x00) = 0x30;   /* silent */
            sq = 0;
        } else {
            sq_left = sq[0];
            APU(0x00) = sq[1];
            APU(0x02) = sq[2];
            APU(0x03) = sq[3];
            sq += 4;
        }
    }
    if (sq_left) --sq_left;
    if (nz && !nz_left) {
        if (!*nz) {
            APU(0x0C) = 0x30;
            nz = 0;
        } else {
            nz_left = nz[0];
            APU(0x0C) = nz[1];
            APU(0x0E) = nz[2];
            APU(0x0F) = 0x08;
            nz += 3;
        }
    }
    if (nz_left) --nz_left;
}
