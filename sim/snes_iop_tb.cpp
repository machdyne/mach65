// mach65 -- the SNES system from the card to a game (boards/snes/
// snes_sys.v): from power-on the I/O processor's firmware reads the
// card, shows its list, takes Start, loads the image into the SDRAM and
// switches the machine on; from then on the machine is compared with
// the model, as snes_tb does it (every processor cycle, every line).
//
//   snes_iop_tb card.img image.sfc [-f frames] [-p pad1hex]
//
// The card is sim/sdcard_model.h's, the SDRAM sim/sdram2x_part.h's,
// both against their data sheets' rules. `image.sfc` is the same image
// that is on the card, for the model.
// Sources: the model and the gateware themselves.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <deque>
#include "Vsnes_sys.h"
#include "../model/snes.h"
#include "sdram2x_part.h"
#include "sdcard_model.h"

static snes_t M;
struct Ev { uint64_t clk; uint32_t a; int wr, io; uint8_t v; };
struct Line { int line; uint16_t px[256]; };
static std::deque<Ev> evq;
static std::deque<Line> lnq;
static void hook_bus(void *, uint32_t a, int wr, int io, uint8_t v) { evq.push_back({ M.clk, a, wr, io, v }); }
static void hook_line(void *, int line, const uint16_t *px) { Line l; l.line = line; memcpy(l.px, px, sizeof l.px); lnq.push_back(l); }

static Vsnes_sys *top;
static Part<Vsnes_sys> P;
static Card<Vsnes_sys> card;
static uint64_t step;

// one pixel clock: four quarter steps (clk2 twice); returns the master clock of the clock that ended, if any
static int pclock()
{
    int mce = 0;
    for (int q = 0; q < 4; q++) {
        top->clk2 = (q & 1) == 0;
        top->pclk = q < 2;
        if (q == 0) mce = top->dbg_mce;
        top->bclk = 0;
        top->eval();
        if (q & 1) { P.clock(top, step * STEP); top->sd_dq_i = P.dq(); top->eval(); }
        if (q == 0) card.step();
        step++;
    }
    return mce;
}

