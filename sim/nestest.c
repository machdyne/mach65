/*
 * mach65 -- run other people's NES test programs on the model.
 *
 *   nestest [-f frames] [-v] image.nes ...
 *
 * Two kinds of program are understood:
 *   - those that report in memory at 6000h (a status byte, the bytes
 *     DE B0 61, then text): 80h running, 81h "press reset", else the
 *     result, 0 for passed;
 *   - older ones that only write on the screen: run for the given
 *     frames (default 600), then the screen's text is read from the
 *     name table and searched for "PASSED" or "FAILED", or a lone "$01".
 * A line a program: PASS, FAIL (with its text) or ???.
 *
 * The programs are not ours and are not in this repository:
 * tools/fetch_testroms.sh, docs/third-party.md.
 * Sources: NESDEV-INES; the test programs' own readme files (how they
 * report).
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <ctype.h>
#include "../model/nes.h"

static nes_t n;

static void screen(char *out)
{
    int r, c, k = 0;
    for (r = 0; r < 30; r++) {
        int any = 0, start = k;
        for (c = 0; c < 32; c++) {
            uint8_t t = n.vram[r * 32 + c];
            char ch = (t >= 0x20 && t < 0x7f) ? (char)t : ' ';
            if (ch != ' ') any = 1;
            out[k++] = ch;
        }
        while (k > start && out[k - 1] == ' ') k--;
        if (any) out[k++] = '\n'; else k = start;
    }
    out[k] = 0;
}

int main(int argc, char **argv)
{
    int i, frames = 600, verbose = 0, npass = 0, nfail = 0, nunk = 0;
    for (i = 1; i < argc; i++) {
        FILE *f; long sz; uint8_t *img; int fr, mapper, result = -1, resets = 0, wait_reset = 0, armed = 1, settle = 0;
        char text[4096]; const char *verdict;
        if (!strcmp(argv[i], "-f") && i + 1 < argc) { frames = atoi(argv[++i]); continue; }
        if (!strcmp(argv[i], "-v")) { verbose = 1; continue; }
        f = fopen(argv[i], "rb"); if (!f) { perror(argv[i]); return 2; }
        fseek(f, 0, SEEK_END); sz = ftell(f); fseek(f, 0, SEEK_SET);
        img = malloc(sz); if (fread(img, 1, sz, f) != (size_t)sz) return 2; fclose(f);
        mapper = (img[6] >> 4) | (img[7] & 0xf0);
        if (nes_load(&n, img, sz)) { printf("SKIP %s (mapper %d)\n", argv[i], mapper); free(img); continue; }
        n.has_wram = 1;
        nes_reset(&n);
        text[0] = 0;
        for (fr = 0; fr < frames * 20; fr++) {
            nes_run_frame(&n);
            if (n.wram[1] == 0xde && n.wram[2] == 0xb0 && n.wram[3] == 0x61) {
                if (n.wram[0] == 0x81) {            /* it asks for the reset button, a little later */
                    if (!armed) ;                   /* (still the request already answered) */
                    else if (!wait_reset) wait_reset = fr + 12;
                    else if (fr >= wait_reset && resets < 8) { nes_reset(&n); wait_reset = 0; resets++; armed = 0; }
                } else if (n.wram[0] == 0x80) armed = 1;
                else {
                    result = n.wram[0];
                    snprintf(text, sizeof text, "%.4000s", (char *)n.wram + 4);
                    break;
                }
            } else {
                /* the older kind: its verdict appears on the screen and stays */
                if (fr >= frames) break;
                if (fr >= 30 && fr % 15 == 0) {
                    screen(text);
                    if (strstr(text, "PASSED") || strstr(text, "FAILED") || strstr(text, "$0")) { settle++; if (settle == 2) break; }
                }
            }
        }
        if (result < 0) {
            screen(text);
            /* some print only a checksum of what they saw; the right ones are in their sources */
            static const char *const good[] = { "159A7A8F", "5E3DF9C4", "85CFD627", "F018C287", "440EF923", "E52F41A5", 0 };
            int g;
            for (g = 0; good[g]; g++) if (strstr(text, good[g])) result = 0;
            if (result == 0) ;
            else if (strstr(text, "PASSED") || strstr(text, "Passed") || strstr(text, "$01")) result = 0;
            else if (strstr(text, "FAILED") || strstr(text, "Failed") || strstr(text, "$0")) result = 1;
        }
        verdict = result == 0 ? "PASS" : result > 0 ? "FAIL" : "??? ";
        if (result == 0) npass++; else if (result > 0) nfail++; else nunk++;
        printf("%s %s\n", verdict, argv[i]);
        if (result != 0 || verbose) {
            char *t = text; int lines = 0;
            while (*t && lines < (verbose ? 80 : 14)) { char *e = strchr(t, '\n'); if (e) *e = 0; if (*t) { printf("       | %s\n", t); lines++; } if (!e) break; t = e + 1; }
        }
        free(img);
    }
    printf("test programs: %d passed, %d failed, %d unclear\n", npass, nfail, nunk);
    return nfail || nunk;
}
