/*
 * mach65 -- main memory as the loader sees it: bytes written in order
 * from the start of a region (0 the program ROM, 1 the pattern ROM).
 * mem_sdram.c or mem_ddr3.c is behind it, by the board's kind.
 * Sources: none but our own code.
 */
#ifndef M65_MEM_H
#define M65_MEM_H
#include <stdint.h>

/* once, at power-on: 0 if the memory is usable. `say` is given lines to show. */
int mem_init(void (*say)(const char *line));
/* after mem_init: a line about the memory for the menu to keep in view (at most 26 characters), or 0 */
const char *mem_note(void);
/* before loading: the memory is the loader's (the machine is off) */
void mem_open(void);
void mem_begin(int region);
void mem_byte(uint8_t b);
/* after the last byte of a region: 0 if what was written reads back (where that can be told) */
int mem_end(void);
/* while a game runs: nonzero once if the memory did not keep its time */
int mem_late(void);
/* the board's machine has 16 KB of pattern RAM, for mapper 13 (boards/nes/nes_sys.v: the DDR3 boards) */
extern const int mem_chr16;

#endif
