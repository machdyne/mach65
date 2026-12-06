/*
 * mach65 -- the menu's list of images (catalog.h).
 *
 * The I/O processor has too little memory to keep a thousand names, so
 * only a key is kept for each image (the first KEY characters of its
 * name, in capitals) and where its entries are in the directory; a
 * name is read from the card again when it is shown or loaded.
 *
 * Sorting: by the keys, with heapsort (no recursion, no memory of its
 * own). Names that agree in all KEY characters are sorted again by
 * their next KEY characters, read from the card for just those names,
 * and so on; only names that share a long beginning cost card reads.
 * Names equal all through (in capitals) keep their directory order.
 *
 * Sources: none but our own code.
 */
#include "catalog.h"
#include "lib.h"

#define KEY 10
typedef struct {
	uint16_t at;		/* fat_entry_first: the image's first directory entry */
	char key[KEY];		/* KEY characters of its name, from the offset being sorted on */
} img_t;

static img_t imgs[CAT_MAX];
static int nlisted, nfound;
static fat_dir_t dir;			/* the images' directory, kept open */
static int (*ext_of)(const char *);

int cat_count(void) { return nlisted; }
int cat_found(void) { return nfound; }

static int up(char c) { return c >= 'a' && c <= 'z' ? c - 32 : c; }

/* the entry at directory entry `at`, and its name without extension */
static int name_at(int at, fat_entry_t *e, char *name, size_t room)
{
	const char *from;
	size_t l;
	fat_dir_seek(&dir, (uint32_t)at);
	if (!fat_dir_next(&dir, e)) {
		name[0] = 0;
		return 0;
	}
	from = fat_lfn[0] ? fat_lfn : e->name;
	l = strlen(from);
	l -= (size_t)ext_of(from);
	if (l > room - 1)
		l = room - 1;
	memcpy(name, from, l);
	name[l] = 0;
	return 1;
}

int cat_name(int i, fat_entry_t *e, char *name, size_t room)
{
	if (i < 0 || i >= nlisted) {
		name[0] = 0;
		return 0;
	}
	return name_at(imgs[i].at, e, name, room);
}

/* KEY characters of a name from `off` on, in capitals, 0 after its end */
static void make_key(char *key, const char *name, size_t off)
{
	size_t l = strlen(name);
	for (int i = 0; i < KEY; i++)
		key[i] = off + i < l ? (char)up(name[off + i]) : 0;
}
static void key_at(img_t *m, size_t off)
{
	fat_entry_t e;
	char name[FAT_LFN_MAX + 1];
	name_at(m->at, &e, name, sizeof name);
	make_key(m->key, name, off);
}

static int by_at;		/* sorting by directory position alone (to read names in the card's order) */
static int img_lt(const img_t *a, const img_t *b)
{
	int c = by_at ? 0 : memcmp(a->key, b->key, KEY);
	return c < 0 || (c == 0 && a->at < b->at);
}
static void sift(img_t *v, int i, int n)
{
	for (;;) {
		int c = 2 * i + 1;
		img_t t;
		if (c >= n)
			return;
		if (c + 1 < n && img_lt(&v[c], &v[c + 1]))
			c++;
		if (!img_lt(&v[i], &v[c]))
			return;
		t = v[i]; v[i] = v[c]; v[c] = t;
		i = c;
	}
}
static void heapsort(img_t *v, int n)
{
	for (int i = n / 2 - 1; i >= 0; i--)
		sift(v, i, n);
	for (int i = n - 1; i > 0; i--) {
		img_t t = v[0]; v[0] = v[i]; v[i] = t;
		sift(v, 0, i);
	}
}

/* v[0..n), whose names agree before `off` and whose keys hold their
   characters from `off`: sorted, and their keys as they were */
static void sort_from(img_t *v, int n, size_t off)
{
	heapsort(v, n);
	for (int i = 0; i < n;) {
		int j = i + 1;
		while (j < n && !memcmp(v[i].key, v[j].key, KEY))
			j++;
		/* a run of equal keys, of names that go on past them: by what follows */
		if (j - i > 1 && v[i].key[KEY - 1] && off + KEY < FAT_LFN_MAX) {
			char same[KEY];
			memcpy(same, v[i].key, KEY);
			by_at = 1;		/* their names read in directory order: the sector cache serves most */
			heapsort(v + i, j - i);
			by_at = 0;
			for (int k = i; k < j; k++)
				key_at(&v[k], off + KEY);
			sort_from(v + i, j - i, off + KEY);
			for (int k = i; k < j; k++)
				memcpy(v[k].key, same, KEY);	/* as they were (the caller's runs are read from them) */
		}
		i = j;
	}
}

int cat_scan(fat_vol_t *v, uint32_t cluster, int (*ext)(const char *name), void (*idle)(void))
{
	fat_entry_t e;
	ext_of = ext;
	nlisted = nfound = 0;
	fat_dir_open(v, cluster, &dir);
	while (fat_dir_next(&dir, &e)) {
		char name[FAT_LFN_MAX + 1];
		const char *from = fat_lfn[0] ? fat_lfn : e.name;
		size_t l;
		if ((e.attr & FAT_ATTR_DIR) || !ext(e.name))
			continue;
		nfound++;
		if (nlisted == CAT_MAX || fat_entry_first > 0xffff)
			continue;	/* counted, not listed */
		l = strlen(from) - (size_t)ext(from);
		memcpy(name, from, l);
		name[l] = 0;
		imgs[nlisted].at = (uint16_t)fat_entry_first;
		make_key(imgs[nlisted].key, name, 0);
		nlisted++;
		if (idle && (nlisted & 63) == 0)
			idle();
	}
	if (nlisted > 1)
		sort_from(imgs, nlisted, 0);
	return nlisted;
}

int cat_letter(int i, int dir_)
{
	char c;
	if (i < 0 || i >= nlisted)
		return i;
	c = imgs[i].key[0];
	if (dir_ > 0) {
		while (i < nlisted && imgs[i].key[0] == c)
			i++;
		return i;
	}
	{
		int j = i;
		while (j > 0 && imgs[j - 1].key[0] == c)	/* to the first of this letter */
			j--;
		if (j == i && j > 0) {				/* already there: the letter before */
			c = imgs[j - 1].key[0];
			while (j > 0 && imgs[j - 1].key[0] == c)
				j--;
		}
		return j;
	}
}
