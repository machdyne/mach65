# Getting started on a board

How to put mach65 on a Machdyne board, prepare a card, and play. mach65
is **experimental**: it has run real games on a board, but only a few.
When something goes wrong, the tables at the end of this page say where
to look, and an issue with the game's name and what it did helps most.

## What you need

- **A board**: Lakritz (ECP5 25F, SDRAM), or Mozart with a Sechzig ML1
  (ECP5 45F, SDRAM) or ML2 (ECP5 45F, DDR3) ([boards.md](boards.md)).
- **A monitor** on the board's DVI connector. The picture is 640 x 480
  at the machine's own frame rate, a little off the standard on purpose
  ([timing.md](timing.md)); most monitors take it.
- **A microSD card**, FAT16 or FAT32, with or without a partition
  table.
- **A USB keyboard or game pad**, or both, in either of the board's USB
  host ports ([usb.md](usb.md)).
- **Your own game images.** No game is included, except Maus Run, our
  own ([roms.md](roms.md)).

## Bitstreams

Take them from a release on GitHub (**Releases**): every bitstream
below, with `mach65-card.zip`, the card's files to unzip onto the card
([releases.md](releases.md)). Or build them ([boards.md](boards.md) has
the tools):

```
make firmware
make -C boards nes   BOARD=lakritz       # build/lakritz/mach65-nes-c-lakritz.bit
make -C boards nes   BOARD=mozart_ml1    # build/mozart_ml1/mach65-nes-c-mozart_ml1.bit
make -C boards nes   BOARD=mozart_ml2    # build/mozart_ml2/mach65-nes-c-mozart_ml2.bit
make -C boards a2600 BOARD=lakritz       # build/lakritz/mach65-a2600-c-lakritz.bit
make -C boards a2600 BOARD=mozart_ml2
```

One bitstream is one machine: the NES or the Atari 2600.

**`c` or `b`** (`V=c`, the default, or `V=b`) is only how the display's
pixel clock is made; the machine is the same:

| | Pixel clock | NES frame rate | |
|---|---|---|---|
| **c** | two PLLs in a row | 60.0997 (a real NES: 60.0988) | the intended one: as fast as a NES, within 15 parts in a million |
| **b** | one PLL, as Zeitlos and Mach86 use | 60.1145 | about 1 second an hour fast; the fallback if a monitor does not take `c` |

Try `c` first. If the monitor shows nothing, or the picture is not
steady, try `b`.

## Loading a bitstream

Into the FPGA over JTAG (gone at the next power cycle):

```
openFPGALoader -c dirtyJtag   mach65-nes-c-mozart_ml2.bit   # Mozart: its RP2040 is the cable
openFPGALoader -c usb-blaster mach65-nes-c-lakritz.bit      # Lakritz: or -c dirtyJtag, by your cable
```

