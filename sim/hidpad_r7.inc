/*
 * mach65 -- the original button rule for game pads, as shell/fw/hidpad.c
 * had it before pads could be set up (hidpad_buttons, with its helpers),
 * kept as the reference the default mapping is compared with
 * (sim/hidpad_host.c).
 * Sources: as shell/fw/hidpad.c.
 */
static uint32_t r7_field(const uint8_t *r, int n, uint16_t off, int size)
{
	uint32_t v = 0;
	for (int k = 0; k < size; k++) {
		int bit = off + k;
		if ((bit >> 3) < n && (r[bit >> 3] >> (bit & 7)) & 1)
			v |= 1u << k;
	}
	return v;
}

/* -1, 0, 1: an axis in its lowest quarter, its middle, its highest */
static int r7_axis(const hidfield_t *f, const uint8_t *r, int n)
{
	int32_t v, span;
	uint32_t raw;
	if (!f->size)
		return 0;
	raw = r7_field(r, n, f->off, f->size);
	if (f->min < 0 && f->size < 32 && (raw >> (f->size - 1)))
		raw |= ~0u << f->size;		/* a signed field */
	v = (int32_t)raw;
	span = f->max - f->min;
	if (span <= 0)
		return 0;
	if (v - f->min < (span + 1) / 4) return -1;
	if (f->max - v < (span + 1) / 4) return 1;
	return 0;
}

static uint8_t r7_buttons(const hidpad_t *p, const uint8_t *r, int n)
{
	uint8_t out = 0;
	uint32_t b = 0;
	int sel, sta, a;
	if (p->id) {
		if (n < 1 || r[0] != p->id)
			return 0xff;		/* another report: no news (never a real answer: all eight at once) */
		r++; n--;
	}
	for (int k = 0; k < HIDPAD_BUTTONS; k++)
		if (p->button[k] != 0xffff && r7_field(r, n, p->button[k], 1))
			b |= 1u << k;
	if (p->nbuttons >= 10) { sel = 8; sta = 9; }
	else { sel = p->nbuttons - 2; sta = p->nbuttons - 1; }
	if (sel >= 0 && (b >> sel) & 1) out |= PAD_SELECT;
	if (sta >= 0 && (b >> sta) & 1) out |= PAD_START;
	if (sel >= 0) b &= ~(1u << sel);
	if (sta >= 0) b &= ~(1u << sta);
	if (b & 0x2) out |= PAD_A;
	if (b & 0xd) out |= PAD_B;

	a = r7_axis(&p->x, r, n);
	if (a < 0) out |= PAD_LEFT;
	if (a > 0) out |= PAD_RIGHT;
	a = r7_axis(&p->y, r, n);
	if (a < 0) out |= PAD_UP;
	if (a > 0) out |= PAD_DOWN;
	if (p->hat.size) {
		/* eight directions clockwise from up, counted from the logical minimum; anything else is the middle */
		int32_t h = (int32_t)r7_field(r, n, p->hat.off, p->hat.size) - p->hat.min;
		static const uint8_t dir[8] = {
			PAD_UP, PAD_UP | PAD_RIGHT, PAD_RIGHT, PAD_RIGHT | PAD_DOWN,
			PAD_DOWN, PAD_DOWN | PAD_LEFT, PAD_LEFT, PAD_LEFT | PAD_UP };
		if (h >= 0 && h < 8)
			out |= dir[h];
	}
	if (p->dpad[0].size && r7_field(r, n, p->dpad[0].off, 1)) out |= PAD_UP;
	if (p->dpad[1].size && r7_field(r, n, p->dpad[1].off, 1)) out |= PAD_DOWN;
	if (p->dpad[2].size && r7_field(r, n, p->dpad[2].off, 1)) out |= PAD_RIGHT;
	if (p->dpad[3].size && r7_field(r, n, p->dpad[3].off, 1)) out |= PAD_LEFT;
	/* never both ways at once: a real pad cannot, and games misbehave */
	if ((out & (PAD_UP | PAD_DOWN)) == (PAD_UP | PAD_DOWN)) out &= ~(PAD_UP | PAD_DOWN);
	if ((out & (PAD_LEFT | PAD_RIGHT)) == (PAD_LEFT | PAD_RIGHT)) out &= ~(PAD_LEFT | PAD_RIGHT);
	return out;
}
