/*
 * mach65 -- run an SNES image on the model and keep a picture.
 *
 *   snesrun image.sfc frames [out.ppm] [-p pad1hex] [-t] [-w out.wav]
 *
 * -p: pad 1's buttons, held from the start (B in bit 15 ... R in bit 4).
 * -w: the sound, as a WAV file: 16 bits, stereo, 32,000 a second.
 * -t: print each frame's master clock count and the processor's place.
 * The picture is the last frame's, 256 x 224 (or 239), colours from
 * 5 bits to 8.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../model/snes.h"

static snes_t S;
static FILE *wav;
static long wav_n;
static void put16(FILE *f, unsigned v) { fputc(v & 255, f); fputc((v >> 8) & 255, f); }
static void put32(FILE *f, unsigned long v) { put16(f, v & 0xffff); put16(f, (v >> 16) & 0xffff); }
static void snd(void *ctx, int16_t l, int16_t r) { (void)ctx; put16(wav, (uint16_t)l); put16(wav, (uint16_t)r); wav_n++; }
static void wav_head(unsigned long n)
{
    fputs("RIFF", wav); put32(wav, 36 + n * 4); fputs("WAVEfmt ", wav); put32(wav, 16);
    put16(wav, 1); put16(wav, 2); put32(wav, 32000); put32(wav, 128000); put16(wav, 4); put16(wav, 16);
    fputs("data", wav); put32(wav, n * 4);
}

int main(int argc, char **argv)
{
    FILE *f;
    long sz;
    uint8_t *img;
    int frames, i, trace = 0;
    const char *out = NULL;
    if (argc < 3) { fprintf(stderr, "snesrun image.sfc frames [out.ppm] [-p pad1] [-t] [-w out.wav]\n"); return 2; }
    frames = atoi(argv[2]);
    for (i = 3; i < argc; i++) {
        if (!strcmp(argv[i], "-p") && i + 1 < argc) S.pads[0] = (uint16_t)strtol(argv[++i], NULL, 16);
        else if (!strcmp(argv[i], "-t")) trace = 1;
        else if (!strcmp(argv[i], "-w") && i + 1 < argc) { wav = fopen(argv[++i], "wb"); if (!wav) { perror(argv[i]); return 2; } wav_head(0); }
        else out = argv[i];
    }
    f = fopen(argv[1], "rb");
    if (!f) { perror(argv[1]); return 2; }
    fseek(f, 0, SEEK_END); sz = ftell(f); fseek(f, 0, SEEK_SET);
    img = malloc(sz);
    if (fread(img, 1, sz, f) != (size_t)sz) return 2;
    fclose(f);
    if (!snes_load(&S, img, sz)) { fprintf(stderr, "%s: not an image this knows\n", argv[1]); return 1; }
    snes_reset(&S);
    if (wav) S.apu.hook_snd = snd;
    for (i = 0; i < frames; i++) {
        snes_run_frame(&S);
        if (trace) printf("frame %d: clock %llu, pc %02x:%04x\n", i, (unsigned long long)S.clk, S.cpu.pbr, S.cpu.pc);
    }
    if (wav) { fseek(wav, 0, SEEK_SET); wav_head((unsigned long)wav_n); fclose(wav); }
    if (out) {
        int x, y;
        f = fopen(out, "wb");
        fprintf(f, "P6\n256 %d\n255\n", S.lines);
        for (y = 0; y < S.lines; y++)
            for (x = 0; x < 256; x++) {
                uint16_t c = S.fb[y][x];
                uint8_t px[3] = { (uint8_t)((c & 31) << 3 | (c & 31) >> 2), (uint8_t)(((c >> 5) & 31) << 3 | ((c >> 5) & 31) >> 2),
                                  (uint8_t)(((c >> 10) & 31) << 3 | ((c >> 10) & 31) >> 2) };
                fwrite(px, 1, 3, f);
            }
        fclose(f);
    }
    return 0;
}
