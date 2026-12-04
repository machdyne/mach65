/*
 * Maus Run for the NES -- progress, kept on the cartridge.
 *
 * The cartridge's 8 KB of RAM has a battery (the header says so), so
 * what is in it stays when the NES is off. Most of it holds the level
 * in play; the last 256 bytes, from $7F00, hold the progress:
 *
 *   "MAUS"  marks a save as ours
 *   skill   0 easy, 1 normal, 2 hard
 *   open    levels open to play, 1..8
 *   stars   8 bytes: each level's STAR_ bits
 *   sum     everything before it added up, to notice a damaged save
 *
 * On a mach65 the cartridge's RAM is kept in /sys/mach65 on the card.
 *
 * Sources: NESDEV-INES (the battery bit), NESDEV-MAP (MMC1's RAM).
 */
#include "game.h"

#define SAVE ((u8 *)0x7F00)
#define SAVE_LEN 14

u8 save_unlocked = 1;
u8 save_stars[8];
u8 skill;

static u8 sum(void)
{
    u8 s = 0x55, i;
    for (i = 0; i < SAVE_LEN; ++i) s += SAVE[i];
    return s;
}

void save_load(void)
{
    u8 i;
    if (SAVE[0] != 'M' || SAVE[1] != 'A' || SAVE[2] != 'U' || SAVE[3] != 'S' ||
        SAVE[SAVE_LEN] != sum() || SAVE[4] > 2 || !SAVE[5] || SAVE[5] > 8)
        return;                         /* none, or not one of ours */
    skill = SAVE[4];
    save_unlocked = SAVE[5];
    for (i = 0; i < 8; ++i) save_stars[i] = SAVE[6 + i];
}

void save_store(void)
{
    u8 i;
    SAVE[0] = 'M'; SAVE[1] = 'A'; SAVE[2] = 'U'; SAVE[3] = 'S';
    SAVE[4] = skill;
    SAVE[5] = save_unlocked;
    for (i = 0; i < 8; ++i) SAVE[6 + i] = save_stars[i];
    SAVE[SAVE_LEN] = sum();
}
