/*
 * mach65 -- the menu's list of images: one directory's images, sorted
 * by name, as long as the I/O processor's memory allows.
 * Sources: none but our own code.
 */
#ifndef M65_CATALOG_H
#define M65_CATALOG_H
#include <stddef.h>
#include "fat.h"

#ifndef CAT_MAX
#define CAT_MAX 1280		/* images listed; 12 bytes each */
#endif

/* Read the directory at `cluster` of `v` and sort what `ext` takes (it
   gives the length of an image's extension, with its dot, or 0 for a
   file that is not one). `idle` is called now and then on a long
   directory. The number listed: at most CAT_MAX. */
int cat_scan(fat_vol_t *v, uint32_t cluster, int (*ext)(const char *name), void (*idle)(void));
int cat_count(void);		/* listed */
int cat_found(void);		/* in the directory: more than listed if they did not all fit */
/* image i (in sorted order): its entry, and the name it is shown by
   (its long name if it has one, without the extension, cut to fit
   `room`). 0 if the card did not answer. */
int cat_name(int i, fat_entry_t *e, char *name, size_t room);
/* the first image after (dir 1) or before (-1) i whose name starts with
   another letter; cat_count() past the last */
int cat_letter(int i, int dir);

#endif
