# Timing: exactly as the real machine

mach65's aim: games run exactly as fast as they do on the real
hardware. This page says what that means so that it can be tested,
how the display is made to follow from it, and what it costs.

## What "exactly" means

1. **Every frame has the original's number of master clock cycles**,
   the irregular ones included: the NES's frame is 89,342 dots, and
   every other one 89,341 while the picture is on. The model counts
   them and the tests compare (`make check-nes`, `check-sys`).
2. **Every frame the machine makes is shown once.** None is dropped or
   repeated, and none is held: there is no frame buffer between the
   machine and the monitor, only two lines.
3. **The clock is as right as a real unit's.** A real machine's
   crystal is off by some tens of parts in a million from unit to
   unit. The target is under 100 parts in a million of the nominal
   rate.

## How

**There is one clock, the display's pixel clock, and the machine
counts its own time off it** (`shell/rtl/sh_dotclk.v`): the NES gets
341 dot ticks in every 1,600 pixel clocks, spread as evenly as whole
clocks allow. A machine line is then exactly two display lines of 800
pixel clocks, whatever the PLL does, and the frame rate is the PLL's
ratio and nothing else:

```
frames a second = pixel clock * 341 / 1600 / 89341.5
```

Ticks that are a pixel clock early or late within a line do not show:
the picture goes through a line buffer, and the sound (when there is
some) through a resampler.

**The machine is the master of the lines** (`shell/rtl/sh_video.v`).
When it starts a line, the display starts two and shows the line the
machine has just finished. So the picture is one machine line late,
the same on every frame.

**The picture is a near-standard 640 x 480:**

| | 640 x 480 at 60 Hz (VESA) | mach65, NES |
|---|---|---|
| Pixel clocks a line | 800 | 800 |
| Visible, front porch, sync, back porch | 640, 16, 96, 48 | the same |
| Lines a frame | 525 | 524 |
| Visible, front porch, sync, back porch | 480, 10, 2, 33 | 480, 10, 2, 32 |
| Pixel clock | 25.175 MHz | 25.1933 MHz |
| Line rate | 31.469 kHz | 31.492 kHz |
| Frames a second | 59.940 | 60.0988 |
| Sync polarity | both low | both low |

The machine's 256 dots are two pixel clocks each, in the middle of the
640; the 64 on either side are black. (A real NES's dots are a little
wider than high. Other widths are a later option; this one keeps every
dot the same size.)

**The short frame.** Every other frame the NES leaves out one dot, at
the end of the line before the picture. The display follows: that
frame has one line of 795 or 796 pixel clocks for 800 (a dot is 4.69
pixel clocks; the fraction carries over), in the vertical blanking,
with two full lines between it and the first line of the picture. Its
back porch is the part that is shorter.

## What it costs

- **The timing is off the standard on purpose**, a little, and
  differently for each machine. Most monitors show anything near
  640 x 480; some may not, or may dislike the one short line. The
  test bitstreams ([getting-started.md](getting-started.md)) tell which.
- **For a monitor that refuses** there is no fallback at standard
  timing yet (a frame buffer would allow one, at the cost of a
  repeated or dropped frame every few seconds).

## The PLL settings

`tools/pllfind.py` searches them. From the boards' 48 MHz, with the
ECP5's limits (phase detector 3.125 to 400 MHz, VCO 400 to 800 MHz):

| Machine | Line rate | Frames a second | One PLL | Two PLLs in a row |
|---|---|---|---|---|
| NES, SNES | 15,745.80 Hz | 60.0988 (262 lines, every other frame a dot short) | 48 x 21/8, 25.2 MHz: **+267 ppm** | 48 x 31/9 x 16/21, 25.19365 MHz: **+15 ppm** |
| Atari 2600, Apple IIe | 15,699.76 Hz | 59.9228 (262 lines; a 2600 game makes its own) | H = 808: 48 x 37/14: +24 ppm | H = 801: 48 x 28/9 x 16/19: **-5.5 ppm** (the 2600's builds); H = 800: 48 x 29/7 x 12/19: -33 ppm |
| PC Engine | 15,734.27 Hz | 59.8261 (263 lines) | H = 798: -167 ppm | H = 800: 48 x 25/11 x 15/13: 0 ppm |

(H is the pixel clocks of a display line; a machine may use a few
more or fewer than 800 if that gives a better ratio.)

So the NES needs both of the 25F's PLLs to be within the target, and
one PLL gives 60.1145 frames a second for 60.0988. The bitstreams
offer both: `V=c` (two PLLs) and `V=b` (one).

## Measured (simulation)

`make check-sys`, 240 frames of the test cartridge: 524 lines in every
frame, 800 pixel clocks in every line but the one of 795 or 796 in the
119 short frames, 419,197.675 pixel clocks a frame on average, the
machine's dots equal to the model's. At the two-PLL pixel clock that
is 60.0997 frames a second; a NES makes 60.0988.

The frame rate has not been measured on a board yet.
