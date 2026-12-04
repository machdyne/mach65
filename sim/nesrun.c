/*
 * mach65 -- run a cartridge image on the NES model.
 *
 *   nesrun image.nes frames [out.ppm] [-p pad1hex] [-q] [-s script] [-w wram.bin]
 *
 * Prints each frame's length in dots and a checksum of its picture;
 * writes the last frame as a PPM (colours from build/nes_palette.hex
 * if it is there, grey otherwise).
 *
 * A script plays the pad and takes pictures, for testing a game. One
 * command a line, by frame number, in order; # starts a comment:
 *
 *   120 pad 81        from frame 120 the pad is 81 (hex: bit 0 A,
 *                     1 B, 2 Select, 3 Start, 4 Up, 5 Down, 6 Left,
 *                     7 Right)
 *   300 shot a.ppm    the picture after frame 300
 *   300 peek 6a 2     print 2 bytes (hex count) of CPU memory from 6a:
 *                     the RAM, or the cartridge RAM at 6000-7fff
 *   300 poke 6a 1     write a byte (hex) to the RAM or the cartridge RAM
 *   300 save s.bin    the cartridge RAM to a file
 *
 * -w loads the cartridge RAM from a file first (a saved game).
 * -I lo-hi prints each frame how many processor cycles the program
 * counter spent between lo and hi (hex): give it a game's wait-for-the-
 * next-frame loop, and the rest of the frame is the game's work.
 * -W lo-hi:nlo-nhi prints the length in processor cycles of each stretch
 * of work between two visits to the wait loop lo-hi, not counting the
 * cycles spent in the interrupt handler nlo-nhi: a game's busiest
 * frames are the longest of these.
 * -P file writes, for each address, how many processor cycles were
 * spent with the program counter there (a profile: "addr count" lines).
 *
 * Sources: NESDEV-INES (the file's header).
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../model/nes.h"

static nes_t n;
static uint32_t pal[512];
static int havepal;

uint32_t frame_sum(uint16_t f[240][256])
{
    uint32_t h = 2166136261u; int x, y;
    for (y = 0; y < 240; y++) for (x = 0; x < 256; x++) { h ^= f[y][x]; h *= 16777619u; }
    return h;
}

static void shot(const char *name)
{
    int x, y;
    FILE *f = fopen(name, "wb");
    if (!f) { perror(name); exit(2); }
    fprintf(f, "P6\n256 240\n255\n");
    for (y = 0; y < 240; y++) for (x = 0; x < 256; x++) {
        uint32_t c = havepal ? pal[n.frame[y][x] & 511] : (uint32_t)(((n.frame[y][x] >> 4) & 3) * 0x555555);
        fputc(c >> 16, f); fputc(c >> 8, f); fputc(c, f);
    }
    fclose(f);
}

static uint64_t prof[65536];
static unsigned idle_lo = 1, idle_hi = 0;
static uint64_t idle;
static unsigned w_lo = 1, w_hi = 0, wn_lo = 1, wn_hi = 0;
static uint64_t w_len; static int w_in_wait = 1; static uint64_t w_max; static uint64_t w_hist[64];
static void prof_hook(uint16_t a, int wr, uint8_t v)
{
    (void)a; (void)wr; (void)v;
    prof[n.cpu.pc]++;
    if (n.cpu.pc >= idle_lo && n.cpu.pc <= idle_hi) idle++;
    if (w_lo <= w_hi) {
        int waiting = n.cpu.pc >= w_lo && n.cpu.pc <= w_hi;
        if (waiting && !w_in_wait) {
            if (w_len > w_max) w_max = w_len;
            if (w_len > 25000 && w_len < 60000) printf("heavy: frame %llu, %llu cycles\n", (unsigned long long)n.frames, (unsigned long long)w_len);
            w_hist[w_len / 1000 < 63 ? w_len / 1000 : 63]++;
            w_len = 0;
        }
        w_in_wait = waiting;
        if (!waiting && !(n.cpu.pc >= wn_lo && n.cpu.pc <= wn_hi)) w_len++;
    }
}

static uint8_t peek(unsigned a)
{
    if (a < 0x2000) return n.ram[a & 0x7ff];
    if (a >= 0x6000 && a < 0x8000) return n.wram[a & 0x1fff];
    return 0;
}

/* the script: the next command's frame, and the command */
static FILE *script;
static long s_frame = -1;
static char s_cmd[16], s_arg[256];
static unsigned s_n;

static void script_next(void)
{
    char line[300];
    s_frame = -1;
    while (script && fgets(line, sizeof line, script)) {
        char *h = strchr(line, '#');
        if (h) *h = 0;
        s_arg[0] = 0;
        s_n = 1;
        if (sscanf(line, "%ld %15s %255s %x", &s_frame, s_cmd, s_arg, &s_n) >= 2) return;
        s_frame = -1;
    }
}

