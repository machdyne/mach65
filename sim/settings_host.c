/*
 * mach65 -- the pads' settings (shell/fw/settings.c), compiled for this
 * computer: a mapping kept, found, changed and forgotten; the file's
 * bytes as settings.h gives them; a full list losing its oldest; files
 * that are not ours, or cut short, read as none; records of the other
 * machine left alone.
 * Sources: none but our own code.
 */
#include <stdio.h>
#include <string.h>
#include "settings.h"
#include "hw.h"

static int bad;
#define WANT(c, ...) do { if (!(c)) { printf("  " __VA_ARGS__); printf("\n"); bad = 1; } } while (0)

int main(void)
{
	uint8_t f[SET_FILE_SIZE], g[SET_FILE_SIZE];
	padmap_t m, r;
	for (int b = 0; b < 8; b++) m.in[b] = HIDIN_BUTTON(b) | HIDIN_HAT_UP;
	settings_decode((const uint8_t *)"nothing", 7);
	WANT(settings_count() == 0, "a file that is not ours gave records");
	WANT(!settings_find(0x1235, 2, &r), "found in nothing");
	settings_put(0x1235, 0x0002, &m);
	WANT(settings_find(0x1235, 2, &r) && !memcmp(&r, &m, sizeof m), "kept, not found");
	settings_encode(f);
	WANT(!memcmp(f, "M65PADS1", 8) && f[8] == 1, "the file's head");
	WANT(f[12] == 0x35 && f[13] == 0x12 && f[14] == 2 && f[15] == 0 && f[16] == SET_MACHINE, "the record's head");
	WANT(f[20] == 0x01 && f[21] == 0 && f[22] == 0x01 && f[23] == 0, "the first button's inputs: %02x %02x %02x %02x", f[20], f[21], f[22], f[23]);
	for (int i = 12 + SET_REC_SIZE; i < SET_FILE_SIZE; i++) WANT(!f[i], "byte %d after the records is %02x", i, f[i]);
	/* read back */
	WANT(settings_decode(f, SET_FILE_SIZE) && settings_count() == 1 && settings_find(0x1235, 2, &r) && !memcmp(&r, &m, sizeof m), "read back");
	/* another machine's record of the same pad, in the file: left alone, not found */
	f[8] = 2; memcpy(f + 12 + SET_REC_SIZE, f + 12, SET_REC_SIZE); f[12 + SET_REC_SIZE + 4] = SET_MACHINE == 1 ? 2 : 1;
	f[12 + SET_REC_SIZE + 8] = 0x77;
	WANT(settings_decode(f, SET_FILE_SIZE) && settings_count() == 2, "two records");
	m.in[0] = HIDIN_BUTTON(9);
	settings_put(0x1235, 2, &m);		/* changed: still two, ours first */
	settings_encode(g);
	WANT(g[8] == 2 && g[16] == SET_MACHINE && g[20] == 0x00 && g[21] == 0x02, "changed: %d records, first's machine %d, %02x %02x", g[8], g[16], g[20], g[21]);
	WANT(g[12 + SET_REC_SIZE + 4] != SET_MACHINE && g[12 + SET_REC_SIZE + 8] == 0x77, "the other machine's record changed");
	settings_put(0x1235, 2, 0);		/* forgotten: the other machine's stays */
	WANT(settings_count() == 1 && !settings_find(0x1235, 2, &r), "forgotten");
	/* a full list: the oldest goes */
	settings_decode((const uint8_t *)"", 0);
	for (int i = 0; i < SET_MAX + 3; i++) settings_put((uint16_t)(0x100 + i), 1, &m);
	WANT(settings_count() == SET_MAX, "%d records", settings_count());
	WANT(!settings_find(0x100, 1, &r) && !settings_find(0x102, 1, &r) && settings_find(0x103, 1, &r) && settings_find(0x100 + SET_MAX + 2, 1, &r), "the oldest did not go");
	settings_encode(f);
	WANT(f[12] == ((0x100 + SET_MAX + 2) & 0xff) && 12 + SET_MAX * SET_REC_SIZE <= SET_FILE_SIZE, "the newest is not first, or the file is too small");
	/* the machine's own settings: a record 0000:0000; all at the default: none */
	settings_decode((const uint8_t *)"", 0);
	WANT(settings_console() == 0, "console settings in nothing");
	settings_put(0x1235, 2, &m);
	settings_set_console(5);
	WANT(settings_console() == 5 && settings_count() == 2, "console settings not kept");
	settings_encode(g);
	WANT(g[12] == 0 && g[13] == 0 && g[14] == 0 && g[15] == 0 && g[16] == SET_MACHINE && g[20] == 5, "the console record's bytes");
	settings_set_console(0);
	WANT(settings_console() == 0 && settings_count() == 1, "console settings at the default leave a record");
	/* cut short, or claiming too many: none */
	WANT(!settings_decode(f, 12 + 5 * SET_REC_SIZE) && settings_count() == 0, "a file cut short was read");
	f[8] = SET_MAX + 1;
	WANT(!settings_decode(f, SET_FILE_SIZE), "too many records were read");
	printf(bad ? "settings: FAILED\n" : "settings: passed\n");
	return bad;
}
