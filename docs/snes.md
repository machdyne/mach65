# The SNES (under way)

The machine is `rtl/snes/snes.v` with its picture unit
`rtl/snes/snes_ppu.v` and its sound unit `rtl/apu/`, on the 16-bit
core ([m816.md](m816.md)); the model it is tested against is
`model/snes.c`, `model/snes_ppu.c` and `model/snes_apu.c`. It loads
images from the card, from a menu, but makes no sound yet and its
picture unit has only part of its modes (below): games may start and
show something, and many will look wrong. The gateware does what the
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

Not yet: saves (the cartridge's RAM starts empty each time), sound.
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

**The picture.** Backgrounds in modes 0 to 4 (no offset-per-tile yet),
8x8 and 16x16 tiles, every map size, scrolling and flips; sprites of
every size, 32 on a line and 34 slivers of eight dots; the main
screen only, brightness and forced blank. Our test cartridge shows only
mode 0 with 8x8 tiles; the rest has been run against the model only
as far as that goes. Each line is made at h = 88 of its line;
while a line is being drawn, VRAM, OAM and CGRAM ignore writes, as
they do on the real machine.

**The sound unit.** The SPC700, every instruction and every bus cycle
(it passes all 256,000 of its single-step tests, model and gateware),
at 1.024 MHz in step with the master clock; its 64 KB of RAM (in main
memory, below); the timers (two at 8 kHz, one at 64 kHz, their 8-bit
targets and 4-bit counters); the four ports to the main processor; and
the DSP's 128 registers, which can be written and read back. The DSP
makes no sound yet and touches no RAM.

At FFC0h, where the real chip has Nintendo's 64-byte boot program,
mach65 has its own (`tools/mkipl.py`, written for this): it says it is
ready with AAh and BBh in ports 0 and 1, and loads blocks and starts
them by the same protocol games use, so games can load their sound
programs. What it does not do the same: it leaves the processor's
registers as they happen to be when it starts a program, and its
code is not the real one's, for the few programs that call into it.

**The cartridge.** LoROM and HiROM, chosen as the header scores best;
a ROM whose size is not a power of two has its last part mirrored, as
on the boards. SRAM.

**Not there.** The DSP's sound, the sub screen and colour maths,
windows, mosaic, offset-per-tile, modes 5 to 7, high resolution,
interlace, direct colour, the cartridge chips, saves.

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
on, each a request of its own.

## The hardware test

`make -C boards snes-test BOARD=mozart_ml1` builds
`mach65-snes-test-a-mozart_ml1.bit`: the machine with our test
cartridge in block RAM, work RAM in the SDRAM, the picture on the DVI
port and controllers on the USB ports. There is no card and no menu.
The same cartridge is `build/roms/mach65-snes-test.sfc`, to put on the
card for the full bitstream.

What it should show (the same picture as `build/snesrun` makes of the
cartridge on the model):

- "MACH65 SNES TEST", a frame counter counting in hex, "IRQS A FRAME
  01";
- seven checks, each "OK": the multiplier, the divider, work RAM (the
  whole 128 KB through the SDRAM), work RAM's port, decimal mode, a
  DMA to VRAM read back, and the sound processor (a program loaded into
  it by the boot protocol, which multiplies, divides and answers);
- "SOUND TIMER", that program's count of its 1 kHz timer: about 3E8h
  (1,000) more every second;
- the buttons held on both controllers, in the order
  B Y Select Start Up Down Left Right A X L R;
- four sprites bouncing, and a band at the bottom that waves (HDMA).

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
  every cycle of the sound processor, and every dot compared, with
  main memory answering as the SDRAM controller does and its rules
  checked;
- `snes_sys_tb`: the test bitstream's machine with its block RAM and
  its SDRAM controller, against the model, from power-on;
- `snes_iop_tb`: the whole SNES system from the card: the firmware
  reads the card, shows the menu, takes Start and loads the image into
  the SDRAM; from then the machine is compared with the model.

`build/snesrun image.sfc frames out.ppm [-p pad]` runs an image on the
model and writes its last picture.

Sources: SNESDEV, SST-SPC, WDC-816 ([cleanroom.md](cleanroom.md)).
