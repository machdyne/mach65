# The SNES (under way)

The machine is `rtl/snes/snes.v` with its picture unit
`rtl/snes/snes_ppu.v`, on the 16-bit core ([m816.md](m816.md)); the
model it is tested against is `model/snes.c` and `model/snes_ppu.c`.
Neither plays games yet: there is no sound unit, and the picture unit
has only part of its modes (below). What there is runs our test
cartridge, and the gateware does it clock for clock as the model does.

The first board is Mozart with the ML1 module (an ECP5-45F with 32 MB
of SDRAM). Mozart ML2's DDR3 answers too slowly for the processor
today; it needs a faster path first.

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
the multiplier and divider, which answer at once, the joypad ports and
the automatic read, which is busy for 4224 master clocks after h = 130
of the first line of vblank), all eight DMA channels in both modes,
and work RAM's own port at 2180h.

**The picture.** Backgrounds in modes 0 to 4 (no offset-per-tile yet),
8x8 and 16x16 tiles, every map size, scrolling and flips; sprites of
every size, 32 on a line and 34 slivers of eight dots; the main
screen only, brightness and forced blank. Our test cartridge shows only
mode 0 with 8x8 tiles; the rest has been run against the model only
as far as that goes. Each line is made at h = 88 of its line;
while a line is being drawn, VRAM, OAM and CGRAM ignore writes, as
they do on the real machine.

**The cartridge.** LoROM and HiROM, chosen as the header scores best;
a ROM whose size is not a power of two has its last part mirrored, as
on the boards. SRAM.

**Not there.** The sound unit (its ports answer as its boot program
does when it is ready: AAh, BBh, 0, 0), the sub screen and colour
maths, windows, mosaic, modes 5 to 7, high resolution, interlace,
direct colour, the cartridge chips.

## Main memory

The machine reads and writes main memory as bytes, at 25 bits:

| Address | Is |
|---|---|
| 0000000h | work RAM, 128 KB |
| 0040000h | the cartridge's SRAM |
| 1000000h | the cartridge's ROM |

The processor's read is asked for at its cycle's third master clock,
when its address has settled, and taken at the cycle's end: in the
shortest cycle that leaves three pixel clocks. `sh_sdram2x.v` answers
in that time: it runs the SDRAM at twice the pixel clock (50.4 MHz)
from the same PLL, opens the row, reads, and closes it again, and the
byte is there three pixel clocks after the request. The machine keeps
its requests two pixel clocks apart, and gives the SDRAM its refreshes
inside the machine's own refresh (nine of them a line), when it asks
for nothing.

## The hardware test

`make -C boards snes-test BOARD=mozart_ml1` builds
`mach65-snes-test-a-mozart_ml1.bit`: the machine with our test
cartridge in block RAM, work RAM in the SDRAM, the picture on the DVI
port and controllers on the USB ports. There is no card and no menu.
Load it as the other test bitstreams ([getting-started.md](getting-started.md)).

What it should show (the same picture as `build/snesrun` makes of the
cartridge on the model):

- "MACH65 SNES TEST", a frame counter counting in hex, "IRQS A FRAME
  01";
- six checks, each "OK": the multiplier, the divider, work RAM (the
  whole 128 KB through the SDRAM), work RAM's port, decimal mode, and
  a DMA to VRAM read back;
- the buttons held on both controllers, in the order
  B Y Select Start Up Down Left Right A X L R;
- four sprites bouncing, and a band at the bottom that waves (HDMA).

Keys: Z is B, A is Y, X is A, S is X, Q and W are L and R, Enter is
Start, Tab or Shift is Select, the arrows; F12 resets. On a pad, L and
R are read where the common USB pads keep them; others may have none.

The LED blinks about once a second while the machine runs, and stays
on until the SDRAM is ready.

Timing: the build checks each clock on its own. The paths between the
pixel clock and the SDRAM's clock it only reports (`pnr.log`, "cross-
domain path"): from the pixel clock to the SDRAM's they must stay under
9.9 ns (half a pixel clock), back under 19.8 ns. The first builds had
8.8 and 11.5 ns (`a`), 8.1 and 11.1 ns (`b`). If the work RAM check fails, try
`V=b`: the same, with the SDRAM's answers taken half a clock earlier.

## Checks

`make check-snes`:

- `sdram2x_tb`: the SDRAM controller against a part that keeps the
  data sheet's times, with requests as the machine makes them, both
  capture edges;
- `snes_tb`: the machine in gateware against the model for 120 frames
  of the test cartridge, every processor cycle (when, where, what) and
  every dot compared, with main memory answering as the SDRAM
  controller does and its rules checked;
- `snes_sys_tb`: the test bitstream's machine with its block RAM and
  its SDRAM controller, against the model, from power-on.

`build/snesrun image.sfc frames out.ppm [-p pad]` runs an image on the
model and writes its last picture.

Sources: SNESDEV, WDC-816 ([cleanroom.md](cleanroom.md)).
