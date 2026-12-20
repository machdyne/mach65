# The SNES (under way)

The machine is `rtl/snes/snes.v` with its picture unit
`rtl/snes/snes_ppu.v` and its sound unit `rtl/apu/`, on the 16-bit
core ([m816.md](m816.md)); the model it is tested against is
`model/snes.c`, `model/snes_ppu.c`, `model/snes_apu.c` and
`model/snes_dsp.c`. It loads images from the card, from a menu, keeps
their saves on the card and makes sound, but its picture unit has only
part of its modes (below): games may start and show something, and
many will look wrong. The gateware does what the
model does, clock for clock, on everything our test cartridge runs.

The first board is Mozart with the ML1 module (an ECP5-45F with 32 MB
of SDRAM). Mozart ML2's DDR3 answers too slowly for the processor
today; it needs a faster path first.

## Playing an image

`make -C boards snes BOARD=mozart_ml1` builds
`mach65-snes-a-mozart_ml1.bit`. Put the images (`.sfc` or `.smc`,
with or without a copier's 512-byte header) in `\SYS\MACH65\SNES` on
the card. The menu works as the NES's does
([getting-started.md](getting-started.md)): Up and Down choose, Start
runs, Esc goes back to the menu; left alone, the first image starts
after 15 seconds. ROMs of up to 8 MB, LoROM or HiROM.

Controllers: a pad or a keyboard on each USB port. On a keyboard: Z is
B, A is Y, X is A, S is X, Q and W are L and R, Enter is Start, Tab or
Shift is Select, the arrows; F12 resets, Esc goes back to the menu. A
pad's buttons are read as the small USB host in the gateware reads
them; L and R where the common pads keep them. Setting a pad up on the
Controllers screen, as on the NES, does not work here yet.

Saves: an image whose header says it has RAM and a battery (cartridge
type 2 or 5) has its RAM kept in `\SYS\MACH65\SAVES\SNES\`, the
image's short name with `.SAV`, as large as the header says. It is
read when the image starts, and written as the NES's is: a second
after the game last wrote to it, at most every five seconds, and on
the way back to the menu. Only onto the card the image came from.

Sound: on Mozart, from the PT8211 (48,000 frames a second, each with
the DSP's last sample); on boards without one, from two sigma-delta
pins.

If a game shows a scrambled picture or the menu says main memory is
not usable, try `V=b`: the SDRAM's answers taken half a clock earlier.

## What is there

**Time.** Everything counts master clocks (21.477 MHz on the real
machine). A line is 1364 of them, 262 lines a frame; on every other
frame without interlace, line 240 is four clocks shorter. A processor
cycle takes 6, 8 or 12 master clocks, depending on where it reads or
writes (fast ROM in the upper banks at 6 when 420Dh asks for it, the
slow areas and work RAM at 8, the controller ports at 12) and the
read or write happens at its end.

**What stops the processor.** Once a line, the memory refresh: 40
master clocks, from h = 538. HDMA: at h = 1104 of each line of the
picture, a fixed overhead, then a share for every channel, every byte
and every table entry, and more for an indirect address; and its start
at the top of the frame. DMA: after the opcode fetch that follows the
write to 420Bh, 8 master clocks for the start, 8 for each channel and 8
for each byte; HDMA may come in between bytes.

**Registers.** The CPU side's registers (interrupts and their timer,
the multiplier and divider, the joypad ports and the automatic read,
which is busy for 4224 master clocks after h = 130 of the first line
of vblank), all eight DMA channels in both modes, and work RAM's own
port at 2180h. The divider takes eight pixel clocks in the gateware,
done before any program can read it.

**The picture.** Backgrounds in modes 0 to 4 (no offset-per-tile yet)
and mode 7,
8x8 and 16x16 tiles, every map size, scrolling and flips; sprites of
every size, 32 on a line and 34 slivers of eight dots; the main and
sub screens; the two windows, each layer's use of them on either
screen and the four ways of putting them together; colour maths
(adding or subtracting the sub screen or the fixed colour, halving,
the colour window's clip to black and its limit on where maths is
done); brightness and forced blank.

Mode 7, as made here from the register descriptions: the plane of
128 x 128 tiles (the map in VRAM's low bytes, the tiles' dots in the
high bytes); each line's starting place in the plane from the matrix
and the centre, with the scroll less the centre held to 10 bits and a
sign and the starting products' low six bits dropped, as the
descriptions say the real one does; then a step of A and C a dot; the
flips; outside the plane, the plane again, nothing, or tile 0. Not
yet: EXTBG (BG2's priority from the dot's top bit), mosaic, direct
colour. In the gateware the line's start is eight products on one
multiplier, then a VRAM read every clock, two a dot, into BG1's line
buffer, before the dots. Our test cartridge shows only
mode 0 with 8x8 tiles; the rest has been run against the model only
as far as that goes.

How colour maths is done here, from the register descriptions (where
they leave something open, this is our choice): the main screen's
dot is clipped to black where CGWSEL's bits 7-6 say; where bits 5-4
allow maths and CGADSUB names the main dot's layer (sprites only with
palettes 4-7), the other operand is the sub screen's dot, or the fixed
colour when CGWSEL bit 1 is clear or the sub screen has only its
backdrop there; each component is added or subtracted, halved if
CGADSUB bit 6 says (not against the fixed colour standing for the sub
screen's backdrop, and not on a dot clipped to black), and held to
0-31; brightness comes last. The gateware does this with a dot every
two clocks (both colours from one CGRAM port). Each line is made at h = 88 of its line;
while a line is being drawn, VRAM, OAM and CGRAM ignore writes, as
they do on the real machine.

**The sound unit.** The SPC700, every instruction and every bus cycle
(it passes all 256,000 of its single-step tests, model and gateware),
at 1.024 MHz in step with the master clock; its 64 KB of RAM (in main
memory, below); the timers (two at 8 kHz, one at 64 kHz, their 8-bit
targets and 4-bit counters); the four ports to the main processor; and
the DSP.

**The DSP.** Eight voices: BRR blocks from the directory (start, loop,
the end and loop flags, the four filters, shifts past 12), pitch with
pitch modulation, interpolation between four samples, noise, the
envelope (ADSR, and GAIN's direct value and its four slopes), key on
and key off, ENDX, ENVX and OUTX, the volumes, and the echo (its
buffer in the sound unit's RAM, the eight-tap filter, feedback, the
echo's own volumes, FLG's mute and echo-write bit). 32,000 stereo
samples a second.

It is our own design from the public descriptions of what the DSP
does; it is not the chip's circuit, and not bit for bit the same: the
order in which the voices read the RAM inside each sample (32 sound
cycles; ours is in `model/snes_dsp.c`), the interpolation table (our
own Gaussian curve, `tools/mkgauss.py`, not the chip's table), and
rounding in places will differ. Games should sound right; a recording
will not match a real console's sample for sample. The gateware
(`rtl/apu/dsp.v`) matches the model sample for sample.

At FFC0h, where the real chip has Nintendo's 64-byte boot program,
mach65 has its own (`tools/mkipl.py`, written for this): it says it is
ready with AAh and BBh in ports 0 and 1, and loads blocks and starts
them by the same protocol games use, so games can load their sound
programs. What it does not do the same: it leaves the processor's
registers as they happen to be when it starts a program, and its
code is not the real one's, for the few programs that call into it.

**The cartridge.** LoROM and HiROM, chosen as the header scores best;
a ROM whose size is not a power of two has its last part mirrored, as
on the boards. Its RAM, kept on the card if it has a battery.

**Not there.** Mosaic, offset-per-tile, modes 5 and 6, mode 7's EXTBG, high resolution,
interlace, direct colour, the cartridge chips (DSP-1, Super FX, SA-1
and the rest), the controller set-up screen.

## Main memory

The machine reads and writes main memory as bytes, at 25 bits:

| Address | Is |
|---|---|
| 0000000h | work RAM, 128 KB |
| 0040000h | the cartridge's SRAM |
| 0080000h | the sound unit's RAM, 64 KB |
| 1000000h | the cartridge's ROM |

The processor's read is asked for at its cycle's third master clock,
when its address has settled, and taken at the cycle's end: in the
shortest cycle that leaves three pixel clocks. `sh_sdram2x.v` answers
in that time: it runs the SDRAM at twice the pixel clock (50.4 MHz)
from the same PLL, opens the row, reads, and closes it again, and the
byte is there three pixel clocks after the request. The machine keeps
its requests two pixel clocks apart. After the processor's, DMA's and
HDMA's requests come the sound unit's (one a cycle of the sound
processor, some 24 pixel clocks: it asks as soon as it knows the
address and takes the byte at the cycle's end) and then the SDRAM's
refreshes, nine a line asked for from the SNES's own memory refresh
on, each a request of its own; last, the I/O processor's reads of the
cartridge RAM for saves. The DSP's reads and writes go in the sound
unit's queue, before the sound processor's own.

## The hardware test

`make -C boards snes-test BOARD=mozart_ml1` builds
`mach65-snes-test-a-mozart_ml1.bit`: the machine with our test
cartridge in block RAM, work RAM in the SDRAM, the picture on the DVI
port and controllers on the USB ports. There is no card and no menu.
The same cartridge is `build/roms/mach65-snes-test.sfc`, to put on the
card for the full bitstream.

What it should show (the same picture as `build/snesrun` makes of the
cartridge on the model):

- "MACH65 SNES TEST", a frame counter counting in hex, "BOOT" and a
  count of starts kept in the cartridge's RAM (on the test bitstream
  that RAM is whatever the SDRAM held, so any number; on the full
  bitstream with its save on the card, 01 the first time and one more
  each time the image is started), "IRQS A FRAME 01";
- seven checks, each "OK": the multiplier, the divider, work RAM (the
  whole 128 KB through the SDRAM), work RAM's port, decimal mode, a
  DMA to VRAM read back, and the sound processor (a program loaded into
  it by the boot protocol, which multiplies, divides and answers);
- "SOUND TIMER", that program's count of its 1 kHz timer: about 3E8h
  (1,000) more every second; "ENV", the first voice's envelope;
- sound: a square tone of about 500 Hz, with noise, a sweep and
  short notes over it, the echo on some voices, and every quarter of
  a second some voices keyed off and on again;
- the buttons held on both controllers, in the order
  B Y Select Start Up Down Left Right A X L R;
- four sprites bouncing, hidden at the right edge (from dot 200, a
  window), and a band at the bottom that waves (HDMA), seen only in
  the middle half of the screen (from dot 64 to 191, the colour
  window), added to what is in front; the maths there changes every
  half second (add, add and halve, subtract, subtract and halve) and
  every two seconds the clip to black (none; the edges black; the
  middle black, but for the band added to it; all black but the
  band).

The LED blinks about once a second while the machine runs, and stays
on until the SDRAM is ready. If the work RAM check fails, try
`V=b`: the same, with the SDRAM's answers taken half a clock earlier.

Timing: nextpnr checks each clock on its own, and only reports the
paths between the pixel clock and the SDRAM's (`pnr.log`, "cross-domain
path"). Those must stay under 19.8 ns (half a pixel clock) each way;
`tools/pnrsum.py`, which the build runs at its end, checks them and
fails the build if they do not.

## Checks

`make check-spc`: the SPC700 model and gateware against its 256,000
single-step tests (SST-SPC), every bus cycle; the gateware with its
cycles at the fastest it allows, and at random spacings.

`make check-snes`:

- `sdram2x_tb`: the SDRAM controller against a part that keeps the
  data sheet's times, with requests and refreshes as the machine makes
  them, both capture edges;
- `snes_tb`: the machine in gateware against the model for 120 frames
  of the test cartridge, every processor cycle (when, where, what),
  every cycle of the sound processor, every sample of the DSP, and
  every dot compared, with
  main memory answering as the SDRAM controller does and its rules
  checked;
- `snes_sys_tb`: the test bitstream's machine with its block RAM and
  its SDRAM controller, against the model, from power-on;
- `snes_iop_tb`: the whole SNES system from the card: the firmware
  reads the card, shows the menu, takes Start and loads the image into
  the SDRAM; from then the machine is compared with the model. With
  `-o`, then back to the menu, and the card written out: the save is
  on it (`make check-snes-save` runs this twice, the second time from
  the first's card, and checks the save and the count of starts).

`build/snesrun image.sfc frames out.ppm [-p pad]` runs an image on the
model and writes its last picture.

`build/roms/mach65-snes-m7.sfc` (`roms/snes/m7/m7.s`): our mode 7
cartridge, a checked plane turning about a point near its corner, its
flips and its outside changing every 64 and 128 frames; `check-snes`
runs it 480 frames, model against gateware.

Sources: SNESDEV, SST-SPC, WDC-816 ([cleanroom.md](cleanroom.md)).