int main(int argc, char **argv)
{
    if (argc < 3) { fprintf(stderr, "snes_iop_tb card.img image.sfc [-f frames] [-p pad] [-s save.sav] [-o card-after.img]\n"
                                    "  -s: the model's cartridge RAM from this (the save the card has for the image)\n"
                                    "  -o: after the frames, back to the menu, and the card as it is then to this file\n"); return 2; }
    Verilated::commandArgs(argc, argv);
    int frames = 30;
    uint16_t pad = 0;
    const char *sav = NULL, *out = NULL;
    for (int i = 3; i < argc; i++) {
        if (!strcmp(argv[i], "-f") && i + 1 < argc) frames = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-p") && i + 1 < argc) pad = (uint16_t)strtol(argv[++i], NULL, 16);
        else if (!strcmp(argv[i], "-s") && i + 1 < argc) sav = argv[++i];
        else if (!strcmp(argv[i], "-o") && i + 1 < argc) out = argv[++i];
    }
    FILE *f = fopen(argv[1], "rb");
    if (!f) { perror(argv[1]); return 2; }
    fseek(f, 0, SEEK_END); long csz = ftell(f); fseek(f, 0, SEEK_SET);
    card.img.resize(csz);
    if (fread(card.img.data(), 1, csz, f) != (size_t)csz) return 2;
    fclose(f);
    f = fopen(argv[2], "rb");
    if (!f) { perror(argv[2]); return 2; }
    fseek(f, 0, SEEK_END); long sz = ftell(f); fseek(f, 0, SEEK_SET);
    uint8_t *img = (uint8_t *)malloc(sz);
    if (fread(img, 1, sz, f) != (size_t)sz) return 2;
    fclose(f);
    if (!snes_load(&M, img, sz)) { fprintf(stderr, "%s: not an image the model knows\n", argv[2]); return 1; }
    M.pads[0] = pad;
    M.hook_bus = hook_bus; M.hook_line = hook_line;

    // work RAM and the sound unit's as the model starts them (on a board: whatever the SDRAM holds)
    for (int w = 0; w < 0x10000; w++) P.mem[w] = 0;
    for (int w = 0x40000; w < 0x48000; w++) P.mem[w] = 0;
    top = new Vsnes_sys;
    card.top = top;
    top->locked = 0; top->pad0 = 0; top->pad1 = 0; top->mpad1 = 0; top->mpad2 = 0;
    top->reset_key = 0; top->menu_key = 0; top->sd_miso = 1;
    for (int i = 0; i < 8; i++) pclock();
    top->locked = 1;
    uint64_t pc = 0;
    // the menu
    while (!top->show_text && pc < 25200ull * 2000) { pclock(); pc++; }
    if (!top->show_text) { printf("snes_iop_tb: no menu after 2 s\n"); return 1; }
    for (int i = 0; i < 25200 * 300; i++) { pclock(); pc++; }
    printf("snes_iop_tb: the menu at %.0f ms; the card's blocks read: %ld\n", pc / 25200.0, card.blocks);
    top->mpad1 = 0x08;              // Start
    for (int i = 0; i < 25200 * 60; i++) { pclock(); pc++; }
    top->mpad1 = 0;
    uint64_t t0 = pc;
    long sck_n = 0; int sck_p = 0, ss_low = 0;
    while (!top->running && pc - t0 < 25200ull * 3000) {
        pclock(); pc++;
        if (top->sd_sck != sck_p) sck_n++;
        sck_p = top->sd_sck; if (!top->sd_ss) ss_low++;
        if (getenv("SNES_IOP_DBG") && (pc % (25200 * 100)) == 0)
            printf("  %.0f ms: sck edges %ld, ss low %d, led %d, show_text %d\n", pc / 25200.0, sck_n, ss_low, top->led, top->show_text);
    }
    if (!top->running) { printf("snes_iop_tb: the machine did not come on (%ld blocks read, %ld card errors)\n", card.blocks, card.errors); return 1; }
    printf("snes_iop_tb: the machine on at %.0f ms (loading took %.0f ms)\n", pc / 25200.0, (pc - t0) / 25200.0);

    // from here: the machine against the model
    snes_reset(&M);
    if (sav) {
        FILE *sf = fopen(sav, "rb");
        if (!sf) { perror(sav); return 2; }
        size_t n = fread(M.sram, 1, sizeof M.sram, sf);
        fclose(sf);
        if (n != M.sram_size) { printf("snes_iop_tb: %s has %zu bytes, the cartridge RAM %u\n", sav, n, (unsigned)M.sram_size); return 1; }
    }
    top->pad0 = pad;
    uint64_t ticks = 0, cycles = 0, lines = 0;
    int frame = 0;
    static uint16_t gl[256];
    while (frame < frames) {
        int mce = pclock();
        pc++;
        if (mce) ticks++;
        if (top->dbg_alate) { printf("frame %d: the sound unit's RAM answered late\n", frame); return 1; }
        if (top->dbg_cyc) {
            while (evq.empty()) snes_step(&M);
            Ev e = evq.front(); evq.pop_front();
            if (e.clk != ticks || e.a != top->dbg_addr || e.wr != top->dbg_wr || e.io != top->dbg_io || (!e.io && e.v != top->dbg_data)) {
                printf("cycle %llu (frame %d): gateware at clock %llu: %06x %s %02x; model at clock %llu: %06x %s %02x\n",
                       (unsigned long long)cycles, frame, (unsigned long long)ticks, top->dbg_addr,
                       top->dbg_io ? "io" : top->dbg_wr ? "w " : "r ", top->dbg_data,
                       (unsigned long long)e.clk, e.a, e.io ? "io" : e.wr ? "w " : "r ", e.v);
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
                    printf("frame %d: gateware line %d, model line %d: they differ\n", frame, line, l.line);
                    return 1;
                }
                lines++;
                if (line == 1) frame++;
            }
        }
    }
    if (out) {
        // back to the menu, and the save written on the way
        long wb = card.wblocks;
        top->menu_key = 1;
        for (int i = 0; i < 25200 * 100; i++) { pclock(); pc++; }
        top->menu_key = 0;
        for (int i = 0; i < 25200 * 600; i++) { pclock(); pc++; }
        FILE *o = fopen(out, "wb");
        if (!o || fwrite(card.img.data(), 1, card.img.size(), o) != card.img.size()) { perror(out); return 2; }
        fclose(o);
        printf("snes_iop_tb: back at the menu, %ld blocks written to the card (%ld before), the card to %s\n", card.wblocks - wb, wb, out);
        FILE *mo = fopen("build/snes_iop_model.sav", "wb");
        if (mo) { fwrite(M.sram, 1, M.sram_size, mo); fclose(mo); }
    }
    double avg = (step * STEP - P.first) / P.refs;
    printf("snes_iop_tb: %d frames from the card: %llu processor cycles, %llu lines, %llu master clocks: the same\n",
           frames, (unsigned long long)cycles, (unsigned long long)lines, (unsigned long long)ticks);
    printf("  card: %ld blocks read, %ld errors; SDRAM: %ld reads, %ld writes, %ld refreshes, %.2f us on average, %ld broken rules\n",
           card.blocks, card.errors, P.reads, P.writes, P.refs, avg / 1000, P.errors);
    return (P.errors || card.errors) ? 1 : 0;
}
