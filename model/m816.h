/*
 * mach65 -- reference model of the 16-bit core (m816): the WDC 65C816
 * as in the SNES's processor, in native and emulation mode, every bus
 * cycle as the real one makes it, the internal ones included.
 *
 * Sources: WDC-816 (the data sheet: registers, instructions, and the
 * cycle-by-cycle table of each addressing mode), SST-816 (observed
 * behaviour).
 */
#ifndef M816_H
#define M816_H
#include <stdint.h>

/* what a bus cycle is: the processor's VDA, VPA, VPB and MLB outputs.
 * A cycle with neither VDA nor VPA is an internal one: it has an
 * address on the bus, but nothing is read or written. */
enum { M816_VDA = 1, M816_VPA = 2, M816_VPB = 4, M816_MLB = 8 };

typedef struct m816 {
    uint16_t pc, s, a, x, y, d;
    uint8_t  p, dbr, pbr, e;
    /* the bus: one call is one cycle. The system raises and drops
     * nmi_line and irq_line (1 = asserted) from inside these calls. */
    uint8_t (*rd)(void *ctx, uint32_t addr, int kind);
    void    (*wr)(void *ctx, uint32_t addr, uint8_t v, int kind);
    void    (*io)(void *ctx, uint32_t addr, int kind);
    void    *ctx;
    uint8_t  nmi_line, irq_line;
    /* internal */
    uint8_t  nmi_prev, nmi_latch;
    uint8_t  hist[16];          /* interrupt wanted, after each cycle */
    int      k;                 /* cycles of this instruction so far */
    int      take;              /* next step is an interrupt sequence */
    int      wai, stp;
    uint64_t cycles;
} m816_t;

enum { M816_C = 1, M816_Z = 2, M816_I = 4, M816_D = 8, M816_X = 16, M816_M = 32,
       M816_V = 64, M816_N = 128, M816_B = 16 /* emulation mode */ };

#ifdef __cplusplus
extern "C" {
#endif
void m816_reset(m816_t *c);     /* the reset sequence */
int  m816_step(m816_t *c);      /* one instruction or interrupt sequence (or a waiting cycle); its cycles */
#ifdef __cplusplus
}
#endif
#endif
