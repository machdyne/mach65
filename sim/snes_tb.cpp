// mach65 -- the SNES in gateware against the model, on a cartridge image.
//
//   snes_tb [-f frames] [-p pad1hex] [-o last.ppm] image.sfc
//
// Both run the same program from power-on. Compared: every processor
// cycle -- the master clock its read or write happens at, its address,
// read, write or internal, and the byte -- and every line of picture,
// dot for dot. Main memory answers as sh_sdram2x does: in the clock
// that ends TB_MEMLAT clocks after the request (3; build the gateware
// with the same MEMLAT), and the bench checks the spacing of requests
// and the refresh windows that controller needs. Master clocks come
// 1364 in every 1600 clocks, as on the boards.
// Sources: the model and the gateware themselves.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <deque>
#include <vector>
#include "Vsnes.h"
#include "../model/snes.h"
#ifndef TB_MEMLAT
#define TB_MEMLAT 3
#endif

static snes_t M;
struct Ev { uint64_t clk; uint32_t a; int wr, io; uint8_t v; };
struct Line { int line; uint16_t px[256]; };
static std::deque<Ev> evq;
static std::deque<Line> lnq;
static void hook_bus(void *, uint32_t a, int wr, int io, uint8_t v) { evq.push_back({ M.clk, a, wr, io, v }); }
static void hook_line(void *, int line, const uint16_t *px) { Line l; l.line = line; memcpy(l.px, px, sizeof l.px); lnq.push_back(l); }
struct AEv { uint64_t clk; uint16_t a; int kind; uint8_t v; };
static std::deque<AEv> apq;
static void hook_apu(void *, uint16_t a, int kind, uint8_t v) { apq.push_back({ M.clk, a, kind, v }); }
struct SEv { int16_t l, r; };
static std::deque<SEv> sndq;
static void hook_snd(void *, int16_t l, int16_t r) { sndq.push_back({ l, r }); }

static uint8_t *mem;

