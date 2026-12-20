# mach65

**Machines built around 65xx processors, for Machdyne FPGA computers.**
Each machine is written from scratch in plain Verilog against public
documentation ([docs/cleanroom.md](docs/cleanroom.md)), checked cycle
for cycle against a reference model of its own, and shown on a display
whose timing follows the machine's, so that a game runs at the speed
it ran on the original ([docs/timing.md](docs/timing.md)).

Sister project of [Mach86](https://github.com/machdyne/mach86),
[Zeitlos](https://github.com/machdyne/zeitlos) and
[Kakao](https://github.com/machdyne/kakao).

> **Status: experimental.** mach65 is new. It passes a large body of
> tests in simulation, but only a handful of games have been played on
> real boards so far, and many cartridge kinds have never run a real
> game. Expect games that crash or misbehave, and please report them
> with the game's name and what it did.

## Machines

| Machine | What is there |
|---|---|
| **NES** | The 6502 (without decimal mode), picture unit, sound unit, DMA, and **64 cartridge kinds** (mappers 0-4 and 7, MMC5, MMC2/MMC4, Konami's VRCs, Namco's, Sunsoft's, Bandai's, Taito's, Irem's, Jaleco's, Tengen's and the common discrete boards); battery and EEPROM saves on the card. Not yet: the Famicom's expansion sound, PAL ([docs/nes.md](docs/nes.md)) |
| **Atari 2600** | The 6507, TIA, RIOT, and the cartridge boards 2K, 4K, F8, F6, F4 (with or without the Superchip), FA, E0, E7, 3F and F0. Not yet: FE, UA, DPC, the Supercharger, PAL, paddles ([docs/a2600.md](docs/a2600.md)) |
| **SNES** | **Untested on hardware.** Under way, for Mozart ML1 first: images from the card through a menu; the processor ([docs/m816.md](docs/m816.md)), the machine's timing, DMA and HDMA, the sound unit with its DSP (our own design, not bit-exact), battery saves on the card, and most of the picture unit (modes 0-4 and 7, sprites, the sub screen, windows, colour maths). Not yet: mosaic, offset-per-tile, modes 5 and 6, high resolution, interlace, cartridge chips ([docs/snes.md](docs/snes.md)) |

Both run on **Lakritz** (SDRAM) and **Mozart with a Sechzig ML2**
(DDR3), with a menu that loads images from a microSD card, and USB
keyboards and game pads as the controllers. The SNES is under way
(below); the Apple IIe and the PC Engine are planned.

Also here: **Maus Run**, an NES game of our own, written to be read as
a tour of how an NES game is made
([roms/nes/mausrun/README.md](roms/nes/mausrun/README.md)).

### What has been tested

- **In simulation**, thoroughly: the processor passes 5,120,000
  single-step tests with every bus cycle compared; 135 NES test
  programs written by others pass, and the gateware matches the model
  on every processor cycle and every pixel of them; every mapper and
  every 2600 board runs a random stress program in lockstep with the
  model; the whole system, from the card through the menu to a running
  game, is simulated with USB devices and card writes
  ([docs/verification.md](docs/verification.md)).
- **On boards**, so far: the NES on Mozart ML2 plays Super Mario Bros.;
  some games have crashed. Most mappers and all 2600 boards are
  untested on hardware, and the model behind them is only as right as
  the published descriptions it was written from.
- **The SNES is untested on hardware**: it has run only in simulation,
  where the gateware matches our model; its bitstreams for Mozart ML1
  build and meet timing but have not yet been loaded onto a board.

### Known issues

- Some NES games crash or misbehave; 1942 does not scroll in new
  scenery (being looked into).
- On one board, the 2600's `c` bitstream fails to load games ("Main
  memory does not read back what was written"); `b` works.
- The Mozart ML2 build needs a recent nextpnr (the OSS CAD Suite's).
- Some cheap low-speed pads fail plugged straight into Lakritz on some
  power supplies; they work through a USB hub ([docs/usb.md](docs/usb.md)).

## Getting started

**[docs/getting-started.md](docs/getting-started.md)**: bitstreams,
loading, the card's layout, the menu, the controls, saves, and what to
do when something goes wrong.

In short, with a release from GitHub (**Releases**, on the right; no
tools needed): load a bitstream, unzip `mach65-card.zip` onto the card,
and add your images. Or build it yourself:

```
make firmware
make -C boards nes BOARD=lakritz      # or BOARD=mozart_ml2; or a2600
openFPGALoader -c dirtyJtag build/lakritz/mach65-nes-c-lakritz.bit
```

Then put your images in `\SYS\MACH65\NES\` (or `\SYS\MACH65\A2600\`)
on the card.

## Building

| | Needs |
|---|---|
| Bitstreams | Yosys, nextpnr-ecp5, ecppack (the [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build) has them) |
| The I/O processor's firmware | clang and ld.lld with the RISC-V target; llvm-objcopy if you have it |
| Our own cartridges | cc65 (`cc65`, `ca65`, `ld65`) |
| Tests | gcc, Python 3, Verilator 5 (a recent one: the OSS CAD Suite's), Icarus Verilog |

```
make help           # every target
make roms           # our cartridges: test, memory test, save test, Maus Run
make vectors        # fetch the single-step tests (4.9 GB) and pack them
make testroms       # fetch other people's NES test programs (33 MB)
make check          # every test that needs no board: about an hour and a half
```

Making a release (by pushing a tag, or on your own computer):
[docs/releases.md](docs/releases.md).

## Documentation

[docs/README.md](docs/README.md) lists every page: the machines, the
shell (display, sound, memory, card, USB), the boards, how things are
tested, and the clean-room rule.

## Contributing

Reports of games that do or do not work are the most useful thing
right now: the game, the board, the bitstream (`b` or `c`), and what
happened. Code contributions follow the clean-room rule
([docs/cleanroom.md](docs/cleanroom.md)): written from documentation
and observed behaviour, never from another emulator's or core's
source, with a `Sources:` line in each file's header.

## License

The Lone Dynamics Open License ([LICENSE.md](LICENSE.md)), as Zeitlos
and Mach86. What is not ours is listed in
[docs/third-party.md](docs/third-party.md). No game or manufacturer's
ROM is included or downloaded.

NES, Famicom and Atari are trademarks of their owners; they are named
only to say what mach65 is compatible with.
