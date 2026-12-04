/*
 * mach65 -- the firmware's FAT write code (shell/fw/fatw.c) on this
 * computer, against a card image in a file:
 *   fatw_host card.img [-k N] op ...
 *     save NAME SEED   the save directory made if need be, NAME (8.3)
 *                      written in it: 8192 bytes that follow from SEED
 *     fill             saves F0000.SAV, F0001.SAV ... until there is no room
 *   -k N: the card takes N sector writes and then no more, as if the
 *         power went (the image keeps what was written until then)
 * It prints what each op returned and how many sectors were written.
 * tools/fatwtest.py drives it and checks the image with fatcheck.py.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include "fat.h"
#include "fatw.h"
#include "sd.h"

/* fat.c can read a USB drive (usb.c); there is none here */
int usb_drive_read(uint32_t lba, uint8_t *buf) { (void)lba; (void)buf; return -1; }

static FILE *img;
static long writes, limit = -1;
sd_info_t sd;
int sd_read(uint32_t lba, uint8_t *buf)
{
	if (fseek(img, (long)lba * 512, SEEK_SET)) return -1;
	return fread(buf, 1, 512, img) != 512;
}
int sd_write(uint32_t lba, const uint8_t *buf)
{
	if (limit >= 0 && writes >= limit) return -1;
	writes++;
	if (fseek(img, (long)lba * 512, SEEK_SET)) return -1;
	return fwrite(buf, 1, 512, img) != 512;
}

static void fill(void *ctx, uint32_t n, uint8_t *sec)
{
	uint32_t x = *(uint32_t *)ctx * 2654435761u + n * 40503u + 1;
	for (int i = 0; i < 512; i++) { x = x * 1103515245u + 12345u; sec[i] = (uint8_t)(x >> 16); }
}

static int save(const char *name, uint32_t seed)
{
	fat_entry_t d;
	uint32_t c1, c2;
	int r;
	if (fat_mount(FAT_SD) <= 0) return 100;
	for (int i = 0; i < 4; i++) {
		fat_vol_t *v = &fat_vols[i];
		if (!v->type || !fat_find(v, "\\SYS\\MACH65", &d)) continue;
		if ((r = fatw_mkdir(v, d.cluster, "SAVES", &c1)) != 0) return r;
		if ((r = fatw_mkdir(v, c1, "NES", &c2)) != 0) return r;
		return fatw_save(v, c2, name, 8192, fill, &seed);
	}
	return 101;
}

int main(int argc, char **argv)
{
	int i = 2;
	if (argc < 3) return 2;
	img = fopen(argv[1], "r+b");
	if (!img) { perror(argv[1]); return 2; }
	if (!strcmp(argv[i], "-k")) { limit = atol(argv[i + 1]); i += 2; }
	for (; i < argc; i++) {
		if (!strcmp(argv[i], "save") && i + 2 < argc) {
			int r = save(argv[i + 1], (uint32_t)strtoul(argv[i + 2], 0, 0));
			printf("save %s: %d\n", argv[i + 1], r);
			i += 2;
		} else if (!strcmp(argv[i], "fill")) {
			int r = 0, n = 0;
			char name[13];
			for (; !r && n < 100000; n++) { snprintf(name, sizeof name, "F%05d.SAV", n); r = save(name, (uint32_t)n); }
			printf("fill: %d saved, then %d\n", n - 1, r);
		} else return 2;
	}
	printf("writes %ld\n", writes);
	fclose(img);
	return 0;
}