Or from the card through machboot, like any other system (with the
`mksys.py` tool in machboot's repository).

## The card

| Folder | What goes in it |
|---|---|
| `\SYS\MACH65\NES\` | NES images (`.nes`, iNES or NES 2.0) |
| `\SYS\MACH65\A2600\` | Atari 2600 images (`.a26` or `.bin`) |
| `\SYS\MACH65\SAVES\NES\` | made by mach65: battery saves |
| `\SYS\MACH65\PADS.CFG` | made by mach65: your pads' settings and the 2600's switches |

Images are listed by their long names, in alphabetical order (upper
and lower case alike), 28 characters of each name shown. Up to 1,280
images a folder are listed; if there are more, the counter at the
bottom says how many are on the card, and the ones past 1,280 in the
folder's own order are left out. Reading a long folder takes a few
seconds, more if many names begin the same way.

**mach65 writes to the card** (saves and pad settings). The writing is
built to survive a power cut at any moment, and has been tested hard in
simulation ([verification.md](verification.md)), but real cards have
seen little of it so far: keep a copy of anything on the card you
cannot lose.

`tools/mkfatimg.py` makes a card image with files already in place,
to write to a card with `dd`.

## The menu

1. A dark blue screen with "mach65 NES" (or "mach65 2600") at the top.
   On Mozart ML2 a second line shows the DDR3's training first:
   `DDR3 tune ... L0:C L1:C`.
2. "Reading the card...", then the list.
3. Up and Down choose; Left and Right go a page; A or Start runs the
   game; Select reads the card again (after changing it). To move
   faster:
   - **hold** a direction: it repeats, after 1.5 s five rows a step,
     after 3 s a page a step (Left and Right then five pages);
   - **B with Up or Down** (on a keyboard, Z): to the previous or next
     first letter;
   - on a keyboard, **Page Up, Page Down, Home, End**.
4. "Loading: n of m KB", about a second for 256 KB, then the game. If
   an image cannot be run, a message says why (for example the number
   of a mapper that is not supported).
5. Left alone for **15 seconds after power-on, the first image starts
   by itself** (the bottom line counts down; any key stops it), so a
   board whose keyboard is not recognised still shows a game.
6. The last row, **Controllers...**, sets up your pads ([usb.md](usb.md)).

While the menu waits, the board's LED blinks twice a second; while a
game runs it is steady.

## Controls

| | Keyboard | Pad (as made) |
|---|---|---|
| Directions | arrow keys | its direction pad, hat or stick |
| A, B (2600: fire) | X, Z | button 2; buttons 1, 3, 4 |
| Select, Start (2600: Game Select, Game Reset) | Tab or Shift, Enter | buttons 9 and 10, or the pad's last two |
| The console's reset button | F12 | |
| Back to the menu | Esc | Select and Start held for a second |

A pad can be mapped any other way on the Controllers screen; the
mapping is kept on the card for that model of pad ([usb.md](usb.md)).
A boot keyboard reports four keys at once: two directions and two
buttons. Keyboards are controller 1; the first pad found is controller
1, the second controller 2.

## Saves (NES)

A cartridge whose header says it has a battery keeps its 8 KB at 6000h
in `\SYS\MACH65\SAVES\NES\` as the image's short name with `.SAV`. It
is read when the game is loaded and written when the game has changed
it: once it has been quiet for a second, at most every five seconds,
and on the way back to the menu. **After saving in a game, wait a few
seconds or go to the menu before switching off.** If a save fails, the
menu says so when you come back to it.

The 2600 has no saves.

## The Atari 2600

Images go in `\SYS\MACH65\A2600\`. The cartridge board is told from
the image's size and, where sizes are shared, guessed from its bytes.
**If a game shows garbage, put its board in square brackets in its file
name**, for example `Gyruss [E0].a26`. The boards and their tags are
in [a2600.md](a2600.md). The colour and difficulty switches are on the
Controllers screen.

## A game built into the bitstream

Without a card or main memory, for trying a game directly:

```
make -C boards nes-game BOARD=lakritz ROM=/path/to/game.nes
```

The image goes into block RAM beside the machine, so it must be small:
about 90 KB on Lakritz, about 160 KB on Mozart ML2. Saves are not kept.

## When something goes wrong

| Seen | Likely cause |
|---|---|
| Black screen, LED blinking twice a second | The firmware runs, the monitor does not take the picture: try `b` |
| Black screen, LED dark | The I/O processor is not running: try the test bitstreams below |
| Menu, but the keys do nothing | The keyboard is not recognised: try another, or a pad; the test bitstreams show every button |
| A pad does nothing, or the Controllers screen says "Pad 1 none" | Look at the USB rows at the bottom of the Controllers screen ([usb.md](usb.md)): they say what the board made of each device |
| "No card. Put one in." with a card in | The card does not answer (it is tried again every second): try another card |
| "No FAT volume on the card.", "No \SYS\MACH65\NES on the card." | The card's format or folders |
| A game's picture is garbage, or it never starts and the LED blinks fast | The machine's processor stopped: an unsupported mapper detail, or main memory. Try the memory test cartridge below |
| A game starts and misbehaves later | Most likely the mapper ([nes.md](nes.md) lists what is and is not supported): please report the game |
| A 2600 game shows garbage | The board was guessed wrong: tag the file name |
| "Main memory was LATE" after Esc | Main memory did not keep up: please report the board and the game |
| "Main memory does not read back what was written." | The loader's copy in main memory is wrong: try the `b` bitstream, or a build with another `SEED`; please report it (seen once with the 2600's `c`) |

On Mozart ML2, the DDR3 lines at power-on:

| Seen | Means |
|---|---|
| `DDR3 tune ... L0:C L1:C` | Trained (`e` instead of `C`: at the edge of a window; usually fine) |
| The training's maps stay, "ddr3 training FAILED", "Main memory is not usable." | No working setting found: a photograph of the screen helps |
| "ddr3 ... init timeout" | The controller did not start; the number is its status |
| "Main memory does not read back what was written." | The loader's writes did not stick |

### Test bitstreams

`make -C boards nes-test BOARD=lakritz` (or `mozart_ml2`) builds the
NES with our test cartridge in block RAM: no card, no main memory.
They tell display, sound and USB problems apart from everything else.

![the test cartridge](test-cartridge.png)

- **FRAME** counts up, 60 a second; four balls bounce; **the band below
  the white line scrolls left one dot a frame**, perfectly evenly if
  every frame is shown once.
- The row of letters shows both controllers' buttons as you press them.
- About once a second a short note sounds.
- `a`, `b` and `c` differ only in the display: `a` gives every frame
  full length (not what a NES does), `b` and `c` as above. If `a` works
  and `b` does not, the monitor objects to the NES's short frame.
- On Lakritz, `m` runs the same cartridge from the SDRAM instead of
  block RAM, and `n` does the same with the SDRAM's answer taken at the
  other clock edge. If `m` fails and `n` works, use the NES bitstream
  `V=p`, which reads the SDRAM the same way, and please report it.

### The memory test cartridge

`make roms` builds `build/roms/mach65-memtest.nes`. Put it on the card
as `MEMTEST.NES` and run it: the screen shows `PASSES nnnn ERRORS 0000`
over a screen of letters. PASSES counts about four times a second.
Errors counting, wrong or flickering letters, or "Main memory was LATE"
after Esc mean main memory is not working as it should; please report
which.
