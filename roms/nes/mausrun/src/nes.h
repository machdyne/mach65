/*
 * Maus Run for the NES -- the hardware, and what src/crt0.s provides.
 *
 * The NES is a 6502 (the CPU) and a picture chip (the PPU) that draws
 * the screen by itself, 60 times a second, from:
 *
 *   - pattern tables: 8 x 8 pixel pictures, two bits a pixel. Ours are
 *     in cartridge RAM, filled at start-up from chr.bin (tools/mrconv.py).
 *   - nametables: which pattern goes in each 8 x 8 cell of the screen,
 *     32 x 30 of them. There are two, side by side ("vertical mirroring"),
 *     so the game can scroll across 512 pixels and fill in columns
 *     just out of sight (world.c).
 *   - palettes: four for the background, four for sprites, four
 *     colours each, picked from the NES's 64.
 *   - OAM: 64 sprites, each 8 x 8, with a position, a pattern, a palette.
 *
 * The CPU may only change what the PPU draws from while it is not
 * drawing: in "vertical blank", the ~2270 CPU cycles between the last
 * line of one picture and the first of the next. The PPU says when
 * that starts with an interrupt, the NMI. So the game prepares changes
 * during the frame -- a sprite table in RAM, a list of nametable writes
 * -- and the NMI (crt0.s) copies them in. That is the whole trick of
 * an NES game's main loop:
 *
 *     for (;;) {
 *         read the pad;
 *         move everything;           // the game's own logic
 *         build the sprite table and the list of writes;
 *         frame_done();              // hand them to the NMI, wait for it
 *     }
 *
 * Sources: NESDEV-PPU (registers, scrolling, sprite-0 hit), NESDEV-CPU
 * (the memory map, the controller ports), NESDEV-APU, NESDEV-MAP (MMC1).
 */
#ifndef NES_H
#define NES_H

/* -- the PPU's registers -- */
#define PPU_CTRL   (*(volatile unsigned char *)0x2000)
#define PPU_MASK   (*(volatile unsigned char *)0x2001)
#define PPU_STATUS (*(volatile unsigned char *)0x2002)
#define PPU_SCROLL (*(volatile unsigned char *)0x2005)
#define PPU_ADDR   (*(volatile unsigned char *)0x2006)
#define PPU_DATA   (*(volatile unsigned char *)0x2007)

/* PPU_CTRL bits we use */
#define CTRL_NMI     0x80   /* interrupt at the start of vertical blank */
#define CTRL_SPR1000 0x08   /* sprites' patterns from $1000 */
#define CTRL_INC32   0x04   /* PPU_DATA steps down a column, not along a row */

/* PPU_MASK: show the background and the sprites, all the way to the
 * left edge */
#define MASK_ON  0x1E
#define MASK_OFF 0x00

/* -- the APU (sound) and the pads -- */
#define APU(r)     (*(volatile unsigned char *)(0x4000 + (r)))
#define PAD1       (*(volatile unsigned char *)0x4016)

/* -- the sprite table, in RAM at $0200: copied to the PPU every frame --
 * Each sprite is four bytes: Y (the line above its top), the pattern,
 * attributes (palette in bits 0-1, behind the background in bit 5,
 * mirrored left-right in bit 6), X. Y = $F0 or more hides it. */
#define OAM ((unsigned char *)0x0200)
#define SPR_BEHIND 0x20
#define SPR_FLIP   0x40

/* -- what crt0.s does for C -- */

/* The NMI's list of writes to the PPU's memory, built during a frame:
 *
 *     address high, address low, count, count bytes...   (repeated)
 *     0                                                   (the end)
 *
 * With bit 7 of the high byte set the bytes go down a column (each
 * 32 cells further on) instead of along a row. vbuf_len is where the
 * next entry goes; vbuf[vbuf_len] is always the end mark. The NMI may
 * only do so much in vertical blank, so world.c keeps each frame's
 * list under VBUF_BUDGET bytes. */
#define VBUF_SIZE 160
#define VBUF_BUDGET 120
extern unsigned char vbuf[VBUF_SIZE];
extern unsigned char vbuf_len;

/* Where the playfield is scrolled to: in pixels, 0..511 across the two
 * nametables. Taken by the NMI with the rest at frame_done(). */
extern unsigned int scroll_x;

/* The status line: when set, the NMI shows the top 16 lines unscrolled
 * and switches to scroll_x when sprite 0 hits (see status.c). */
extern unsigned char split_on;

/* The pad, read by frame_done(): this frame's buttons, and those just
 * pressed (down now, up last frame). */
extern unsigned char pad, pad_new;
#pragma zpsym ("pad")           /* they are in the zero page */
#pragma zpsym ("pad_new")
#define PAD_A      0x80
#define PAD_B      0x40
#define PAD_SELECT 0x20
#define PAD_START  0x10
#define PAD_UP     0x08
#define PAD_DOWN   0x04
#define PAD_LEFT   0x02
#define PAD_RIGHT  0x01

/* Frames since power-on (counts up in the NMI). */
extern unsigned char frame_count;
#pragma zpsym ("frame_count")

/* This frame is ready: the NMI copies the sprite table and the writes
 * in vbuf, sets the scroll; frame_done() waits for that, empties vbuf,
 * and reads the pad. */
void frame_done(void);

/* Rendering off and the NMI quiet, so the game may write to the PPU
 * directly (a new level, a text screen); and on again. ppu_on() waits
 * for the next frame, so the first picture is a whole one. */
void ppu_off(void);
void ppu_on(void);

/* Every sprite but sprite 0 hidden. */
void oam_clear(void);

/* Which 16 KB bank of the program is at $8000 (mausrun.cfg). */
void __fastcall__ prg_bank(unsigned char n);

/* With the PPU off: point PPU_DATA at an address. */
#define vram_adr(a) (PPU_ADDR = (unsigned char)((a) >> 8), PPU_ADDR = (unsigned char)(a))
#define vram_put(b) (PPU_DATA = (b))

#endif