static void script_run(long frame)
{
    while (s_frame >= 0 && s_frame <= frame) {
        if (!strcmp(s_cmd, "pad")) n.pad[0] = (uint8_t)strtol(s_arg, 0, 16);
        else if (!strcmp(s_cmd, "shot")) shot(s_arg);
        else if (!strcmp(s_cmd, "peek")) {
            unsigned a = (unsigned)strtol(s_arg, 0, 16), i;
            printf("frame %ld: peek %04x:", frame, a);
            for (i = 0; i < s_n; i++) printf(" %02x", peek(a + i));
            printf("\n");
        } else if (!strcmp(s_cmd, "poke")) {
            unsigned a = (unsigned)strtol(s_arg, 0, 16);
            if (a < 0x2000) n.ram[a & 0x7ff] = (uint8_t)s_n;
            else if (a >= 0x6000 && a < 0x8000) n.wram[a & 0x1fff] = (uint8_t)s_n;
        } else if (!strcmp(s_cmd, "save")) {
            FILE *f = fopen(s_arg, "wb");
            if (!f || fwrite(n.wram, 1, sizeof n.wram, f) != sizeof n.wram) { perror(s_arg); exit(2); }
            fclose(f);
        } else {
            fprintf(stderr, "script: what is %s?\n", s_cmd);
            exit(2);
        }
        script_next();
    }
}

int main(int argc, char **argv)
{
    FILE *f; long sz; uint8_t *img; int frames, i, quiet = 0;
    const char *profile = 0;
    if (argc < 3) { fprintf(stderr, "nesrun image.nes frames [out.ppm] [-p pad] [-q] [-s script] [-w wram]\n"); return 2; }
    f = fopen(argv[1], "rb"); if (!f) { perror(argv[1]); return 2; }
    fseek(f, 0, SEEK_END); sz = ftell(f); fseek(f, 0, SEEK_SET);
    img = malloc(sz); if (fread(img, 1, sz, f) != (size_t)sz) return 2; fclose(f);
    if (nes_load(&n, img, sz)) { fprintf(stderr, "not a cartridge image this model has\n"); return 2; }
    n.has_wram = 1;
    for (i = 3; i < argc; i++) {
        if (!strcmp(argv[i], "-p") && i + 1 < argc) n.pad[0] = (uint8_t)strtol(argv[++i], 0, 16);
        else if (!strcmp(argv[i], "-q")) quiet = 1;
        else if (!strcmp(argv[i], "-s") && i + 1 < argc) {
            script = fopen(argv[++i], "r");
            if (!script) { perror(argv[i]); return 2; }
        } else if (!strcmp(argv[i], "-P") && i + 1 < argc) {
            profile = argv[++i];
            n.trace = prof_hook;
        } else if (!strcmp(argv[i], "-I") && i + 1 < argc) {
            if (sscanf(argv[++i], "%x-%x", &idle_lo, &idle_hi) != 2) return 2;
            n.trace = prof_hook;
        } else if (!strcmp(argv[i], "-W") && i + 1 < argc) {
            if (sscanf(argv[++i], "%x-%x:%x-%x", &w_lo, &w_hi, &wn_lo, &wn_hi) != 4) return 2;
            n.trace = prof_hook;
        } else if (!strcmp(argv[i], "-w") && i + 1 < argc) {
            FILE *w = fopen(argv[++i], "rb");
            if (!w || fread(n.wram, 1, sizeof n.wram, w) != sizeof n.wram) { perror(argv[i]); return 2; }
            fclose(w);
        }
    }
    f = fopen("build/nes_palette.hex", "r");
    if (f) { for (i = 0; i < 512 && fscanf(f, "%x", &pal[i]) == 1; i++); havepal = (i == 512); fclose(f); }
    script_next();
    frames = atoi(argv[2]);
    nes_reset(&n);
    for (i = 0; i < frames; i++) {
        nes_run_frame(&n);
        script_run(i);
        if (idle_lo <= idle_hi) { printf("frame %d: idle %llu\n", i, (unsigned long long)idle); idle = 0; }
        if (!quiet || i == frames - 1)
            printf("frame %d: %llu dots, picture %08x\n", i, (unsigned long long)n.frame_dots, frame_sum(n.frame));
    }
    if (argc > 3 && argv[3][0] != '-') shot(argv[3]);
    if (w_lo <= w_hi) {
        int k;
        printf("work: longest %llu cycles; in thousands:", (unsigned long long)w_max);
        for (k = 0; k < 64; k++) if (w_hist[k]) printf(" %d:%llu", k, (unsigned long long)w_hist[k]);
        printf("\n");
    }
    if (profile) {
        f = fopen(profile, "w");
        if (!f) { perror(profile); return 2; }
        for (i = 0; i < 65536; i++) if (prof[i]) fprintf(f, "%04x %llu\n", i, (unsigned long long)prof[i]);
        fclose(f);
    }
    return 0;
}
