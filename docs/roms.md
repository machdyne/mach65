# Our own ROMs and cartridges

Where a machine needs a copyrighted ROM we write our own, and the
test cartridges are ours too. No commercial ROM is shipped or fetched. The clean-room rule
holds for these as for the gateware ([cleanroom.md](cleanroom.md)).

Built with cc65 (a build tool: [third-party.md](third-party.md));
`make roms`.

## The mapper stress program

`roms/nes/mapstress/mapstress.s`: 8 KB of random writes and reads to a
cartridge's addresses, the picture on and interrupts allowed, for the
lockstep test only (`make check-maps`). `tools/nesmaps.py` copies it into
every 8 KB bank of an image for each mapper, with different patterns in
every 1 KB. For MMC5 it also writes and reads its registers at 5100h-5207h
and ExRAM, and answers the line interrupt (reading 5204h).

## Maus Run

`roms/nes/mausrun/`: a real game, to put on the card. Zeitlos's
Mausrun -- a mouse, eight levels of cheese, cats that only get dizzy --
on the NES, with Zeitlos's art and levels (a fork, copied at commit
b62a74b) and its physics number for number. An MMC1 cartridge: 64 KB
of program, 8 KB of picture RAM, 8 KB of battery-backed RAM for the
level in play and the saved progress. Written in C (cc65) with the
start-up, the NMI and three busy routines in assembly, and commented
to be read: its [README](../roms/nes/mausrun/README.md) is a tour of
how an NES game is put together. `build/roms/mausrun.nes`;
`make check-mausrun` plays it by script on the model (the status
line's split, saving, game over, every level) and runs it on the
gateware in lockstep with the model for 900 frames.

## The NES test cartridge

`roms/nes/test/test.s`, patterns by `tools/mkchr.py`; 16 KB of
program, 8 KB of patterns, no mapper. `build/roms/mach65-test.nes`
runs on anything that runs NES cartridge images.

| It shows | Which exercises |
|---|---|
| A title and a frame counter in hexadecimal, counting every frame | NMI at the frame's end; the address and data ports |
| Twelve colours in blocks | The four background palettes, the attribute table |
| Four balls bouncing, a dot a frame | Sprite memory, sprite DMA, four sprite palettes |
| A band that scrolls sideways a dot a frame, below a dividing line | Sprite 0's hit, the scroll port in mid-frame, both name tables |
| Both controllers' buttons, a letter each | The controller ports |
| A note a second on a pulse channel (C, E, A, A an octave down, in turn), and between them the same note an octave lower on the triangle | The frame counter's clocks, envelope, length and linear counters, the mixer |

The band is the display test: if the monitor is shown every frame
once, it moves evenly; a repeated or dropped frame is a jerk you can
see. The cartridge keeps the picture on in every frame, so every
other frame is the short one.

It is the simulation's cartridge (`make check-nes`, `check-sys`,
`check-gate`) and, in block RAM, the test bitstreams'
([getting-started.md](getting-started.md)).

The font is Daniel Hepper's public-domain 8 x 8 font, by way of
Zeitlos and Mach86 (`roms/common/font8x8.mem`); every other tile is
drawn by rule in `tools/mkchr.py`.

## The Atari 2600's

`roms/a2600/test/test.s` (`build/roms/mach65-a2600-test.a26`, 4 KB):
the test cartridge [a2600.md](a2600.md) describes. `roms/a2600/stress/stress.s`: a program that does random
things to every part of the machine, built as 2K and 4K and made into
one image for each banked board by `tools/a26stress.py`; for the
comparison with the model only (`make check-a2600`), as there is
nothing to see.

## The save test cartridge

`roms/nes/savetest/save.s`: a cartridge without a mapper whose header
says it has a battery. At each start it reads the byte at 6000h, adds
one, writes it back with its complement beside it, shows "STARTS nn",
and then does nothing. Started twice from a card that keeps saves it
shows 01 and then 02. `make check-save` uses it; on a board it tries
saving on a real card (`build/roms/mach65-savetest.nes`).

## The memory test cartridge

`roms/nes/memtest/` (`build/roms/mach65-memtest.nes`): for testing a
board's main memory ([getting-started.md](getting-started.md)). No mapper, 16 KB of program of which
8 KB are a table of numbers.

The processor adds the 8192 numbers up, hopping through the table in
steps of 1573 bytes, so that the instructions it fetches and the
numbers it reads are never in the same place of the memory twice
running; the sum is known when the cartridge is built. A pass takes a
quarter of a second. The screen's second line counts, in hexadecimal:

```
PASSES 0123  ERRORS 0000
```

Below it the screen is full of letters, each different from the one
before it, so that every tile is another piece of the pattern ROM; 64
sprites stand in eight rows of eight; every few seconds the picture
moves a dot to the left, eight times, and jumps back. A wrong pattern
byte is a wrong, flickering or torn letter.

It runs anywhere (from SDRAM and block RAM it is a dull program that
never finds anything).
