// mach65 -- the 2600 in gateware against the model, on a cartridge image.
//
//   a2600_tb [-f frames] [-p pad1hex] [-q pad2hex] [-s at:padhex] [-o last.ppm] [-r rom.bin]... image
//
// Both run the same program from power-on. Compared: every processor
// cycle's address, direction and byte (the cycles WSYNC repeats
// included), and the sound's level after it; every colour clock's pixel.
// A frame is counted at each line VSYNC begins on.
//
//   -s at:hex   from processor cycle `at` on, controller 1 is `hex`
//               (several may be given, in order)
//   -o          the last frame as a picture (160 wide, the lines since
//               VSYNC began), each pixel the colour register's value
//               through the palette in build/a2600_palette.txt
//
// Sources: the model and the gateware themselves.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <vector>
#include <deque>
#include "Va2600.h"
#include "../model/a2600.h"

static a2600_t m;

struct Bus { uint16_t a; uint8_t w, v; uint16_t snd; };
static std::deque<Bus> mtr;
static std::deque<uint16_t> mpx;
static void trace(uint16_t a, int w, uint8_t v) { mtr.push_back({ a, (uint8_t)w, v, (uint16_t)(m.tia.level * 1984) }); }
static int frames_seen;
static uint16_t fb[400][160], fb_last[400][160];
static int fb_lines, last_lines;
static void clock_out(void *, uint16_t pix, int hc, int fl)
{
    mpx.push_back(pix);
    (void)fl;
    int fln = m.tia.fline;      // after the clock: a new frame starts on the line VSYNC began
    if (hc == 0 && fln == 0) {
        memcpy(fb_last, fb, sizeof fb); last_lines = fb_lines; fb_lines = 0; frames_seen++;
    }
    if (hc >= 68 && fln < 400) { fb[fln][hc - 68] = pix; if (fln + 1 > fb_lines) fb_lines = fln + 1; }
}

