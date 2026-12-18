// mach65 -- the NES in gateware against the model, on a cartridge image.
//
//   nes_tb [-f frames] [-p pad1hex] [-o last.ppm] [-t] image.nes ...
//
// Both run the same program from power-on. Compared: every processor
// cycle's address, direction and byte, and the sound unit's sample
// after it; every frame's picture, dot for dot; every frame's length
// in dots. The ROMs answer a clock late, as block RAM does, and a dot
// is three clocks.
//
//   -t   the images are other people's test programs (sim/nestest.c
//        says how they report): each runs until it reports, or for the
//        given frames, with the reset button pressed when it asks; its
//        verdict is the model's, and the gateware has to have gone
//        along with every cycle of it.
//
// An image the model has no cartridge logic for is skipped.
// Sources: the model and the gateware themselves; NESDEV-INES.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <vector>
#include "Vnes.h"
#include "../model/nes.h"


static nes_t n;
struct Bus { uint16_t a; uint8_t w, v; uint16_t snd; };
static std::vector<Bus> tr;
static void trace(uint16_t a, int wr, uint8_t v) { tr.push_back({ a, (uint8_t)wr, v, n.apu.out }); }

static Vnes *top;
static const uint8_t *prg, *chr;
static uint32_t prg_mask, chr_mask;
static uint32_t pa_r, ca_r;
static uint32_t pre_l; static int pre_tog_l, pre_wait; static long dots, wr_dot = -100;  // the early pattern address, as the DDR3 boards take it; the dot of the last write that can move it
static int ph3, cph;
static long cyc;
static size_t ti;
static uint16_t fb[240][256];
static bool check_snd;

// One clock. Returns: 0 no dot, 1 a dot, 2 the dot that ends the picture; -1 the two disagree.
static int clock1(int fr)
{
    top->dot_ce = (ph3 == 2);
    top->prg_data = prg[pa_r & prg_mask]; top->chr_data = chr ? chr[ca_r & chr_mask] : 0;
    top->eval();
    bool dot = top->dot_ce;
    uint16_t l0 = top->ppu_line, d0 = top->ppu_dot;
    bool cpu = dot && cph == 2;
    Bus m = { 0, 0, 0, 0 };
    if (cpu) {
        if (ti >= tr.size()) { printf("cycle %ld: the gateware runs on beyond the model\n", cyc); return -1; }
        m = tr[ti++];
        uint8_t gv = top->dbg_rw ? top->dbg_din : top->dbg_dout;
        if (top->dbg_addr != m.a || (uint8_t)!top->dbg_rw != m.w || gv != m.v) {
            printf("cycle %ld (frame %d, line %d dot %d): gateware %04x %c %02x, model %04x %c %02x\n", cyc, fr, l0, d0,
                   top->dbg_addr, top->dbg_rw ? 'r' : 'w', gv, m.a, m.w ? 'w' : 'r', m.v);
            return -1;
        }
        cyc++;
    }
    // The DDR3 boards read a pattern's 16-byte block from the early
    // address (sh_ddr3mem.v), taken a few clocks after `chr_pre_tog`
    // turns: while the picture unit fetches, every pattern read from the
    // ROM must be in the block of the last one.
    // (Not within ten dots of a write to the cartridge or an access to
    // the picture unit: a bank, mirroring or scroll changed between the
    // name-table read and the pattern read -- a $2007 read moves the
    // scroll too -- is a race the boards lose and the console doesn't.)
    if (dot) dots++;
    if (top->chr_pre_tog != pre_tog_l) { pre_tog_l = top->chr_pre_tog; pre_wait = 3; }
    else if (pre_wait && !--pre_wait) pre_l = top->chr_pre_addr;
    if (cpu && ((!top->dbg_rw && top->dbg_addr >= 0x4020) || (top->dbg_addr & 0xe000) == 0x2000)) wr_dot = dots;
    if (dot && chr && top->chr_cs && top->chr_pre_fast && (l0 < 240 || l0 == 261) && d0 >= 1 && d0 <= 336 && !pre_wait && dots - wr_dot > 10 &&
        (top->chr_addr >> 4) != (pre_l >> 4)) {
        printf("cycle %ld (frame %d, line %d dot %d): a pattern read at %05x, the early address was %05x\n", cyc, fr, l0, d0, top->chr_addr, pre_l);
        return -1;
    }
    pa_r = top->prg_addr; ca_r = top->chr_addr;
    top->clk = 1; top->eval(); top->clk = 0; top->eval();
    if (cpu && check_snd && top->snd != m.snd) {
        printf("cycle %ld (frame %d): sound, gateware %04x, model %04x\n", cyc - 1, fr, top->snd, m.snd);
        return -1;
    }
    if (top->pix_stb) fb[top->pix_y][top->pix_x] = top->pix;
    ph3 = (ph3 + 1) % 3;
    if (dot) { cph = (cph + 1) % 3; return (l0 == 239 && d0 == 340) ? 2 : 1; }
    return 0;
}

