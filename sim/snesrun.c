/*
 * mach65 -- run an SNES image on the model and keep a picture.
 *
 *   snesrun image.sfc frames [out.ppm] [-p pad1hex] [-t]
 *
 * -p: pad 1's buttons, held from the start (B in bit 15 ... R in bit 4).
 * -t: print each frame's master clock count and the processor's place.
 * The picture is the last frame's, 256 x 224 (or 239), colours from
 * 5 bits to 8.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../model/snes.h"

static snes_t S;

int main(int argc, char **argv)
{
    FILE *f;
    long sz;
    uint8_t *img;
    int frames, i, trace = 0;
    const char *out = NULL;
    if (argc < 3) { fprintf(stderr, "snesrun image.sfc frames [out.ppm] [-p pad1] [-t]\n"); return 2; }
    frames = atoi(argv[2]);
    for (i = 3; i < argc; i++) {
        if (!strcmp(argv[i], "-p") && i + 1 < argc) S.pads[0] = (uint16_t)strtol(argv[++i], NULL, 16);
        else if (!strcmp(argv[i], "-t")) trace = 1;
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
    for (i = 0; i < frames; i++) {
        snes_run_frame(&S);
        if (trace) printf("frame %d: clock %llu, pc %02x:%04x\n", i, (unsigned long long)S.clk, S.cpu.pbr, S.cpu.pc);
    }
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