int main(int argc, char **argv)
{
    int frames = 10;
    const char *ppm = nullptr, *img = nullptr, *board = nullptr;
    uint8_t pad1 = 0, pad2 = 0;
    std::vector<std::pair<long, uint8_t>> sched;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "-f") && i + 1 < argc) frames = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-p") && i + 1 < argc) pad1 = (uint8_t)strtol(argv[++i], 0, 16);
        else if (!strcmp(argv[i], "-q") && i + 1 < argc) pad2 = (uint8_t)strtol(argv[++i], 0, 16);
        else if (!strcmp(argv[i], "-s") && i + 1 < argc) {
            char *c; long at = strtol(argv[++i], &c, 10);
            sched.push_back({ at, (uint8_t)strtol(c + 1, 0, 16) });
        } else if (!strcmp(argv[i], "-o") && i + 1 < argc) ppm = argv[++i];
        else if (!strcmp(argv[i], "-b") && i + 1 < argc) board = argv[++i];    // the board, as a file's name gives it: "E0", "F8SC" ...
        else img = argv[i];
    }
    if (!img) { fprintf(stderr, "usage: a2600_tb [-f frames] [-p hex] [-q hex] [-s at:hex] [-o out.ppm] [-b board] image\n"); return 2; }
    FILE *f = fopen(img, "rb");
    if (!f) { perror(img); return 2; }
    static uint8_t rom[65536];
    uint32_t size = (uint32_t)fread(rom, 1, sizeof rom, f);
    fclose(f);
    int sc, scheme = a2600_scheme_of(size, rom, &sc);
    if (board) {
        char tag[16]; snprintf(tag, sizeof tag, "[%s]", board);
        scheme = a26_board_tag(tag, &sc);
        if (scheme < 0 || !a26_board_fits(scheme, size)) { printf("%s: no board %s of %u bytes\n", img, board, size); return 2; }
    }
    if (scheme < 0) { printf("%s: %u bytes, no board of that size\n", img, size); return 2; }
    int size2k = 0; while ((2048u << size2k) < size) size2k++;
    uint32_t rmask = 1; while (rmask < size) rmask <<= 1; rmask--;

    m.trace = trace; m.clock_out = clock_out; m.pad[0] = pad1; m.pad[1] = pad2;
    a2600_init_as(&m, rom, size, scheme, sc);

    Va2600 *top = new Va2600;
    top->cfg_scheme = scheme; top->cfg_sc = sc; top->cfg_size2k = size2k; top->pad1 = pad1; top->pad2 = pad2;
    top->sw_bw = 0; top->sw_diff = 0; top->off = 0; top->soft_rst = 0; top->cc = 0;
    top->rst = 1;
    auto edge = [&]() {
        top->rom_data = rom[top->rom_addr & rmask];
        top->eval(); top->clk = 1;
        top->rom_data = rom[top->rom_addr & rmask];
        top->eval(); top->clk = 0;
        top->rom_data = rom[top->rom_addr & rmask];
        top->eval();
    };
    for (int i = 0; i < 4; i++) edge();
    top->rst = 0;

    long cyc = 0, clocks = 0;
    uint16_t last_snd = 0;
    int bad = 0;
    size_t si = 0;
    // the gateware's colour clocks: one every 4 clocks; it starts at a line's start, the model at power-on
    for (long t = 0; !bad; t++) {
        top->cc = (t % 4) == 0;
        edge();
        top->cc = 0;
        if (top->pix_stb) {
            while (mpx.empty()) a2600_run_cycle(&m);
            uint16_t want = mpx.front(); mpx.pop_front();
            if (getenv("A26DBG") && clocks < 6) printf("px %ld: gw %03x (hc after %d) model %03x\n", clocks, top->pix, top->hc, want);
            if (top->pix != want) {
                printf("colour clock %ld (frame %d, line %d, clock %d): gateware pixel %03x, model %03x\n",
                       clocks, frames_seen, m.tia.fline, (int)((top->hc + 227) % 228), top->pix, want);
                bad = 1;
            }
            clocks++;
        }
        if (top->dbg_ce) {
            while (mtr.empty()) a2600_run_cycle(&m);
            Bus b = mtr.front(); mtr.pop_front();
            last_snd = b.snd;
            uint8_t gv = top->dbg_rw ? top->dbg_din : top->dbg_dout;
            if (getenv("A26TRACE") && cyc >= atol(getenv("A26TRACE"))) printf("  %ld: gw %04x %c %02x  model %04x %c %02x  (wsync %d)\n", cyc, top->dbg_addr, top->dbg_rw ? 'r' : 'w', gv, b.a, b.w ? 'w' : 'r', b.v, m.tia.wsync);
            if (top->dbg_addr != b.a || (uint8_t)!top->dbg_rw != b.w || gv != b.v) {
                printf("cycle %ld (frame %d): gateware %04x %c %02x, model %04x %c %02x\n", cyc, frames_seen,
                       top->dbg_addr, top->dbg_rw ? 'r' : 'w', gv, b.a, b.w ? 'w' : 'r', b.v);
                bad = 1;
            }
            cyc++;
            while (si < sched.size() && sched[si].first <= cyc) {
                m.pad[0] = sched[si].second; top->pad1 = sched[si].second; si++;
            }
        }
        if (top->snd_stb && top->snd != last_snd) {
            printf("cycle %ld (frame %d): sound, gateware %u, model %u\n", cyc, frames_seen, top->snd, last_snd);
            bad = 1;
        }
        if (frames_seen > frames) break;
    }
    printf("a2600: %s, %u bytes, board %d%s: %d frames, %ld processor cycles, %ld colour clocks%s\n", img, size, scheme,
           sc ? "+SC" : "", frames_seen, cyc, clocks, bad ? "; they DIFFER" : ", every one equal");
    if (ppm && last_lines) {
        static uint8_t pal[256][3];
        FILE *pf = fopen("build/a2600_palette.txt", "r");
        if (pf) { for (int i = 0; i < 128; i++) { unsigned r, g, b; if (fscanf(pf, "%x %x %x", &r, &g, &b) == 3) { pal[2 * i][0] = r; pal[2 * i][1] = g; pal[2 * i][2] = b; } } fclose(pf); }
        else for (int i = 0; i < 256; i++) pal[i][0] = pal[i][1] = pal[i][2] = (uint8_t)((i & 14) * 18);
        FILE *o = fopen(ppm, "wb");
        fprintf(o, "P6 %d %d 255\n", 160, last_lines);
        for (int y = 0; y < last_lines; y++) for (int x = 0; x < 160; x++) {
            uint16_t p = fb_last[y][x];
            uint8_t px[3] = { 0, 0, 0 };
            if (!(p & 0x100)) { px[0] = pal[p & 0xfe][0]; px[1] = pal[p & 0xfe][1]; px[2] = pal[p & 0xfe][2]; }
            fwrite(px, 1, 3, o);
        }
        fclose(o);
    }
    delete top;
    return bad;
}