int main(int argc, char **argv)
{
    int frames = 300, tests = 0, nrun = 0, nbad = 0, nskip = 0, nfail = 0;
    uint8_t pad = 0; const char *out = 0;
    long total_cyc = 0;
    for (int ai = 1; ai < argc; ai++) {
        if (!strcmp(argv[ai], "-f") && ai + 1 < argc) { frames = atoi(argv[++ai]); continue; }
        if (!strcmp(argv[ai], "-p") && ai + 1 < argc) { pad = (uint8_t)strtol(argv[++ai], 0, 16); continue; }
        if (!strcmp(argv[ai], "-o") && ai + 1 < argc) { out = argv[++ai]; continue; }
        if (!strcmp(argv[ai], "-t")) { tests = 1; continue; }
        FILE *f = fopen(argv[ai], "rb"); if (!f) { perror(argv[ai]); return 2; }
        fseek(f, 0, SEEK_END); long sz = ftell(f); fseek(f, 0, SEEK_SET);
        uint8_t *img = (uint8_t *)malloc(sz); if (fread(img, 1, sz, f) != (size_t)sz) return 2; fclose(f);
        if (nes_load(&n, img, sz)) { nskip++; free(img); continue; }
        prg = n.prg; prg_mask = n.prg_mask; chr = n.chr; chr_mask = n.chr_mask;
        n.has_wram = 1; n.pad[0] = pad; n.trace = trace;
        tr.clear(); ti = 0; cyc = 0; ph3 = 0; cph = 0; pa_r = ca_r = 0; check_snd = true;
        nes_reset(&n);

        top = new Vnes;
        top->cfg_mapper = n.mapper; top->cfg_sub = n.sub; top->cfg_mirror = n.mirror & 1; top->cfg_alt = n.alt; top->cfg_batt = n.batt;
        top->cfg_prg_mask = n.prg_mask >> 13; top->cfg_chr_mask = n.chr_mask >> 10;
        top->cfg_chr_ram = n.has_chr_ram; top->cfg_wram = 1;
        top->pad1 = pad; top->pad2 = 0; top->dot_ce = 0; top->soft_rst = 0; top->off = 0; top->sav_req = 0;
        top->rst = 1; top->clk = 0; top->eval(); top->clk = 1; top->eval(); top->clk = 0; top->eval();
        top->rst = 0;

        int result = -1, resets = 0, wait_reset = 0, armed = 1, bad = 0, fr, settle = 0; long carry = 0;
        for (fr = 0; fr < (tests ? frames * 20 : frames) && !bad; fr++) {
            nes_run_frame(&n);
            long dots = carry; int r; carry = 0;
            while ((r = clock1(fr)) < 2) { if (r < 0) { bad = 1; break; } if (r) dots++; }
            if (bad) break;
            dots++;
            long diff = 0; int fx = -1, fy = -1;
            for (int y = 0; y < 240; y++) for (int x = 0; x < 256; x++)
                if (fb[y][x] != n.frame[y][x]) { if (!diff) { fx = x; fy = y; } diff++; }
            if (diff || (uint64_t)dots != n.frame_dots) {
                printf("frame %d: gateware %ld dots, model %llu; %ld dots of the picture differ", fr, dots, (unsigned long long)n.frame_dots, diff);
                if (diff) printf(" (first at x %d y %d: %03x, model %03x)", fx, fy, fb[fy][fx], n.frame[fy][fx]);
                printf("\n");
                bad = 1; break;
            }
            if (ti == tr.size()) { tr.clear(); ti = 0; }
            if (!tests) continue;
            if (n.wram[1] == 0xde && n.wram[2] == 0xb0 && n.wram[3] == 0x61) {
                if (n.wram[0] == 0x81) {
                    if (!armed) ;
                    else if (!wait_reset) wait_reset = fr + 12;
                    else if (fr >= wait_reset && resets < 8) {
                        // the reset button, for both at the same cycle: the gateware
                        // first catches up to the instruction the model stopped after
                        while (ti < tr.size()) { int r2 = clock1(fr); if (r2 < 0) { bad = 1; break; } if (r2) carry++; }   // (dots of the next frame)
                        if (bad) break;
                        tr.clear(); ti = 0;
                        top->soft_rst = 1; top->dot_ce = 0; top->eval(); top->clk = 1; top->eval(); top->clk = 0; top->eval();
                        top->soft_rst = 0;
                        nes_reset(&n);
                        wait_reset = 0; resets++; armed = 0;
                    }
                } else if (n.wram[0] == 0x80) armed = 1;
                else { result = n.wram[0]; break; }
            } else {
                // the older kind: its verdict appears on the screen and stays
                if (fr >= frames) break;
                if (fr >= 30 && fr % 15 == 0) {
                    char text[1024]; int k = 0;
                    for (int i = 0; i < 960 && k < 1000; i++) { uint8_t t = n.vram[i]; text[k++] = (t >= 0x20 && t < 0x7f) ? (char)t : ' '; }
                    text[k] = 0;
                    if (strstr(text, "PASSED") || strstr(text, "FAILED") || strstr(text, "$0")) { if (++settle == 2) break; }
                }
            }
        }
        if (tests && result < 0 && !bad) {
            // the older kind: the verdict is on the screen (sim/nestest.c reads it; here the gateware's agreement is the point)
            char text[1024]; int k = 0;
            for (int i = 0; i < 960 && k < 1000; i++) { uint8_t t = n.vram[i]; text[k++] = (t >= 0x20 && t < 0x7f) ? (char)t : ' '; }
            text[k] = 0;
            static const char *const good[] = { "PASSED", "Passed", "$01", "159A7A8F", "5E3DF9C4", "85CFD627", "F018C287", "440EF923", "E52F41A5", 0 };
            for (int g = 0; good[g]; g++) if (strstr(text, good[g])) result = 0;
            if (result < 0) result = 1;
        }
        nrun++; total_cyc += cyc;
        if (bad) nbad++;
        if (tests && result != 0 && !bad) nfail++;
        if (tests || bad) printf("%s %s (%d frames, %ld cycles)\n", bad ? "DIFF" : result == 0 ? "same, PASS" : "same, FAIL", argv[ai], fr, cyc);
        fflush(stdout);
        if (out && !bad) {
            uint32_t pal[512]; int ok = 0;
            f = fopen("build/nes_palette.hex", "r");
            if (f) { int i; for (i = 0; i < 512 && fscanf(f, "%x", &pal[i]) == 1; i++); ok = (i == 512); fclose(f); }
            f = fopen(out, "wb"); fprintf(f, "P6\n256 240\n255\n");
            for (int y = 0; y < 240; y++) for (int x = 0; x < 256; x++) {
                uint32_t c = ok ? pal[fb[y][x] & 511] : ((fb[y][x] >> 4) & 3) * 0x555555u;
                fputc(c >> 16, f); fputc(c >> 8, f); fputc(c, f);
            }
            fclose(f);
        }
        delete top; free(img);
    }
    printf("nes: %d programs, %ld processor cycles compared; gateware and model differ on %d", nrun, total_cyc, nbad);
    if (tests) printf("; %d fail their own test", nfail);
    if (nskip) printf("; %d not for this build", nskip);
    printf("\n");
    return nbad || nfail;
}
