// mach65 -- sh_sdram2x against an SDRAM that keeps the data sheet's
// times, with a machine that asks as the SNES does: a request every
// two pixel clocks or more, reads checked at the third pixel clock
// edge after, nine refreshes asked for every line, among them.
//
//   sdram2x_tb [requests]
//
// Time steps of a quarter pixel clock (9.92 ns): clk2 rises at even
// steps and falls at odd ones; the part's clock is clk2 inverted, so
// it takes commands at the odd steps. A read's word is on the pins
// from the part's edge after READ (plus nothing: the worst case for
// the setup) up to its second edge after READ (CAS latency 2), and
// rubbish otherwise.
// Sources: the SDRAM parts' data sheets (the times; as remembered,
// see sh_sdram2x.v).
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <vector>
#include "Vsh_sdram2x.h"

#include "sdram2x_part.h"

int main(int argc, char **argv) {
    long nreq = argc > 1 ? atol(argv[1]) : 200000;
    Vsh_sdram2x *top = new Vsh_sdram2x;
    Part<Vsh_sdram2x> P;
    std::vector<uint8_t> shadow(1 << 25, 0);
    for (uint32_t i = 0; i < (1u << 24); i++) { shadow[2 * i] = 0x5a; shadow[2 * i + 1] = 0x5a; }
    srand(1);
    long step = 0, pc = 0, done = 0, bad = 0, wins = 0;
    long next_at = 0, chk_at = -1, line_pc = 0, refs_due = 0; uint8_t want = 0;
    top->rst = 1; top->clk = 0; top->clk2 = 0; top->req = 0; top->rf = 0; top->self_ref = 1;
    top->eval();
    bool running = false;
    long hold_until = -1;
    while (done < nreq) {
        double t = step * STEP;
        int q = step & 3;
        // the edges
        top->clk2 = (q & 1) == 0;
        top->clk = q < 2;
        if (q == 0) {
            // a pixel clock edge: check a read due now (its value before the edge)
            if (pc == chk_at) {
                if (top->q != want) { if (bad++ < 10) printf("pixel clock %ld: read %02x, want %02x\n", pc, top->q, want); }
                done++;
            }
        }
        top->eval();
        if (q & 1) { P.clock(top, t); top->sd_dq_i = P.dq(); top->eval(); }
        if (q == 0) {
            // the machine, at its edge: registered outputs change now
            if (pc == 20) top->rst = 0;
            top->req = 0; top->rf = 0;
            if (top->ready && !running) { running = true; top->self_ref = 0; line_pc = pc; next_at = pc + 3; }
            if (running) {
                long lp = pc - line_pc;
                if (lp >= 1600) { line_pc = pc; lp = 0; }
                if (lp == 0) { refs_due += 9; wins++; }
                if (pc >= next_at && refs_due && (rand() & 1)) {
                    top->req = 1; top->rf = 1; refs_due--;
                    next_at = pc + 2;
                } else if (pc >= next_at) {
                    uint32_t a = (rand() & 1) ? (rand() & 0x1ffff) : ((rand() << 8 ^ rand()) & 0x1ffffff);
                    if (rand() & 1) {
                        uint8_t d = rand();
                        top->req = 1; top->we = 1; top->addr = a; top->d = d; shadow[a] = d;
                    } else {
                        top->req = 1; top->we = 0; top->addr = a; want = shadow[a]; chk_at = pc + 3;
                        if (chk_at > hold_until) hold_until = chk_at;
                    }
                    next_at = pc + 2 + (rand() % 4 == 0 ? rand() % 6 : 0);
                }
            }
            top->eval();
            pc++;
        }
        step++;
    }
    double avg = P.mode ? (step * STEP - P.first) / P.refs : 0;
    printf("sdram2x_tb: %ld reads checked, %ld wrong; %ld reads, %ld writes, %ld refreshes (%ld windows), max gap %.1f us, %.2f us on average; %ld broken rules\n",
           done, bad, P.reads, P.writes, P.refs, wins, P.max_gap / 1000, avg / 1000, P.errors);
    return (bad || P.errors || P.max_gap > 70000 || avg > 7800) ? 1 : 0;
}
