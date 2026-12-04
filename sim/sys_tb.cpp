// mach65 -- the test bitstream's whole system (boards/nes_test/nes_test.v:
// the NES, the test cartridge, the locked display) against the model,
// at the display's pins before the TMDS encoder.
//
//   sys_tb image.nes frames [-o last.ppm]
//
// A display frame is what lies between two vertical syncs. Checked:
//   - the picture: 640 x 480, every pixel, against the model's frame
//     shown each dot twice and each line twice, black beside it;
//   - every frame the machine makes is shown, once, in order;
//   - the timing: 524 lines a frame, 800 pixel clocks a line, but for
//     the one line of 795 or 796 in a frame the NES makes a dot
//     short; the horizontal sync's width; the machine's dots a frame;
//   - the sound unit's every sample against the model's;
//   - the sound's way out: 48,000 frames a second to the DAC, and the
//     bits on its three wires are the samples the shell made (each
//     twice, once a channel); the one-bit output's density against
//     the samples' mean.
// And it prints the frame rate that follows for a given pixel clock.
// Sources: the model; VESA-DMT; docs/timing.md.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <vector>
#include "Vnes_test.h"
#include "sdram_model.h"
#include "../model/nes.h"

static nes_t n;
static uint32_t pal[512];
// the model's sound, a sample a processor cycle, for the gateware's to be held against
static std::vector<uint16_t> msnd;
static void trace(uint16_t, int, uint8_t) { msnd.push_back(n.apu.out); }


static Sdram<Vnes_test> sdram;
static void tick(Vnes_test *top)
{
    top->sd_dq_i = sdram.dq();
    top->pclk = 1; top->eval();
    sdram.step(top);
    top->sd_dq_i = sdram.dq_fall();
    top->pclk = 0; top->eval();
}

