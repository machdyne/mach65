// mach65 -- the SPC700 gateware (rtl/apu/spc700.v) against the
// single-step tests, as sim/vecspc.c runs the model: registers and
// memory after one instruction, and every bus cycle. A `ce` every
// SPC_CE clocks (5: the fewest the core allows), or at random from
// 5 to 9 with -r.
//
//   spc700_vec [-r] build/vec/spc700/NN.bin ...
//
// Sources: SST-SPC (the tests), the gateware.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include "Vspc700.h"
#include "Vspc700___024root.h"

static uint8_t mem[65536];
static int u16(const uint8_t *p) { return p[0] | p[1] << 8; }

int main(int argc, char **argv)
{
    Vspc700 *top = new Vspc700;
    auto *r = top->rootp;
    int rnd = 0;
    long tests = 0, bad = 0;
    top->ce = 0; top->clk = 0; top->rst = 1; top->eval();
    top->clk = 1; top->eval(); top->clk = 0; top->rst = 0; top->eval();
    auto tick = [&]() { top->clk = 1; top->eval(); top->clk = 0; top->eval(); };
    for (int fi = 1; fi < argc; fi++) {
        if (!strcmp(argv[fi], "-r")) { rnd = 1; continue; }
        FILE *f = fopen(argv[fi], "rb");
        if (!f) { perror(argv[fi]); return 2; }
        fseek(f, 0, SEEK_END); long n = ftell(f); fseek(f, 0, SEEK_SET);
        uint8_t *b = (uint8_t *)malloc(n);
        if (fread(b, 1, n, f) != (size_t)n) return 2;
        fclose(f);
        long fbad = 0;
        for (const uint8_t *p = b; p < b + n; ) {
            int nc = u16(p), ni = u16(p + 2), nf = u16(p + 4);
            const uint8_t *ri = p + 6, *rf = p + 13, *ram = p + 20, *cy = ram + 3 * (ni + nf);
            p = cy + 4 * nc;
            memset(mem, 0, sizeof mem);
            for (int k = 0; k < ni; k++) mem[u16(ram + 3 * k)] = ram[3 * k + 2];
            // the state: the next cycle fetches the opcode
            r->spc700__DOT__upc = 0; r->spc700__DOT__uv = 0; r->spc700__DOT__rstv = 0;
            r->spc700__DOT__pc = u16(ri); r->spc700__DOT__a = ri[2]; r->spc700__DOT__x = ri[3];
            r->spc700__DOT__y = ri[4]; r->spc700__DOT__sp = ri[5]; r->spc700__DOT__psw = ri[6];
            r->spc700__DOT__dv_n = 0;
            top->ce = 0; top->eval();
            int ok = 1, k = 0, why = 0;
            uint8_t op = mem[u16(ri)];
            // the test's cycles, then the next opcode fetch: the instruction is over
            for (k = 0; k <= nc; k++) {
                int wait = rnd ? 5 + rand() % 5 : 5, w;
                for (w = 0; w < wait - 1; w++) tick();
                if (!top->ready) { ok = 0; why = 1; break; }
                if (k == nc) { if (!(op == 0xef || op == 0xff) && !top->sync) { ok = 0; why = 2; } break; }
                int kind = cy[4 * k] & 3, nov = cy[4 * k] & 4;
                if (top->kind != kind) { ok = 0; why = 3; break; }
                if (kind != 2 && top->addr != u16(cy + 4 * k + 1)) { ok = 0; why = 4; break; }
                if (kind == 1) {
                    if (top->dout != cy[4 * k + 3]) { ok = 0; why = 5; break; }
                    mem[top->addr] = top->dout;
                }
                if (kind == 0) { top->din = mem[top->addr]; if (!nov && top->din != cy[4 * k + 3]) { ok = 0; why = 6; break; } }
                top->ce = 1; tick(); top->ce = 0; top->eval();
            }
            if (ok && !(op == 0xef || op == 0xff)) {
                if (top->pc != u16(rf) || top->a != rf[2] || top->x != rf[3] || top->y != rf[4] || top->sp != rf[5] || top->psw != rf[6]) { ok = 0; why = 7; }
                for (int j = 0; j < nf; j++) if (mem[u16(ram + 3 * (ni + j))] != ram[3 * (ni + j) + 2]) { ok = 0; why = 8; }
            }
            tests++;
            if (!ok && fbad++ < 2)
                printf("%s: op %02x pc %04x: fails (%d) at cycle %d: kind %d addr %04x dout %02x; got pc %04x a %02x x %02x y %02x sp %02x psw %02x, want pc %04x a %02x x %02x y %02x sp %02x psw %02x\n",
                       argv[fi], op, u16(ri), why, k, top->kind, top->addr, top->dout, top->pc, top->a, top->x, top->y, top->sp, top->psw,
                       u16(rf), rf[2], rf[3], rf[4], rf[5], rf[6]);
        }
        bad += fbad;
        free(b);
    }
    printf("spc700_vec: %ld tests, %ld failed\n", tests, bad);
    delete top;
    return bad != 0;
}
