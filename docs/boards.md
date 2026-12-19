# Boards

| Board | FPGA, memory | |
|---|---|---|
| **Lakritz** | ECP5 25F, 32 MB SDRAM | NES and Atari 2600 |
| **Mozart with Sechzig ML1** | ECP5 45F, 32 MB SDRAM | NES and Atari 2600, as Lakritz; the SNES's first board (under way) |
| **Mozart with Sechzig ML2** | ECP5 45F, DDR3L | NES and Atari 2600 |

Other Machdyne boards (Konfekt, Sergei, Mozart with ML0) are not
supported yet.

Pins: `boards/lakritz.lpf`, `boards/mozart_ml1.lpf`, `boards/mozart_ml2.lpf` ([reuse.md](reuse.md)
says where they are from): the clock, the LED, the DDMI (DVI)
connector, the sound pins, the USB host ports, the card, and the
board's main memory.

## Building

```
make firmware                                    # needed first: the I/O processor's firmware
make -C boards nes   BOARD=lakritz               # build/lakritz/mach65-nes-c-lakritz.bit
make -C boards nes   BOARD=mozart_ml2            # build/mozart_ml2/mach65-nes-c-mozart_ml2.bit
make -C boards a2600 BOARD=lakritz               # ...-a2600-c-lakritz.bit (also BOARD=mozart_ml2)
make -C boards nes-test BOARD=lakritz            # the test bitstreams: ...-nes-test-{a,b,c,m,n}-lakritz.bit
make -C boards nes-test BOARD=mozart_ml2         # ...-nes-test-{a,b,c}-mozart_ml2.bit
make -C boards nes-game BOARD=lakritz ROM=/path/game.nes   # a cartridge image built into block RAM
```

Options: `V=c` (two PLLs for the display, the default) or `V=b` (one
PLL), and on Lakritz's NES `V=p` (as `c`, the SDRAM's answers taken at
the other clock edge); `SEED=n` for place and route (default 1).
[getting-started.md](getting-started.md) says which bitstream is for
what.

Tools: Yosys, nextpnr-ecp5 and ecppack on the path. Use a recent OSS
CAD Suite: older distribution packages may fail (Ubuntu 24.04's
nextpnr 0.6 builds the Lakritz bitstreams but crashes on the DDR3
design). cc65 builds the test cartridge, clang and ld.lld the firmware.
About three minutes a bitstream, speed grade 6.

The `nes` and `a2600` builds take the board's kind of main memory:
SDRAM on Lakritz, DDR3 on Mozart ML2 ([ddr3.md](ddr3.md)). On a DDR3
board the design goes through Yosys's own netlist format once before
synthesis, as in Zeitlos's Makefile and for its reason (Yosys otherwise
reads the top again at the very end and fails).

## What the builds take

All builds meet timing. The figures vary a little with tool versions
and seeds.

| Board | Bitstream | Logic (LUT4) | Block RAM |
|---|---|---|---|
| Lakritz | nes | about 21,300 of 24,288 (87%) | 53 of 56 |
| Lakritz | a2600 | about 12,100 (50%) | 39 of 56 |
| Mozart ML1 | nes | about 21,500 of 43,848 (49%) | 53 of 108 |
| Mozart ML2 | nes | about 24,300 of 43,848 (55%; estimated) | about 57 of 108 (estimated) |
| Mozart ML2 | a2600 | about 15,000 (34%) | 39 of 108 |
| Lakritz | nes-test | about 7,000 (29%) | 22 |

The NES's pixel clock reaches about 29 MHz on Lakritz, for 25.2 needed.

Of the NES's 53 block RAMs on Lakritz: 32 are the I/O processor's 64 KB, 8 the
cartridge's two 8 KB memories (Mozart ML2's pattern RAM is 16 KB, 4 more),
2 MMC5's ExRAM, 1 the USB host's packet buffer, the
rest the machine, the display and the text. Of its logic, the
cartridge (64 mappers) is about 5,000 LUTs (MMC5 about 1,200 of them), the I/O processor and its
devices about 3,500, Zeitlos's USB host controller about 3,300; on
Mozart ML2, Zeitlos's DDR3 controller and the engine beside it are
about 3,000 more. The USB host also takes two of the FPGA's multiplier
blocks. The NES at its exact rate takes both of the 25F's PLLs
([timing.md](timing.md)); the DDR3 build uses three of the 45F's four.

Place and route times each clock by itself. The paths between the
pixel clock and the two 48 MHz clocks (USB, DDR3) are not timed: they
are the crossings [ddr3.md](ddr3.md) and `shell/rtl/sh_usb.v` describe.

Block RAM is what is short on Lakritz: a further machine's shell must
not need more, or the I/O processor's memory has to move into main
memory.
