# Maus Run for the NES

A mouse runs through eight levels for the cheese. Cats walk their
beats, frogs hop, owls fly to and fro; jump on one and it only gets
dizzy, naps, and gets up again. Each level has a hidden star.

This is Mausrun, the game from Zeitlos (`sw/apps/mausrun`), on the NES:
the same art, the same eight levels, the same physics number for
number. It is a fork: the art and the levels were copied from Zeitlos
at commit b62a74b into `data/`, and can go their own way here.

It is also meant to be read. Every file says what it does and why,
and this page is a tour of how an NES game is put together, in the
order you would need it to make your own.

## Playing

`build/roms/mausrun.nes` (from mach65's `make roms`) is an ordinary
cartridge image: a mach65 plays it from the card's NES folder, and so
does any NES emulator. The progress is saved in the cartridge's
battery-backed RAM (on a mach65: in `/sys/mach65` on the card).

| Pad | |
|---|---|
| Left, Right | run |
| A or B | jump; in water, swim; with the feather, jump again in the air |
| Start | pause |
| Up, Down, A, Left, Right | the title's menu: PLAY, CONTINUE, SKILL |

The status line: cheese taken and in the level, hearts, the star if
found, the powers running (**F**eather, **M**agnet, **B**ell,
**S**neakers, and **O** for the bubble), the score. Each level gives up
to three stars: for finishing it, for every cheese in it, and for its
hidden star.

## Building

```
make            # build/mausrun.nes
```

Needs cc65 (`cc65`, `ca65`, `ld65`: Ubuntu and Debian's `cc65` package)
and Python 3, and two files from mach65: the font
(`roms/common/font8x8.mem`) and the NES's colours
(`build/nes_palette.hex`, from `make build/nes_palette.hex` at the
top). In mach65, `make roms` builds it, and `make check-mausrun` plays
it by script on the NES model and then on the NES gateware.

## The files

| File | What is in it |
|---|---|
| `data/tiles.zsp`, `data/sprites.zsp` | The art, drawn as text: 16 x 16 tiles and sprites |
| `data/levels/01.txt` ... `08.txt` | The levels, drawn as text |
| `tools/mrconv.py` | Turns those into what the NES wants: patterns, tables, packed levels |
| `mausrun.cfg` | How the linker lays out the cartridge |
| `src/crt0.s` | Power-on, the NMI (every frame), the pad: assembly |
| `src/nes.h` | The hardware's registers, and what `crt0.s` offers C |
| `src/game.h` | What the parts of the game share; how this C is written |
| `src/main.c` | The screens, and the main loop |
| `src/world.c` | The level: its map in cartridge RAM, drawing it, scrolling |
| `src/mouse.c` | How things move, and the mouse |
| `src/foes.c` | Cats, frogs, owls; presents from ? boxes; biscuits; planks |
| `src/sprites.c`, `src/oam.s` | Putting everything into the sprite table |
| `src/status.c` | The status line and the sprite-0 split; text |
| `src/column.s` | A new map column for the screen, fast |
| `src/sound.c` | The sound effects |
| `src/save.c` | The progress, kept on the cartridge |

## A tour

### 1. The cartridge

An NES cartridge is two memories on two buses: program ROM (PRG) that
the 6502 runs, and picture memory (CHR) the picture chip (the PPU)
draws from. Ours is an MMC1 board: 64 KB of PRG in four 16 KB banks,
8 KB of picture *RAM* (we fill it at power-on, so the pictures live in
the PRG), and 8 KB of RAM at $6000 with a battery.

The file is an iNES image: 16 bytes of header saying all that, then
the PRG. `src/crt0.s` writes the header; `mausrun.cfg` tells the
linker (ld65) where each part of the program goes: which bank, at
which address. The CPU sees 32 KB of PRG at once: $C000-$FFFF is
always bank 3, $8000-$BFFF the bank the game chose. The code that
switches banks lives in bank 3, so that it does not switch itself out
from under its own feet.

### 2. Power-on

`reset` in `crt0.s`: interrupts off, the stack, wait two frames for
the PPU to wake up, clear the RAM, set up the MMC1 (five one-bit
writes per register), copy the 8 KB of patterns into the picture RAM,
set up C's stack and variables, and call `main()`.

### 3. The frame

The PPU draws the picture by itself, 60 times a second, from memory
the CPU may only touch while it is not drawing: in vertical blank,
about 2270 CPU cycles a frame. At the start of each, the PPU
interrupts the CPU (the NMI). So the game never writes to the PPU
while playing; it prepares, during the frame:

- the sprite table, 256 bytes at $0200, and
- a list of writes to the PPU's memory (`vbuf`: address, count, bytes)

and calls `frame_done()`, which waits for the NMI to copy both in
(`crt0.s`). The main loop in `main.c`, `play_level()`, is exactly
that: read the pad, move everything, build the table and the list,
`frame_done()`.

Screens that change everything at once (a new level, a text screen)
turn the picture off instead (`ppu_off()`), write directly, and turn
it on again (`ppu_on()`).

### 4. Pictures

Everything is made of patterns: 8 x 8 pixels, two bits a pixel. The
background is a grid of them (a nametable, 32 x 30), coloured by one
of four palettes of four colours; sprites are patterns placed
anywhere, with a palette of their own.

Mausrun's tiles are 16 x 16 in four colours a theme: sky, dark, green
and cream. That fits the NES well: a tile is four patterns ("a
metatile"), and one palette holds a level. `tools/mrconv.py` colours
each tile the way Zeitlos's mausrun does, cuts it into four patterns,
keeps each different pattern once (100 for 29 tiles), and writes the
tables `mt_tl`, `mt_tr`, `mt_bl`, `mt_br`: tile number to pattern
number, for each quarter. Sprites are 16 x 16 too, as four hardware
sprites of 8 x 8; their pixels are body (colour 1) or outline (2), so a
cat and a mouse use the same kind of art in different palettes.

The NES has 64 fixed colours, not RGB: `mrconv.py` picks, for each of
Mausrun's colours, the nearest in how it looks (CIE Lab distance; plain
RGB distance turns greens into greys).

### 5. Scrolling

A level is up to 160 x 15 tiles: 2560 pixels. The screen is 256. The
NES has two nametables side by side (with the MMC1 set to "vertical
mirroring"), 512 pixels in all, and a scroll register that says where
the picture starts. As the camera moves right, `world.c` writes the
next map column into the part of the 512 pixels just out of sight --
one column a frame at most, 56 patterns through `vbuf` -- and the
nametables wrap round: column c always goes to column c mod 32.

The level's map lives in the cartridge RAM at $6000 (the NES itself has
2 KB): unpacked from the ROM when the level starts, changed as it is
played (a cheese taken is a cell set to empty, and that cell redrawn).
It is stored column by column, 16 bytes a column, so the cell under
pixel (x, y) is `MAP[(x & 0xFFF0) | (y >> 4)]`: no multiplying.

### 6. The status line

The top 16 pixels must not scroll; the NES has one scroll for the whole
picture. So the NMI shows the top unscrolled, then waits for the PPU
to get to line 15 and changes the scroll. How does it know? Sprite 0:
when the PPU draws one of sprite 0's pixels over a background pixel
that is not see-through, it raises a flag. Sprite 0 sits behind the
status line's cheese icon, whose bottom row is solid; the flag goes up
on line 15, and the scroll changes from line 16 on. (`status.c` and
`crt0.s` say more.) Waiting costs about 1800 cycles a frame.

The status line also uses a second background palette, so its text
can be cream at night: the attribute table gives each 16 x 16 quarter
of the screen its palette.

### 7. Sprites

The PPU shows at most eight sprites on a line. A mouse and three cats
in a row are eight already. `sprites.c` fills the table from a
different place each frame, so when there are too many, a different
one goes missing each frame and they flicker, instead of one
vanishing.

### 8. Movement

Positions and speeds are in 1/16 pixel, as in Mausrun: gravity 6, a
run of 32, a jump of -96 give 32 frames in the air, four tiles across
and three up, and the levels are built to that. Everything that falls
moves with `move_actor()` (`mouse.c`): across, then down, one axis at a
time so that it slides along walls, looking at the map only at the
edge it moves towards.

### 9. Speed

A frame is 29780 CPU cycles; the NMI takes about 4100 of them. C on a
6502 is slow unless written for it, and `game.h` says how this C is:
small types, globals instead of arguments in the busy paths, arrays of
fields instead of arrays of structs. Three routines are in assembly
because they run all the time: putting sprites in the table (`oam.s`),
filling a map column (`column.s`), hiding unused sprites (`crt0.s`).

When a frame's work takes too long, the game misses a frame and slows
down for a moment, as NES games do. mach65's NES model can measure it:

```
nesrun mausrun.nes 2400 -s script.txt -W lo-hi:nlo-nhi   # each frame's work, in cycles
nesrun mausrun.nes 2400 -s script.txt -P profile.txt     # cycles at each address
```

with the addresses from `build/mausrun.lbl` (the linker's labels). The
script plays the pad (`sim/nesrun.c` says how). Most frames take 9 000
to 18 000 cycles; a few, in the busiest places, run over.

### 10. Sound and saving

`sound.c` plays effects on the first pulse channel and the noise
channel: each is a list of steps, a few register values and a number
of frames. `save.c` keeps the progress in the last 256 bytes of the
cartridge RAM, with a word to mark it and a sum to notice damage.

## Making your own

- **A level**: edit `data/levels/NN.txt` and `make`. The header lines
  are `name`, `theme` (meadow, garden, kitchen, roofs) and `time` (day
  or night); `map` is followed by 15 rows. `.` sky, `#` ground, `=`
  grass, `B` box, `?` ? box, `-` shelf (stand on it from above), `S`
  spring, `K` biscuit, `^` thorns, `~` water, `P` a plank's track,
  `H` mouse hole, `G` the cheese wheel, `c` cheese, `*` the star,
  `w` `b` `m` `l` `k` `h` feather, bubble, magnet, bell, sneakers,
  heart; `M` where the mouse starts, `C` `Z` `F` `O` cat, sleeping
  cat, frog, owl. Keep jumps within three tiles across and two up.
- **Art**: edit the `.zsp` sheets (one character a pixel). A new tile
  goes at the end of `tiles.zsp`, and needs a colouring in
  `mrconv.py`'s `BANDS`.
- **A new game**: keep `crt0.s`, `nes.h`, `mausrun.cfg`, `oam.s` and the
  `frame_done()` loop, and replace the rest.

## How it differs from Zeitlos's Mausrun

- No music yet, no weather, no moon or stars at night, no birds or
  clouds; the level with the day-to-night cycle is played by day.
- Foes off the screen wait where they are until the camera comes near.
- A cat that walks into a wall turns round whichever way it was going.
- The thorns are tested at the mouse's bottom corners rather than one
  pixel inside them.

## Sources

Zeitlos's mausrun (ours: the game, its art and its levels) and the
NESdev wiki's descriptions of the NES; each file names the parts it
used, by the short names in mach65's `docs/cleanroom.md`. License: the
Lone Dynamics Open License, as the rest of mach65.
