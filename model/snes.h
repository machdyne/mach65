/*
 * mach65 -- reference model of the SNES: the processor (m816) with
 * the rest of its chip (memory map and access speeds, DMA and HDMA,
 * the interrupt timers, the multiplier and divider, the pads), the
 * work RAM, the cartridge, and the picture unit (snes_ppu.c). A master
 * clock at a time where it matters; rtl/snes follows it, so that what
 * is tested against this is what is built.
 *
 * Not yet here: the sound side (the APU's four ports answer as its
 * boot program does when it is ready, and nothing more), cartridge
 * chips. docs/snes.md says what is and is not.
 *
 * Sources: SNESDEV (docs/cleanroom.md): the timing, memory map, MMIO,
 * DMA and PPU register pages; WDC-816 for the processor.
 */
#ifndef SNES_MODEL_H
#define SNES_MODEL_H
#include <stdint.h>
#include "m816.h"
#include "snes_apu.h"

#define SNES_W 256
#define SNES_H 239              /* the tallest picture: lines 1-239 */

typedef struct {
    /* registers */
    uint8_t inidisp, obsel, bgmode, mosaic, bgsc[4], bgnba[2], vmain, setini;
    uint16_t hofs[4], vofs[4];
    uint8_t ofs_latch, hofs_latch;      /* the scroll registers' shared byte, and the horizontal ones' own */
    uint16_t vaddr, vlatch;             /* VRAM word address; the read prefetch */
    uint16_t oamaddr, oamreload;        /* OAM byte address (0-543); the word address written last */
    uint8_t oam_lsb;                    /* the first byte of a pair, held until the second */
    uint8_t oam_prio;                   /* OAMADDH bit 7 */
    uint8_t cgaddr, cg_lsb, cg_hi;      /* CGRAM word address; the held byte; which byte is next */
    uint8_t tm, ts, tmw, tsw, cgwsel, cgadsub;
    uint16_t coldata;
    uint8_t wsel[3], wh[4], wbglog, wobjlog;
    int16_t m7[4];                      /* M7A-M7D */
    int16_t m7x, m7y;
    int16_t m7hofs, m7vofs;             /* mode 7's scroll: 13 bits, signed (written with BG1's, through m7_latch) */
    uint8_t m7sel, m7_latch;
    uint8_t m7b_last;                   /* M7B's last byte: the multiplier's other side */
    /* counters latched by SLHV */
    uint16_t oph, opv;
    uint8_t oph_hi, opv_hi, latched;
    uint8_t mdr1, mdr2;                 /* the two picture chips' own open bus */
    uint8_t stat_over;                  /* STAT77 bits 7-6: too many sprites, too many sprite slivers */
    uint8_t drawing;                    /* this line is drawn: from h = 88 to 1096 the memories are its */
    /* memories */
    uint16_t vram[0x8000];
    uint16_t cgram[256];
    uint8_t oam[544];
} snes_ppu_t;

typedef struct {
    uint8_t dmap, bbad;
    uint16_t a1t; uint8_t a1b;
    uint16_t das; uint8_t dasb;
    uint16_t a2a;
    uint8_t nltr, unused;
    uint8_t hdma_done, hdma_do;         /* this frame's table has ended; this line writes */
} snes_dma_t;

typedef struct snes {
    m816_t cpu;
    snes_ppu_t ppu;
    snes_dma_t dma[8];
    /* time */
    uint64_t clk;                       /* master clocks since power-on */
    int h;                              /* master clock in the line: 0..1363 (1359 on the short line) */
    int v;                              /* line: 0..261 */
    int field;                          /* the odd frame */
    int frame_done;
    /* the processor's chip */
    uint8_t nmitimen, wrio, memsel;
    uint8_t wrmpya, wrmpyb; uint16_t wrdiv; uint8_t wrdivb;
    uint16_t rddiv, rdmpy;
    uint16_t htime, vtime;
    uint8_t mdmaen, hdmaen;
    uint8_t nmi_flag, irq_flag;         /* RDNMI bit 7; TIMEUP bit 7 */
    uint8_t vblank, autojoy_busy;
    uint64_t joy_until;                 /* the master clock the pad reading ends at */
    uint16_t joy_auto[4];
    uint8_t joyout, joy_shift[2];       /* the serial ports: latch, bits read */
    uint16_t pads[2];                   /* the buttons held, B in bit 15 ... R in bit 4 */
    uint8_t mdr;                        /* the processor's data bus */
    int dma_pending;
    int hdma_line_done, hdma_init_done, refresh_done;
    /* work RAM and its port */
    uint8_t wram[0x20000];
    uint32_t wmadd;
    /* the sound unit */
    snes_apu_t apu;
    /* the cartridge */
    const uint8_t *rom; uint32_t rom_size, rom_mask;
    int hirom;
    uint8_t sram[0x20000]; uint32_t sram_size, sram_mask;
    /* the picture: 15-bit colours, a line at a time */
    uint16_t fb[SNES_H][SNES_W];
    int lines;                          /* 224 or 239 */
    /* for the bench: told each processor cycle (at its read or write)
     * and each line of picture as it is made */
    void (*hook_bus)(void *ctx, uint32_t a, int wr, int io, uint8_t v);
    void (*hook_line)(void *ctx, int line, const uint16_t *px);
    void *hook_ctx;
} snes_t;

#ifdef __cplusplus
extern "C" {
#endif
int  snes_load(snes_t *s, const uint8_t *img, long size);   /* 0: it is not an image this knows */
void snes_reset(snes_t *s);
void snes_run_frame(snes_t *s);         /* until the picture's last line is done */
void snes_step(snes_t *s);              /* one processor step (an instruction, an interrupt, a wait) */
/* the picture unit (snes_ppu.c) */
uint8_t snes_ppu_rd(snes_t *s, uint8_t r);
void snes_ppu_wr(snes_t *s, uint8_t r, uint8_t d);
void snes_ppu_line(snes_t *s, int line);
void snes_ppu_latch(snes_t *s);         /* SLHV, or the pins */
void snes_ppu_reset(snes_t *s);
#ifdef __cplusplus
}
#endif
#endif