int main(int argc, char **argv)
{
    Verilated::commandArgs(argc, argv);
    int frames = 10, i;
    uint16_t pad = 0;
    const char *img_path = NULL, *out = NULL;
    for (i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "-f") && i + 1 < argc) frames = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-p") && i + 1 < argc) pad = (uint16_t)strtol(argv[++i], NULL, 16);
        else if (!strcmp(argv[i], "-o") && i + 1 < argc) out = argv[++i];
        else if (argv[i][0] != '+') img_path = argv[i];      // (+...: Verilator's)
    }
    if (!img_path) { fprintf(stderr, "snes_tb [-f frames] [-p pad] [-o out.ppm] image.sfc\n"); return 2; }
    FILE *f = fopen(img_path, "rb");
    if (!f) { perror(img_path); return 2; }
    fseek(f, 0, SEEK_END); long sz = ftell(f); fseek(f, 0, SEEK_SET);
    uint8_t *img = (uint8_t *)malloc(sz);
    if (fread(img, 1, sz, f) != (size_t)sz) return 2;
    fclose(f);
    if (!snes_load(&M, img, sz)) { fprintf(stderr, "%s: not an image the model knows\n", img_path); return 1; }
    M.pads[0] = pad;
    M.hook_bus = hook_bus; M.hook_line = hook_line;
    M.apu.hook = hook_apu;
    M.apu.hook_snd = hook_snd;
    snes_reset(&M);

    // main memory: work RAM 0, SRAM 40000h, ROM 1000000h
    mem = (uint8_t *)calloc(1 << 25, 1);
    memcpy(mem + 0x1000000, M.rom, M.rom_size);

    Vsnes *top = new Vsnes;
    top->hirom = M.hirom; top->rom_size = M.rom_size; top->rom_mask = M.rom_mask;
    top->sram_mask = M.sram_mask; top->sram_en = M.sram_size != 0;
    top->pad0 = pad; top->pad1 = 0;
    top->mce = 0; top->rst = 1; top->clk = 0; top->eval();
    top->clk = 1; top->eval(); top->clk = 0; top->eval();
    top->rst = 0; top->eval();

    uint64_t ticks = 0, cycles = 0, clocks = 0, lines_ok = 0;
    uint64_t dq[4] = { ~0ull, ~0ull, ~0ull, ~0ull }; uint8_t dv[4]; unsigned dn = 0;
    uint64_t last_req = 0, refs = 0, memerr = 0, acycles = 0, samples = 0, loud = 0; int alate = 0;
    int acc = 0, frame = 0;
    static uint16_t gl[256], last[239][256];
    while (frame < frames) {
        // this clock: a master clock or not
        int sum = acc + 1364;
        int mce = sum >= 1600;
        acc = mce ? sum - 1600 : sum;
        top->mce = mce;
        // main memory as sh_sdram2x: a request seen now (set at the edge
        // that began this clock) has its byte on mem_q in the clock
        // TB_MEMLAT-1 after this one, and rubbish before; requests,
        // refreshes among them, two clocks apart at least
        if (top->mem_req) {
            uint32_t a = top->mem_addr & 0x1ffffff;
            if (clocks - last_req < 2 && memerr++ < 10) printf("memory: requests %llu clocks apart, clock %llu\n", (unsigned long long)(clocks - last_req), (unsigned long long)clocks);
            last_req = clocks;
            if (top->mem_rf) refs++;
            else if (top->mem_we) mem[a] = top->mem_d;
            else { dq[dn & 3] = clocks + TB_MEMLAT - 1; dv[dn & 3] = mem[a]; dn++; }
        }
        if (TB_MEMLAT > 1 && clocks == last_req + 1) top->mem_q = 0xa5 ^ (uint8_t)clocks;
        for (int k = 0; k < 4; k++) if (dq[k] == clocks) top->mem_q = dv[k];
        top->eval();
        top->clk = 1; top->eval(); top->clk = 0; top->eval();
        clocks++;
        if (mce) ticks++;
        if (top->frame_start) frame++;
        if (top->dbg_alate && !alate) { alate = 1; printf("frame %d: the sound unit's RAM answered late\n", frame); }
        if (top->snd_stb) {
            while (sndq.empty()) snes_step(&M);
            SEv e = sndq.front(); sndq.pop_front();
            if (e.l != (int16_t)top->snd_l || e.r != (int16_t)top->snd_r) {
                printf("sound sample %llu (frame %d): gateware %d %d, model %d %d\n", (unsigned long long)samples, frame,
                       (int16_t)top->snd_l, (int16_t)top->snd_r, e.l, e.r);
                return 1;
            }
            if (e.l || e.r) loud++;
            samples++;
        }
        if (top->dbg_acyc) {
            while (apq.empty()) snes_step(&M);
            AEv e = apq.front(); apq.pop_front();
            if (e.clk != ticks || e.a != top->dbg_aaddr || e.kind != top->dbg_akind || e.v != top->dbg_adata) {
                printf("sound cycle %llu (frame %d): gateware at clock %llu: %04x %d %02x; model at clock %llu: %04x %d %02x\n",
                       (unsigned long long)acycles, frame, (unsigned long long)ticks, top->dbg_aaddr, top->dbg_akind, top->dbg_adata,
                       (unsigned long long)e.clk, e.a, e.kind, e.v);
                return 1;
            }
            acycles++;
        }
        if (top->dbg_cyc) {
            while (evq.empty()) snes_step(&M);
            Ev e = evq.front(); evq.pop_front();
            int wr = top->dbg_wr, io = top->dbg_io;
            uint8_t v = top->dbg_data;
            if (e.clk != ticks || e.a != top->dbg_addr || e.wr != wr || e.io != io || (!io && e.v != v)) {
                printf("cycle %llu (frame %d, line %d, h %d): gateware at clock %llu: %06x %s %02x; model at clock %llu: %06x %s %02x\n",
                       (unsigned long long)cycles, frame, top->dbg_v, top->dbg_h, (unsigned long long)ticks, top->dbg_addr,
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
                    printf("frame %d: gateware line %d, model line %d; dot %d: gateware %04x, model %04x\n",
                           frame, line, l.line, x, x < 256 ? gl[x] : 0, x < 256 ? l.px[x] : 0);
                    if (getenv("SNES_TB_LINE")) {
                        for (int k = 0; k < 256; k++) if (gl[k] != l.px[k]) printf("  %3d: gateware %04x model %04x\n", k, gl[k], l.px[k]);
                        printf("  model sprites:");
                        for (int n = 0; n < 4; n++) printf(" %d,%d", M.ppu.oam[n * 4], M.ppu.oam[n * 4 + 1]);
                        printf("\n");
                    }
                    return 1;
                }
                memcpy(last[line - 1], gl, sizeof gl);
                lines_ok++;
            }
        }
    }
    printf("snes_tb %s: %d frames, %llu processor cycles, %llu lines, %llu master clocks: the same\n", img_path, frames,
           (unsigned long long)cycles, (unsigned long long)lines_ok, (unsigned long long)ticks);
    printf("  sound processor: %llu cycles the same; DSP: %llu samples the same, %llu of them not silent\n",
           (unsigned long long)acycles, (unsigned long long)samples, (unsigned long long)loud);
    printf("  main memory: latency %d, %llu refreshes, %llu broken rules\n", TB_MEMLAT, (unsigned long long)refs, (unsigned long long)memerr);
    if (memerr || alate) return 1;
    if (out) {
        f = fopen(out, "wb");
        fprintf(f, "P6\n256 224\n255\n");
        for (int y = 0; y < 224; y++)
            for (int x = 0; x < 256; x++) {
                uint16_t c = last[y][x];
                uint8_t px[3] = { (uint8_t)((c & 31) << 3), (uint8_t)(((c >> 5) & 31) << 3), (uint8_t)(((c >> 10) & 31) << 3) };
                fwrite(px, 1, 3, f);
            }
        fclose(f);
    }
    return 0;
}
