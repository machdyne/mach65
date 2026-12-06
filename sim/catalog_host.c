/*
 * mach65 -- the menu's list of images (shell/fw/catalog.c) on this
 * computer, against a card image in a file:
 *   catalog_host card.img [DIR]
 * reads \SYS\MACH65\NES (or DIR) as the menu does and prints
 *   found N listed M
 *   then each image in the menu's order: "i<TAB>short name<TAB>size<TAB>name"
 *   then "letters" and the list positions a pad's B+Down steps through
 *   from the top, and those B+Up steps through from the bottom.
 * tools/catalogtest.py makes the images and checks the order.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include "fat.h"
#include "sd.h"
#include "catalog.h"

int usb_drive_read(uint32_t lba, uint8_t *buf) { (void)lba; (void)buf; return -1; }
int sd_write(uint32_t lba, const uint8_t *buf) { (void)lba; (void)buf; return -1; }
sd_info_t sd;
static FILE *img;
static long reads;
int sd_read(uint32_t lba, uint8_t *buf)
{
	reads++;
	if (fseek(img, (long)lba * 512, SEEK_SET)) return -1;
	return fread(buf, 1, 512, img) != 512;
}

static int ext_nes(const char *n)
{
	size_t l = strlen(n);
	if (l > 4 && n[l - 4] == '.' && (n[l - 3] | 32) == 'n' && (n[l - 2] | 32) == 'e' && (n[l - 1] | 32) == 's')
		return 4;
	return 0;
}

int main(int argc, char **argv)
{
	char path[80];
	fat_entry_t d, e;
	fat_vol_t *v = 0;
	if (argc < 2 || !(img = fopen(argv[1], "rb"))) {
		fprintf(stderr, "usage: catalog_host card.img [DIR]\n");
		return 2;
	}
	snprintf(path, sizeof path, "\\SYS\\MACH65\\%s", argc > 2 ? argv[2] : "NES");
	if (fat_mount(FAT_SD) <= 0) { printf("no volume\n"); return 1; }
	for (int i = 0; i < 4 && !v; i++)
		if (fat_vols[i].type && fat_find(&fat_vols[i], path, &d) && (d.attr & FAT_ATTR_DIR))
			v = &fat_vols[i];
	if (!v) { printf("no directory\n"); return 1; }
	long r0 = reads;
	int n = cat_scan(v, d.cluster, ext_nes, 0);
	printf("found %d listed %d reads %ld\n", cat_found(), n, reads - r0);
	for (int i = 0; i < n; i++) {
		char name[FAT_LFN_MAX + 1];
		if (!cat_name(i, &e, name, sizeof name)) { printf("%d\tERROR\n", i); continue; }
		printf("%d\t%s\t%u\t%s\n", i, e.name, (unsigned)e.size, name);
	}
	printf("letters down");
	for (int i = 0; i < n; i = cat_letter(i, 1))
		printf(" %d", i);
	printf("\nletters up");
	for (int i = n - 1; i > 0; ) {
		int j = cat_letter(i, -1);
		printf(" %d", j);
		if (j == i) break;
		i = j;
	}
	printf("\n");
	return 0;
}
