// mach65 -- the SNES test's machine with its memory (boards/snes_test/
// snes_sys.v: the machine, the ROM in block RAM, sh_sdram2x) against
// the model, with an SDRAM that keeps the data sheet's times
// (sdram2x_part.h): from power-on, through the SDRAM's start, every
// processor cycle and every line compared, as snes_tb.
//
//   snes_sys_tb [-f frames] [-p pad1hex] image.sfc
//
// The image is the one built into the ROM (build/roms/mach65-snes-
// test.hex). Time steps of a quarter pixel clock, as sdram2x_tb.
// Sources: the model and the gateware themselves.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <deque>
#include "Vsnes_sys.h"
#include "../model/snes.h"
#include "sdram2x_part.h"

static snes_t M;
struct Ev { uint64_t clk; uint32_t a; int wr, io; uint8_t v; };
struct Line { int line; uint16_t px[256]; };
static std::deque<Ev> evq;
static std::deque<Line> lnq;
static void hook_bus(void *, uint32_t a, int wr, int io, uint8_t v) { evq.push_back({ M.clk, a, wr, io, v }); }
static void hook_line(void *, int line, const uint16_t *px) { Line l; l.line = line; memcpy(l.px, px, sizeof l.px); lnq.push_back(l); }

int main(int argc, char **argv)
{
    Verilated::commandArgs(argc, argv);
    int frames = 10, i;
    uint16_t pad = 0;
    const char *img_path = NULL;
    for (i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "-f") && i + 1 < argc) frames = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-p") && i + 1 < argc) pad = (uint16_t)strtol(argv[++i], NULL, 16);
        else img_path = argv[i];
    }
    if (!img_path) { fprintf(stderr, "snes_sys_tb [-f frames] [-p pad] image.sfc\n"); return 2; }
    FILE *f = fopen(img_path, "rb");
    if (!f) { perror(img_path); return 2; }
    fseek(f, 0, SEEK_END); long sz = ftell(f); fseek(f, 0, SEEK_SET);
    uint8_t *img = (uint8_t *)malloc(sz);
    if (fread(img, 1, sz, f) != (size_t)sz) return 2;
    fclose(f);
    if (!snes_load(&M, img, sz)) { fprintf(stderr, "%s: not an image the model knows\n", img_path); return 1; }
    M.pads[0] = pad;
    M.hook_bus = hook_bus; M.hook_line = hook_line;
    snes_reset(&M);

    Vsnes_sys *top = new Vsnes_sys;
    Part<Vsnes_sys> P;
    for (int w = 0; w < 0x10000; w++) P.mem[w] = 0;      // work RAM as the model starts it
    for (int w = 0x40000; w < 0x48000; w++) P.mem[w] = 0; // and the sound unit's
    for (int w = 0x20000; w < 0x20400; w++) P.mem[w] = 0; // and the cartridge's RAM (on the board: whatever the SDRAM holds)
    top->pad0 = pad; top->pad1 = 0;
    top->rst_p = 1; top->rst_m = 1; top->pclk = 0; top->clk2 = 0;
    top->eval();

    uint64_t step = 0, pc = 0, ticks = 0, cycles = 0, lines_ok = 0, ready_at = 0;
    int frame = 0, mrst = 7;
    static uint16_t gl[256];
    while (frame < frames) {
        int q = step & 3;
        top->clk2 = (q & 1) == 0;
        top->pclk = q < 2;
        int mce_now = q == 0 && top->dbg_mce;     // this clock's, before its edge
        top->eval();
        if (q & 1) { P.clock(top, step * STEP); top->sd_dq_i = P.dq(); top->eval(); }
        if (q == 0) {
            // after the pixel clock's edge: what it registered
            if (mce_now) ticks++;
            if (top->frame_start) frame++;
            if (top->dbg_alate) { printf("frame %d: the sound unit's RAM answered late\n", frame); return 1; }
            if (top->dbg_cyc) {
                while (evq.empty()) snes_step(&M);
                Ev e = evq.front(); evq.pop_front();
                int wr = top->dbg_wr, io = top->dbg_io;
                uint8_t v = top->dbg_data;
                if (e.clk != ticks || e.a != top->dbg_addr || e.wr != wr || e.io != io || (!io && e.v != v)) {
                    printf("cycle %llu (frame %d): gateware at clock %llu: %06x %s %02x; model at clock %llu: %06x %s %02x\n",
                           (unsigned long long)cycles, frame, (unsigned long long)ticks, top->dbg_addr,
                           io ? "io" : wr ? "w " : "r ", v, (unsigned long long)e.clk, e.a, e.io ? "io" : e.wr ? "w " : "r ", e.v);
                    return 1;
                }
                cycles++;
            }
            if (top->pix_we) {
                gl[top->pix_x] = top->pix;
                if (top->pix_x == 255) {
                    int line = top->pix_line + 1;
                    while (lnq.empty()) snes_step(&M);
                    Line l = lnq.front(); lnq.pop_front();
                    if (l.line != line || memcmp(l.px, gl, sizeof gl)) {
                        int x = 0;
                        while (x < 256 && l.px[x] == gl[x]) x++;
                        printf("frame %d: gateware line %d, model line %d; dot %d differs\n", frame, line, l.line, x);
                        return 1;
                    }
                    lines_ok++;
                }
            }
            // the board's resets, as top.v makes them (registered at this edge)
            if (pc == 20) top->rst_p = 0;
            mrst = ((mrst << 1) | (top->rst_p || !top->ready)) & 7;
            if (top->ready && !ready_at) ready_at = pc;
            top->rst_m = (mrst >> 2) & 1;
            top->eval();
            pc++;
        }
        step++;
    }
    double avg = (step * STEP - P.first) / P.refs;
    printf("snes_sys_tb %s: %d frames, %llu processor cycles, %llu lines, %llu master clocks: the same\n", img_path, frames,
           (unsigned long long)cycles, (unsigned long long)lines_ok, (unsigned long long)ticks);
    printf("  SDRAM: ready after %.1f us; %ld reads, %ld writes, %ld refreshes, max gap %.1f us, %.2f us on average; %ld broken rules\n",
           ready_at * 4 * STEP / 1000, P.reads, P.writes, P.refs, P.max_gap / 1000, avg / 1000, P.errors);
    return (P.errors || P.max_gap > 70000 || avg > 7800) ? 1 : 0;
}
