/*
 * mach65 -- reference model of the SNES's sound processor, the Sony
 * SPC700: every instruction, and in every cycle what it does on its
 * bus -- a read, a write, or an internal cycle -- as the real one does.
 *
 * Sources: SNESDEV (the SPC-700 instruction set: registers, flags,
 * opcodes, what each does), SST-SPC (observed behaviour: the bus in
 * each cycle, the flags of DIV, DAA and DAS).
 */
#ifndef SPC700_H
#define SPC700_H
#include <stdint.h>

typedef struct spc700 {
    uint16_t pc;
    uint8_t  a, x, y, sp, psw;
    /* the bus: one call is one cycle (io: an internal cycle) */
    uint8_t (*rd)(void *ctx, uint16_t addr);
    void    (*wr)(void *ctx, uint16_t addr, uint8_t v);
    void    (*io)(void *ctx);
    void    *ctx;
    int      stopped;           /* SLEEP or STOP: it only idles from here */
    uint64_t cycles;
} spc700_t;

enum { SPC_C = 1, SPC_Z = 2, SPC_I = 4, SPC_H = 8, SPC_B = 16, SPC_P = 32, SPC_V = 64, SPC_N = 128 };

#ifdef __cplusplus
extern "C" {
#endif
void spc700_reset(spc700_t *c);     /* PC from FFFEh-FFFFh, the rest cleared */
int  spc700_step(spc700_t *c);      /* one instruction (stopped: two idle cycles); its cycles */
#ifdef __cplusplus
}
#endif
#endif