int main(int argc, char **argv)
{
    if (argc < 3) { fprintf(stderr, "sys_tb image.nes frames\n"); return 2; }
    FILE *f = fopen(argv[1], "rb"); if (!f) { perror(argv[1]); return 2; }
    fseek(f, 0, SEEK_END); long sz = ftell(f); fseek(f, 0, SEEK_SET);
    uint8_t *img = (uint8_t *)malloc(sz); if (fread(img, 1, sz, f) != (size_t)sz) return 2; fclose(f);
    int frames = atoi(argv[2]);
    const char *out = 0; bool hashes = false;
    for (int i = 3; i < argc; i++) {
        if (!strcmp(argv[i], "-o") && i + 1 < argc) out = argv[++i];
        if (!strcmp(argv[i], "-h")) hashes = true;     // a line a frame, as sim/gate_tb.v prints them
    }
    f = fopen("build/nes_palette.hex", "r"); if (!f) { perror("build/nes_palette.hex"); return 2; }
    for (int i = 0; i < 512; i++) if (fscanf(f, "%x", &pal[i]) != 1) return 2;
    fclose(f);

    if (nes_load(&n, img, sz)) { fprintf(stderr, "not our test cartridge\n"); return 2; }
    n.trace = trace;
    nes_reset(&n);

    Vnes_test *top = new Vnes_test;
    top->bclk = 0; top->locked = 0; top->pclk = 0;
    for (int i = 0; i < 4; i++) tick(top);
    top->locked = 1;

    static uint32_t pic[480][640];
    long bad = 0;
    long clk = 0, line_at = -1, frame_at = -1, hs_low = 0;
    int hs_p = 1, vs_p = 1, de_p = 0;
    int x = 0, y = 0, lines = 0, shortl = 0, badline = 0, badsync = 0, dots = 0;
    long tot_clk = 0, tot_dots = 0, tot_frames = 0, model_dots = 0, short_frames = 0;
    // the DAC's wires, read as the DAC reads them
    std::vector<int16_t> made, sent;
    double sd_ones = 0, sd_want = 0;
    std::vector<uint16_t> gsnd;
    int bck_p = 0, ws_p = 0, nbits = 0, word = 0; long aclk0 = -1, aframes = 0, dacbad = 0; bool synced = false;
    int fr = -1;                    // -1: before the first sync, not a whole frame
    while (fr < frames) {
        bool sstb = top->snd_stb;
        tick(top);
        clk++;
        if (sstb) gsnd.push_back(top->snd);
        if (top->dot_tick) dots++;
        sd_ones += top->snd_sd; sd_want += top->snd / 65536.0;
        if (top->snd_frame_stb) { made.push_back((int16_t)top->snd_frame); if (aclk0 < 0) aclk0 = clk; else aframes++; }
        {
            int bck = top->snd_bck, ws = top->snd_ws;
            if (bck && !bck_p) {                    // the DAC takes a bit; a word is the 16 after WS changed
                if (ws != ws_p) { if (synced && nbits == 16) sent.push_back((int16_t)word); synced = true; nbits = 0; word = 0; ws_p = ws; }
                if (nbits < 16) { word = (word << 1) | top->snd_din; nbits++; }
            }
            bck_p = bck;
        }
        int hs = top->vhs, vs = top->vvs, de = top->vde;
        if (de) {
            if (!de_p) { if (x != 0 && x != 640) badline++; x = 0; }
            if (x < 640 && y < 480) pic[y][x] = (top->vr << 16) | (top->vg << 8) | top->vb;
            x++;
        } else if (de_p) { if (x != 640) badline++; y++; }
        if (!hs) hs_low++;
        if (hs_p && !hs) {          // a line begins (as the monitor sees it)
            if (line_at >= 0) {
                long len = clk - line_at;
                if (len == 795 || len == 796) shortl++;
                else if (len != 800) badline++;
                lines++;
            }
            line_at = clk;
        }
        if (!hs_p && hs) { if (hs_low != 96) badsync++; hs_low = 0; }
        if (vs_p && !vs) {          // a frame ends
            if (fr >= 0) {
                nes_run_frame(&n);
                long diff = 0; int fx = -1, fy = -1;
                for (int yy = 0; yy < 480; yy++) for (int xx = 0; xx < 640; xx++) {
                    uint32_t want = (xx >= 64 && xx < 576) ? pal[n.frame[yy / 2][(xx - 64) / 2] & 511] : 0;
                    if (pic[yy][xx] != want) { if (!diff) { fx = xx; fy = yy; } diff++; }
                }
                long len = clk - frame_at;
                bool ok = !diff && y == 480 && lines == 524 && !badline && !badsync && shortl <= 1 &&
                          (len == 419200 || (shortl == 1 && (len == 419195 || len == 419196)));
                if (!ok) {
                    bad++;
                    printf("frame %d: %ld pixels differ", fr, diff);
                    if (diff) printf(" (first at %d,%d: %06x, model %06x)", fx, fy, pic[fy][fx], pal[n.frame[fy / 2][(fx - 64) / 2] & 511]);
                    printf("; %d picture lines, %d lines, %d short, %d of wrong length, %d bad syncs, %ld clocks\n", y, lines, shortl, badline, badsync, len);
                    if (bad > 5) break;
                }
                if (hashes) {
                    uint32_t h = 2166136261u;
                    for (int yy = 0; yy < 480; yy++) for (int xx = 0; xx < 640; xx++) { h ^= pic[yy][xx]; h *= 16777619u; }
                    printf("frame %d: picture %08x, %d lines, %ld clocks\n", fr, h, lines, len);
                }
                tot_clk += len; tot_dots += dots; tot_frames++; model_dots += n.frame_dots; short_frames += shortl;
            }
            else nes_run_frame(&n);     // the frame shown before the first sync is not checked
            fr++; frame_at = clk; y = 0; lines = 0; shortl = 0; badline = 0; badsync = 0; dots = 0;
        }
        hs_p = hs; vs_p = vs; de_p = de;
    }
    if (out) {
        f = fopen(out, "wb"); fprintf(f, "P6\n640 480\n255\n");
        for (int yy = 0; yy < 480; yy++) for (int xx = 0; xx < 640; xx++) { fputc(pic[yy][xx] >> 16, f); fputc(pic[yy][xx] >> 8, f); fputc(pic[yy][xx], f); }
        fclose(f);
    }
    printf("system: %ld frames shown, %ld wrong; %ld of them a dot short\n", tot_frames, bad, short_frames);
    printf("  %ld pixel clocks, %ld machine dots (model: %ld): %.4f clocks a frame\n", tot_clk, tot_dots, model_dots, (double)tot_clk / tot_frames);
    if (tot_dots != model_dots) { printf("  the machine's dots differ from the model's\n"); bad++; }
    {
        // every sample made goes out twice, in order; allow for the ends of the run
        size_t j = 0, matched = 0;
        while (j < made.size() && made[j] == 0) j++;        // (silence before the machine starts says nothing)
        size_t k0 = 0;
        if (j < made.size()) {
            while (k0 < sent.size() && sent[k0] != made[j]) k0++;
            for (size_t k = k0; k + 1 < sent.size() && j < made.size(); k += 2, j++) {
                if (sent[k] != made[j] || sent[k + 1] != made[j]) { dacbad++; break; }
                matched++;
            }
        }
        double rate = aframes ? 25193651.0 * aframes / (clk - aclk0) : 0;
        printf("  sound: %zu samples made, %zu words on the DAC's wires, %zu samples matched there in order; %.1f frames a second at the pixel clock\n",
               made.size(), sent.size(), matched, rate);
        size_t nc = gsnd.size() < msnd.size() ? gsnd.size() : msnd.size(), sdiff = 0;
        for (size_t i = 0; i < nc; i++) if (gsnd[i] != msnd[i]) sdiff++;
        printf("  the sound unit: %zu samples, %zu differ from the model's\n", nc, sdiff);
        if (sdiff || nc < 1000) bad++;
        printf("  the one-bit output is high %.4f of the time; the samples' mean is %.4f of full scale\n", sd_ones / clk, sd_want / clk);
        if (sd_ones / clk < sd_want / clk - 0.002 || sd_ones / clk > sd_want / clk + 0.002) { printf("  the one-bit output does not follow the samples\n"); bad++; }
        if (dacbad || matched + 8 < made.size() / 2 || rate < 47990 || rate > 48010) { printf("  the sound's way out is wrong\n"); bad++; }
    }
    printf("  frames a second: %.4f at 25.200000 MHz (one PLL), %.4f at 25.193651 MHz (two); the NES: %.4f\n",
           25200000.0 * tot_frames / tot_clk, 25193650.79 * tot_frames / tot_clk, 21477272.727 / 4 / 89341.5);
    if (sdram.first_cmd >= 0) {
        printf("  SDRAM: %ld writes, %ld reads, %ld refreshes (longest gap %.1f us; allowed 7.8 on average, 64 ms in all), %ld rule(s) broken\n",
               sdram.writes, sdram.reads, sdram.refs, sdram.max_ref_gap * 0.0397, sdram.errors);
        if (sdram.errors || !sdram.reads || sdram.max_ref_gap > 394) bad++;
    }
    return bad != 0;
}
