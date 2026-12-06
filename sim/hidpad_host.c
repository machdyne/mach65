/*
 * mach65 -- the firmware's reading of game pads' report descriptors
 * (shell/fw/hidpad.c), compiled for this computer and tried on
 * descriptors of the kinds pads have: axes with a hat and ten
 * buttons; a report with a number, signed axes and sixteen buttons;
 * a direction pad given as four buttons; a pad with eight buttons;
 * a mouse and a keyboard, which must be refused; a descriptor cut
 * off in the middle, which must not be read past its end.
 *
 * The descriptors are written here from the HID specification's
 * items, not taken from devices.
 * Sources: USB-HID (Device Class Definition for HID 1.11, 6.2.2, and
 * appendix B's boot descriptors; the usage tables).
 */
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include "hidpad.h"
#include "hw.h"
#include "hidpad_r7.inc"

static int bad;
static void want(const char *what, const hidpad_t *p, const uint8_t *r, int n, int expect)
{
	int got = hidpad_buttons(p, r, n);
	if (got != expect) { printf("  %s: %02x, not %02x\n", what, got, expect); bad = 1; }
}

int main(void)
{
	hidpad_t p;
	/* 1: X, Y 0..255; hat 0..7 in four bits; four bits of nothing; ten buttons; six of nothing */
	static const uint8_t d1[] = { 0x05,0x01, 0x09,0x04, 0xA1,0x01,
		0x15,0x00, 0x26,0xFF,0x00, 0x75,0x08, 0x95,0x02, 0x09,0x30, 0x09,0x31, 0x81,0x02,
		0x25,0x07, 0x75,0x04, 0x95,0x01, 0x09,0x39, 0x81,0x42, 0x75,0x04, 0x95,0x01, 0x81,0x01,
		0x05,0x09, 0x19,0x01, 0x29,0x0A, 0x15,0x00, 0x25,0x01, 0x75,0x01, 0x95,0x0A, 0x81,0x02,
		0x75,0x06, 0x95,0x01, 0x81,0x01, 0xC0 };
	if (!hidpad_parse(d1, sizeof d1, &p) || p.nbuttons != 10 || p.id != 0 || p.bits != 40 || p.x.off != 0 || p.y.off != 8 || p.hat.off != 16 || p.button[0] != 24 || p.button[9] != 33) { printf("descriptor 1 misread\n"); bad = 1; }
	else {
		want("1 nothing", &p, (const uint8_t[]){ 0x80, 0x80, 0x0f, 0, 0 }, 5, 0);
		want("1 left up", &p, (const uint8_t[]){ 0x00, 0x00, 0x0f, 0, 0 }, 5, PAD_LEFT | PAD_UP);
		want("1 right down", &p, (const uint8_t[]){ 0xff, 0xff, 0x0f, 0, 0 }, 5, PAD_RIGHT | PAD_DOWN);
		want("1 a little left", &p, (const uint8_t[]){ 0x50, 0x80, 0x0f, 0, 0 }, 5, 0);
		want("1 hat up right", &p, (const uint8_t[]){ 0x80, 0x80, 0x01, 0, 0 }, 5, PAD_UP | PAD_RIGHT);
		want("1 hat left", &p, (const uint8_t[]){ 0x80, 0x80, 0x06, 0, 0 }, 5, PAD_LEFT);
		want("1 button 2", &p, (const uint8_t[]){ 0x80, 0x80, 0x0f, 0x02, 0 }, 5, PAD_A);
		want("1 buttons 1, 3, 4", &p, (const uint8_t[]){ 0x80, 0x80, 0x0f, 0x0d, 0 }, 5, PAD_B);
		want("1 buttons 9, 10", &p, (const uint8_t[]){ 0x80, 0x80, 0x0f, 0x00, 0x03 }, 5, PAD_SELECT | PAD_START);
		want("1 stick left, hat right", &p, (const uint8_t[]){ 0x00, 0x80, 0x02, 0, 0 }, 5, 0);
		want("1 a short report", &p, (const uint8_t[]){ 0x80, 0x80 }, 2, PAD_UP);	/* the hat reads 0 where there is nothing: up. A report is never short on the wire */
	}
	/* the common cheap pads' description: five bytes given as X, X, X, X, Y (the first three
	   do not move, the fourth is the stick's X), a hat-sized field of usage 0, ten buttons,
	   ten bits of a vendor's, and an output report */
	static const uint8_t dc[] = { 0x05,0x01, 0x09,0x04, 0xA1,0x01, 0xA1,0x02,
		0x75,0x08, 0x95,0x05, 0x15,0x00, 0x26,0xFF,0x00, 0x35,0x00, 0x46,0xFF,0x00,
		0x09,0x30, 0x09,0x30, 0x09,0x30, 0x09,0x30, 0x09,0x31, 0x81,0x02,
		0x75,0x04, 0x95,0x01, 0x25,0x07, 0x46,0x3B,0x01, 0x65,0x14, 0x09,0x00, 0x81,0x42, 0x65,0x00,
		0x75,0x01, 0x95,0x0A, 0x25,0x01, 0x45,0x01, 0x05,0x09, 0x19,0x01, 0x29,0x0A, 0x81,0x02,
		0x06,0x00,0xFF, 0x75,0x01, 0x95,0x0A, 0x25,0x01, 0x45,0x01, 0x09,0x01, 0x81,0x02, 0xC0,
		0xA1,0x02, 0x75,0x08, 0x95,0x04, 0x46,0xFF,0x00, 0x26,0xFF,0x00, 0x09,0x02, 0x91,0x02, 0xC0, 0xC0 };
	if (!hidpad_parse(dc, sizeof dc, &p) || p.nbuttons != 10 || p.x.off != 24 || p.y.off != 32 || p.button[0] != 44) { printf("descriptor of the cheap pads misread (X at %d)\n", p.x.off); bad = 1; }
	else {
		want("cheap nothing", &p, (const uint8_t[]){ 0x01, 0x7f, 0x7f, 0x7f, 0x7f, 0x0f, 0, 0 }, 8, 0);
		want("cheap left", &p, (const uint8_t[]){ 0x01, 0x7f, 0x7f, 0x00, 0x7f, 0x0f, 0, 0 }, 8, PAD_LEFT);
		want("cheap down", &p, (const uint8_t[]){ 0x01, 0x7f, 0x7f, 0x7f, 0xff, 0x0f, 0, 0 }, 8, PAD_DOWN);
		want("cheap button 2", &p, (const uint8_t[]){ 0x01, 0x7f, 0x7f, 0x7f, 0x7f, 0x2f, 0, 0 }, 8, PAD_A);
		want("cheap buttons 9, 10", &p, (const uint8_t[]){ 0x01, 0x7f, 0x7f, 0x7f, 0x7f, 0x0f, 0x30, 0 }, 8, PAD_SELECT | PAD_START);
	}
	/* 2: report 3: sixteen buttons, then X and Y -127..127; before it report 1 of a vendor's page */
	static const uint8_t d2[] = { 0x05,0x01, 0x09,0x05, 0xA1,0x01,
		0x85,0x01, 0x06,0x00,0xFF, 0x09,0x01, 0x15,0x00, 0x26,0xFF,0x00, 0x75,0x08, 0x95,0x04, 0x81,0x02,
		0x85,0x03, 0x05,0x09, 0x19,0x01, 0x29,0x10, 0x15,0x00, 0x25,0x01, 0x75,0x01, 0x95,0x10, 0x81,0x02,
		0x05,0x01, 0x09,0x30, 0x09,0x31, 0x15,0x81, 0x25,0x7F, 0x75,0x08, 0x95,0x02, 0x81,0x02, 0xC0 };
	if (!hidpad_parse(d2, sizeof d2, &p) || p.id != 3 || p.nbuttons != 16 || p.x.off != 16 || p.x.min != -127) { printf("descriptor 2 misread (report %d, %d buttons)\n", p.id, p.nbuttons); bad = 1; }
	else {
		want("2 nothing", &p, (const uint8_t[]){ 3, 0, 0, 0, 0 }, 5, 0);
		want("2 left (-127), button 2", &p, (const uint8_t[]){ 3, 0x02, 0, 0x81, 0 }, 5, PAD_LEFT | PAD_A);
		want("2 down (+127), button 10", &p, (const uint8_t[]){ 3, 0, 0x02, 0, 0x7f }, 5, PAD_DOWN | PAD_START);
		want("2 the other report", &p, (const uint8_t[]){ 1, 0xff, 0xff, 0xff, 0xff }, 5, 0xff);
	}
	/* 3: four buttons, then the direction pad as four more of its own (90h to 93h: up, down, right, left) */
	static const uint8_t d3[] = { 0x05,0x01, 0x09,0x05, 0xA1,0x01, 0x15,0x00, 0x25,0x01, 0x75,0x01,
		0x05,0x09, 0x19,0x01, 0x29,0x04, 0x95,0x04, 0x81,0x02,
		0x05,0x01, 0x09,0x90, 0x09,0x91, 0x09,0x92, 0x09,0x93, 0x95,0x04, 0x81,0x02, 0xC0 };
	if (!hidpad_parse(d3, sizeof d3, &p) || p.nbuttons != 4) { printf("descriptor 3 misread\n"); bad = 1; }
	else {
		want("3 up, right", &p, (const uint8_t[]){ 0x50 }, 1, PAD_UP | PAD_RIGHT);
		want("3 down, left, button 2", &p, (const uint8_t[]){ 0xa2 }, 1, PAD_DOWN | PAD_LEFT | PAD_A);
		want("3 buttons 3, 4 (its last two)", &p, (const uint8_t[]){ 0x0c }, 1, PAD_SELECT | PAD_START);
		want("3 button 1", &p, (const uint8_t[]){ 0x01 }, 1, PAD_B);
	}
	/* 4: a boot mouse, and 5: a boot keyboard: not pads */
	static const uint8_t d4[] = { 0x05,0x01, 0x09,0x02, 0xA1,0x01, 0x09,0x01, 0xA1,0x00, 0x05,0x09, 0x19,0x01, 0x29,0x03, 0x15,0x00, 0x25,0x01,
		0x95,0x03, 0x75,0x01, 0x81,0x02, 0x95,0x01, 0x75,0x05, 0x81,0x01, 0x05,0x01, 0x09,0x30, 0x09,0x31, 0x15,0x81, 0x25,0x7F,
		0x75,0x08, 0x95,0x02, 0x81,0x06, 0xC0, 0xC0 };
	if (hidpad_parse(d4, sizeof d4, &p)) { printf("a mouse was taken for a pad\n"); bad = 1; }
	static const uint8_t d5[] = { 0x05,0x01, 0x09,0x06, 0xA1,0x01, 0x05,0x07, 0x19,0xE0, 0x29,0xE7, 0x15,0x00, 0x25,0x01, 0x75,0x01, 0x95,0x08, 0x81,0x02,
		0x95,0x01, 0x75,0x08, 0x81,0x01, 0x95,0x06, 0x75,0x08, 0x15,0x00, 0x25,0x65, 0x05,0x07, 0x19,0x00, 0x29,0x65, 0x81,0x00, 0xC0 };
	if (hidpad_parse(d5, sizeof d5, &p)) { printf("a keyboard was taken for a pad\n"); bad = 1; }
	/* 6: a mouse's collection first, then a pad's: the pad is found, the mouse's X is not */
	{
		uint8_t d6[sizeof d4 + sizeof d3];
		memcpy(d6, d4, sizeof d4); memcpy(d6 + sizeof d4, d3, sizeof d3);
		if (!hidpad_parse(d6, sizeof d6, &p) || p.x.size || p.nbuttons != 4) { printf("descriptor 6 misread\n"); bad = 1; }
	}
	/* every descriptor cut off at every length, in memory that ends there: nothing may be read past the end */
	{
		const uint8_t *ds[] = { d1, d2, d3, d4, d5 }; size_t ls[] = { sizeof d1, sizeof d2, sizeof d3, sizeof d4, sizeof d5 };
		for (int k = 0; k < 5; k++)
			for (size_t n = 0; n <= ls[k]; n++) {
				uint8_t *m = malloc(n ? n : 1);
				memcpy(m, ds[k], n);
				hidpad_parse(m, (int)n, &p);
				free(m);
			}
	}
	/* the default mapping against the original rule, written apart, on random reports of every pad above
	   (each byte random, or a stick at an edge or the middle, so that every input happens) */
	{
		const uint8_t *ds[] = { d1, d2, d3 }; size_t ls[] = { sizeof d1, sizeof d2, sizeof d3 };
		long n = 0, diff = 0;
		srand(1);
		for (int k = 0; k < 3; k++) {
			hidpad_parse(ds[k], (int)ls[k], &p);
			int len = (p.bits + 7) / 8 + (p.id ? 1 : 0);
			for (int t = 0; t < 200000; t++) {
				uint8_t r[8];
				for (int j = 0; j < len; j++) {
					int c = rand() % 4;
					r[j] = c == 0 ? 0x00 : c == 1 ? 0xff : c == 2 ? 0x80 : (uint8_t)rand();
				}
				if (p.id && rand() % 8) r[0] = p.id;
				int a = hidpad_buttons(&p, r, len), b = r7_buttons(&p, r, len);
				n++;
				if (a != b && diff++ < 5) printf("  pad %d, report %02x %02x %02x %02x %02x: %02x, rule %02x\n", k + 1, r[0], r[1], r[2], r[3], r[4], a, b);
			}
		}
		printf("hidpad: the default mapping and the original rule: %ld reports, %ld differ\n", n, diff);
		if (diff) bad = 1;
	}
	/* a mapping of one's own: button 5 is A, the hat's up is Start, the stick is ignored */
	{
		padmap_t m;
		hidpad_parse(d1, sizeof d1, &p);
		hidpad_default_map(&p, &m);
		m.in[0] = HIDIN_BUTTON(4); m.in[3] = HIDIN_HAT_UP;
		m.in[4] = m.in[5] = m.in[6] = m.in[7] = 0;
		uint32_t in = hidpad_inputs(&p, (const uint8_t[]){ 0x00, 0x00, 0x00, 0x12, 0 }, 5);	/* stick left up, hat up, buttons 2 and 5 */
		if (in != (HIDIN_X_LO | HIDIN_Y_LO | HIDIN_HAT_UP | HIDIN_BUTTON(1) | HIDIN_BUTTON(4))) { printf("  inputs %08x\n", in); bad = 1; }
		if (hidpad_apply(&m, in) != (PAD_A | PAD_START)) { printf("  a mapping of one's own: %02x\n", hidpad_apply(&m, in)); bad = 1; }
		if (strcmp(hidpad_input_name(9), "button 10") || strcmp(hidpad_input_name(26), "stick up")) { printf("  names\n"); bad = 1; }
	}
	printf(bad ? "hidpad: FAILED\n" : "hidpad: passed\n");
	return bad;
}
