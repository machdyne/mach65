/*
 * mach65 -- reference model of the NES: the processor (m65), the
 * picture unit, the memory map and the simplest cartridge. A dot at a
 * time; rtl/nes follows it function for function, so that what is
 * tested against this is what is built.
 *
 * What is in it and what is not: docs/nes.md.
 * Sources: NESDEV-PPU, NESDEV-CPU (docs/cleanroom.md).
 */
#ifndef NES_H
#define NES_H
#include <stdint.h>
#include "m65.h"
#include "nes_apu.h"

typedef struct {
    /* counters */
    int dot, line;              /* 0..340, 0..261; line 261 is the one before the picture */
    int odd;
    /* registers */
    uint8_t nmi_en, spr16, bg_tab, spr_tab, inc32;
    uint8_t grey, bg_left, spr_left, bg_en, spr_en, emph;
    uint8_t vbl, s0hit, ovf;
    uint16_t v, t;
    uint8_t fx, w;
    uint8_t oam_addr, rdbuf, iolatch;
    uint8_t rd_latch, rd_cnt;   /* a read of the data port fills the buffer three dots later */
    uint8_t decay[3];           /* frames left to bits 7-6, 5, 4-0 of iolatch */
    uint8_t oam[256];
    uint8_t pal[32];
    /* the bus */
    uint16_t addr;
    /* background */
    uint8_t nt, at, ptl;
    uint16_t bgl, bgh, atl, ath;
    /* sprites: the eight found for the next line, and the eight on this one */
    uint8_t sec_y[8], sec_t[8], sec_a[8], sec_x[8], sec_ok[8];
    uint8_t sec_n, sec_s0;
    uint8_t ev_n, ev_m, ev_state, ev_latch;     /* the search through the 64 */
    uint8_t sp_lo[8], sp_hi[8], sp_at[8], sp_x[8];
    uint8_t s0line;
} nes_ppu_t;

/* MMC5's state (nes_cart.h says what each is) */
typedef struct {
    uint8_t prg_mode, chr_mode, prot1, prot2, ex_mode, nt_map, fill_tile, fill_attr;
    uint8_t prg[5];             /* 5113h-5117h */
    uint16_t chr_a[8], chr_b[4];/* 5120h-5127h, 5128h-512Bh: ten bits, 5130h's at the write on top */
    uint8_t chr_hi, last_b;     /* 5130h; the last pattern registers written were 5128h-512Bh */
    uint8_t split_ctl, split_scroll, split_bank, split_y;
    uint8_t irq_target, irq_en, irq_pend, in_frame, line_cnt;
    uint8_t mul_a, mul_b;
    uint8_t ext;                /* the tile being fetched: its byte of extended attributes */
    uint8_t ex[1024];           /* its own RAM */
} mmc5_t;

/* A serial EEPROM (Bandai's boards): the lines, and where the chip is in a transfer */
typedef struct {
    uint8_t scl, sda;           /* as last driven */
    uint8_t out;                /* what the chip drives on SDA (1: let go) */
    uint8_t rw_host;            /* the processor has let go of the data line */
    uint8_t state, bits, byte, addr, rw;
} eeprom_t;

typedef struct nes {
    m65_t cpu;
    nes_ppu_t ppu;
    nes_apu_t apu;
    int in_dmc;                 /* the sample channel's fetch is under way */
    int dmc_wait;               /* cycles since it asked */
    uint8_t joy_last[2];        /* the last cycle read this controller port */
    uint8_t ram[0x800];
    uint8_t wram[0x2000];       /* 6000h-7FFFh: the cartridge's own memory, where it has some */
    int has_wram;
    uint8_t bus;                /* the last byte on the processor's data bus */
    uint8_t vram[0x800];
    /* the cartridge */
    const uint8_t *prg; uint32_t prg_mask;
    const uint8_t *chr; uint32_t chr_mask; uint8_t chr_ram[0x4000]; int has_chr_ram;  /* (16 KB: mapper 13's) */
    int mapper;                 /* the iNES number: nes_cart.h has the ones there are */
    uint8_t sub;                /* the NES 2.0 submapper, or 0 */
    uint8_t alt, batt;          /* the header's "four screens" and battery bits (some mappers' variants) */
    uint8_t mirror;             /* name tables: 0 one above the other, 1 side by side, 2 and 3 the first or the second alone */
    uint8_t bank;               /* mappers 2, 3, 7: their one register */
    uint8_t m1_sr, m1_cnt, m1_ctrl, m1_chr0, m1_chr1, m1_prg, m1_lastw;
    uint8_t m3_sel, m3_r[8], m3_latch, m3_cnt, m3_reload, m3_irq_en, m3_irq;
    uint8_t a12_prev, a12_low;  /* the picture unit's address line 12, and for how many cycles it has been low */
    /* the other mappers' registers: what each holds is in nes_cart.h */
    uint8_t r[16];              /* bank numbers */
    uint16_t c[8];              /* pattern banks of 1 KB (VRC4's have 9 bits) */
    uint8_t sel, mode, x;       /* a register select, a mode, one more */
    uint8_t latch0, latch1;     /* MMC2 and MMC4: 0 for FD, 1 for FE */
    uint16_t p_prev;            /* the picture unit's address in the dot before */
    uint16_t ic, il;            /* the interrupt counter and its reload value */
    uint8_t ien, icen, iflag;   /* interrupt enabled, counting enabled, asked for */
    uint8_t ia, ipre_tog;       /* VRC: enable after acknowledge; Sunsoft-3: which byte next */
    int16_t ipre;               /* VRC's prescaler, RAMBO-1's */
    uint8_t idly;               /* RAMBO-1, TC0690: cycles until a request shows */
    uint8_t reads2007;          /* mapper 185: reads of 2007h since reset (to two) */
    mmc5_t m5;
    eeprom_t ee;                /* its bytes are the first of wram[] */
    /* controllers: bit 0 A, 1 B, 2 Select, 3 Start, 4 Up, 5 Down, 6 Left, 7 Right */
    uint8_t pad[2], pad_sh[2], strobe;
    /* sprite DMA */
    int phase;                  /* which half of the get/put pair this cycle is */
    int dma; uint8_t dma_page;
    /* the picture: colour (6 bits) and emphasis (3) of each dot */
    uint16_t frame[240][256];
    uint64_t dots;              /* since power-on */
    uint64_t frames;
    uint64_t frame_dots;        /* dots in the frame that just ended */
    uint64_t last_frame_at;
    /* for the tests: called with every processor cycle's address, direction and byte */
    void (*trace)(uint16_t a, int wr, uint8_t v);
} nes_t;

#ifdef __cplusplus
extern "C" {
#endif
/* a cartridge image as a file has it (iNES): 0, or -1 if it is not one this model has */
int  nes_load(nes_t *n, const uint8_t *img, long size);
int  nes_header_mapper(const uint8_t *header);
int  nes_header_sub(const uint8_t *header);
void nes_reset(nes_t *n);
void nes_run_frame(nes_t *n);   /* until the picture's last dot has been drawn */
#ifdef __cplusplus
}
#endif
#endif
