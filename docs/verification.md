# Verification

The method is Mach86's: a reference model in C beside the gateware,
and tests that compare the two as closely as they can be compared.
`make check` runs everything here that needs no board.

| Test | `make` | What is compared | Proves |
|---|---|---|---|
| The CPU model against the single-step tests | `check-model` | 10,000 tests an opcode, 256 opcodes, two variants: registers, memory and every bus cycle | The model is a 6502 (as far as SST-65 is one: [cleanroom.md](cleanroom.md)) |
| The CPU gateware against the same | `check-m65` | The same, with one clock a cycle | So is `rtl/cpu/m65/m65.v` |
| The 65816 model against its single-step tests | `check-model816` | 5,080,400 tests (SST-816): every opcode in native and emulation mode, registers, memory and every bus cycle with VDA, VPA, VPB and MLB | `model/m816.c` does what the tests' processor does, cycle for cycle |
| The 65816 gateware against the same, and in lockstep | `check-m816` | The same tests, two clocks a cycle; then model and gateware on random memory with NMI and IRQ at random, 30 seeds of 600,000 cycles | So is `rtl/cpu/m816/m816.v`, interrupts and WAI included |
| The SPC700 (the SNES's sound processor), model and gateware | `check-spc` | 256,000 tests (SST-SPC), every bus cycle; the gateware with its cycles at the fastest it allows and at random spacings | Both do what the tests' processor does, cycle for cycle |
| The SNES: SDRAM controller, machine against model, the test bitstream's system | `check-snes` | `sh_sdram2x` against a part with the data sheet's times (both capture edges); 120 frames of our test cartridge, every processor cycle, sound processor cycle, DSP sample and dot compared (the cartridge plays all eight voices through every path of the DSP: each BRR filter, shifts past 12, looping and ending blocks, noise, pitch modulation, every envelope mode, key off, echo; and colour maths in each of its modes, windows); 480 frames of our mode 7 cartridge (the matrix turning, both flips' sideways one, all four outsides), main memory answering as the SDRAM does; the test bitstream's machine with its SDRAM from power-on, 90 frames; the whole system from the card (menu, loading, then the machine against the model), 90 frames | The machine does what the model does, to the master clock, with the memory it will have on the board, loaded as the firmware loads it; the controller keeps the part's times and its refreshes. Not: anything the test cartridge does not do (modes 1-4, 16x16 tiles, indirect HDMA, B to A DMA are in the gateware but not yet run); and the DSP's model is our design, not checked against a real DSP's output |
| The SNES's saves | `check-snes-save` | The test cartridge counts its starts in its battery RAM: from the card, back to the menu, the save checked against the model's RAM; then from that card again, the save read back (the count 2) | The cartridge RAM's port for the I/O processor, the firmware's loading and writing of the save |
| CPU model and gateware in lockstep | `check-m65` | Random memory, NMI and IRQ at random; every bus cycle, 30 seeds of 300,000 cycles a variant | Interrupts (which the single-step tests leave out) are taken in the same cycle, to the same vector |
| **Other people's NES test programs on the model** | `check-testroms` | 135 programs (`tests/nes-testroms.txt`), each to its own verdict | The model behaves as a NES where those programs look: instructions, timing to the cycle and the dot, interrupts, the picture unit's flags, sprites, the sound unit's counters, DMA, MMC3's line counter ([nes.md](nes.md)) |
| The NES, gateware against model | `check-nes` | Our test cartridge for 300 frames, and the shorter test programs to their verdicts: every processor cycle's address, direction and byte; the sound sample after it; every frame's picture dot for dot; every frame's length in dots | `rtl/nes` is the model, on what those programs do |
| Every mapper | `check-maps` | 66 images (58 mappers, and the variants that headers tell apart), each running one program of random writes and reads to the cartridge's addresses with the picture on and interrupts allowed (`roms/nes/mapstress`, `tools/nesmaps.py`; for MMC5 also its RAM, ExRAM, split, multiplier and line interrupt): every processor cycle and every dot of 60 frames, gateware against model. And every pattern read from ROM while rendering is checked to lie in the block of the early address the DDR3 boards read ahead from (but within ten dots of a write that can move it, a race the console doesn't have) | The cartridge gateware is the model, mapper by mapper, registers, banks, name tables and counters; Mozart ML2's read-ahead fetches the right patterns |
| Bandai's EEPROMs | `check-eeprom` | A page write of every byte, then one sequential read, on the 24C02 and the X24C01, model and gateware | Both sides store and send bytes as the data sheets (as remembered) say |
| Maus Run, our game, by script | `check-mausrun` | Played on the model with a pad script, its memory read and pictures taken: the mouse runs and takes cheese; the status line stays still while the level scrolls (the sprite-0 split); few frames late; a cleared level saved in the cartridge RAM and found by CONTINUE after a power-off; game over and trying again; every level starts. Then on the gateware, running right with A held from power-on, in lockstep with the model for 900 frames | The game works, and the NES gateware runs a C program with an MMC1, picture RAM, cartridge RAM, a mid-frame scroll and bank switching as the model does |
| The same, every test program | `check-nes-all` | All 135 (about 1.4 billion processor cycles, none differing) | |
| The test bitstream's system | `check-sys` | The display's red, green, blue and syncs, 120 frames: all 640 x 480 pixels against the model's frame; lines a frame; clocks a line; sync widths; the machine's dots a frame; every sound sample against the model's; the DAC's three wires decoded; the one-bit output's density | The locked display shows every frame once, with the timing [timing.md](timing.md) says; the sound gets out |
| The same, synthesised | `check-gate` | The netlist Yosys makes for the ECP5, with Mach86's block RAM model, on the same bench, 110 frames (a note on the pulse channel and one on the triangle among them) | What is placed on the FPGA is what was simulated |
| The controllers' keys | `check-pad` | Every key and pad button to its bit, in each of the four key slots; no bit from anything else | `shell/rtl/sh_pad.v` |
| **Main memory**: the test bitstream's system from SDRAM | `check-mem` | As `check-sys`, the cartridge copied into an SDRAM at power-on and run from there. The SDRAM is a model that keeps the data sheet's minimum times in clocks, counts what breaks them, and shows rubbish at every clock edge but the one a read's data belongs to | The controller keeps the part's rules, refreshes it, and every byte reaches the machine in time: a late one is a wrong picture |
| **From the card to a game** | `check-iop` | The whole system of `boards/nes/nes_sys.v` from power-on: the firmware runs on the I/O processor, reads a FAT card (a model of an SD card in SPI mode) and draws the menu; the bench works the controller; the firmware loads the image into the SDRAM and switches the machine on. From there every processor cycle, sound sample and frame against the model, which was started on the same image separately. Three images: ours; an MMC3 test program through its 330 frames; 256 KB on an MMC1. Then the menu key, the menu again, the game again | The loader puts the right bytes in the right place and tells the machine the right cartridge; a machine switched on from the menu is the machine at power-on, to the cycle |
| **The menu's list** | `check-catalog` | The list code (`shell/fw/catalog.c`) compiled for this computer, on card images with up to 1,500 images in a folder, long names with long beginnings in common, mixed case, short names only, FAT16 and FAT32 with small and large clusters, and a list made short to see the rest counted: every image listed once, in order by name with equal names in folder order, with its size and short name; the letter jumps | The list is complete and in order, however long the folder |
| **Writing to the card** | `check-fatw` | The firmware's FAT write code compiled for this computer, on card images of six kinds (FAT16 and FAT32, with and without a partition table, small and large clusters, free space in pieces, a full directory). Saves are made, written over, made in numbers; **the card is made to fail after 1, 2, 3 ... sector writes** of a first save, of a save that makes its directory grow, and of one written over; a FAT16 volume is filled until there is no room. After every step and every cut `tools/fatcheck.py`, a checker written apart from the firmware's code, must find a sound volume, every older file unchanged, every save whole or absent | Nothing the write code does, finished or interrupted, damages a volume or another file |
| **Saves, on the whole system** | `check-save` | A battery cartridge of ours that counts its starts. Power-on, play, the menu: the save must be on the card, exactly its bytes, the volume sound. Power-on again from that card: the machine must agree, cycle for cycle, with a model whose memory starts with the saved bytes; seven seconds of play, during which the firmware saves again: the machine must go on agreeing with the model, and the card hold the new bytes | The save is written, read back, and written during play without the game noticing |
| **The DDR3 engine against Zeitlos's model of the DRAM** | `check-ddr3-eng` | First Zeitlos's own bench of its controller, on the copy here. Then `shell/rtl/sh_ddr3mem.v` with Zeitlos's simulation PHY and its model of the DRAM, which keeps the part's rules in picoseconds at the pins (tRCD, tRP, tRC, tRAS, tRFC, the refresh allowance) and was written for Zeitlos's controller, before the engine existed. No machine: a stand-in asks as the NES does at its worst (a new block for the processor in three cycles of five; a new pattern block every seven dots; fetching switched on by a processor's write, and announced). 20 ms each at three starts of the pixel clock; every byte checked at the moment the machine would take it | The engine keeps the DRAM's rules by somebody else's reading of them; its timetable holds under the worst traffic, at any phase of the two clocks |
| **From the card to a game, on DDR3** | `check-ddr3-sys` | `check-iop` and `check-save` again with DDR3 for main memory: Zeitlos's controller, the engine, and a stand-in for PHY and DRAM that keeps the rules once more, counts refreshes owed, and reads right at one setting of the tuning only (a window of three read phases a lane, one gate, one offset, one write delay), which the firmware's training has to find. The two clocks slide past each other all the time. Images: ours with the menu and back; the memory test cartridge ([roms.md](roms.md)) at two phases; an MMC3 test program; the save cartridge through both power-ons. Besides the lockstep with the model: no rule broken, no late mark, never more than six refreshes owed | Training, loader, engine and machine work together; a late or wrong byte would be a differing processor cycle or frame |
| **A pad's report descriptor** | `check-hidpad` | The firmware's reader (`shell/fw/hidpad.c`) compiled for this computer, on descriptors of six kinds written for the purpose: axes, a hat and ten buttons; a numbered report with signed axes and sixteen buttons behind a vendor's report; a direction pad as four buttons; a mouse and a keyboard, which must be refused; a mouse and a pad in one. Every button and direction to its bit. Every descriptor cut off at every length, under the address sanitizer | The reader finds what it should, refuses what it should, and does not read past a descriptor's end |
| **USB, on the whole system** | `check-usb` | The system as in `check-iop`, with Zeitlos's host controller in it and two devices at the wire (`sim/usbdev.h`): a boot keyboard and a game pad, one at low speed and one at full, then the other way round, and once on DDR3. The devices are written from the specification, apart from the controller and from Zeitlos's own device model; they check the host's CRCs, stuffing, PIDs and toggles, and that nobody drives a line against them. The firmware finds and sets up both; **the keyboard works the menu** (Enter starts the game, Esc comes back, Select reads the card again); the game runs in step with the model; then the pad's stick, hat and buttons and the keyboard's keys are tried through to the machine's controller port | Enumeration at both speeds, the keyboard's and the pad's whole path from the wire to the machine, the clock crossing in between |
| The same, synthesised | `check-gate-iop` | `check-iop`'s first image, with the USB keyboard and pad, on the netlist Yosys makes: both processors' worth of logic, firmware, USB host controller and all (not part of `make check`: half an hour) | What is placed on the FPGA is what was simulated, the I/O processor and the USB host included |
| **The Atari 2600** | `check-a2600` | The model against the 146 worked examples of the fact sheets (`sim/a26_facts.c`: where a write lands, every HMOVE value, missile and player copies, the playfield, RESMP, collisions, the 16 sound waveforms). The gateware against the model in lockstep, every bus cycle, every colour clock's pixel, every change of the sound level: our test cartridge for 60 frames, and a random stress program on fourteen images, every board, for 30 frames each. The board guess and name tags on images made for them. The whole system of `boards/a2600/a2600_sys.v` from the card, on SDRAM and on DDR3: eight images through the firmware's board rule (guessed or tagged), the pads' setup and the console switches, each in lockstep with the model from the moment it is switched on; the menu and back | The 2600's gateware is its model on far more than games do; the loader picks the right board ([a2600.md](a2600.md)) |
| The same, synthesised | `check-gate-a2600` | The 2600 machine's netlist on the test cartridge, 10 frames | |
| **Pad settings** | `check-settings` | The system as in `check-iop`: a pad set up on the Controllers screen by the bench, the mapping written to `PADS.CFG` on the card, read back at the next power-on, put back as made; the game sees the buttons as set | The Controllers screen, the settings file and the mapping from the wire to the machine ([usb.md](usb.md)) |
| **The I/O processor's core** | `check-zeitlos32` | The compressed-instruction expander against LLVM on all 49,152 16-bit parcels; Zeitlos's own test suite with the options off and on, at several memory latencies, directed and random programs | [zeitlos32-compressed.md](zeitlos32-compressed.md) |
| DDR3, both of the above | `check-ddr3` | `check-ddr3-eng` and `check-ddr3-sys` | |
| Documents | `check-docs` | Files the documents name | They exist |

## What the tests do not prove

- **That the test programs cover everything.** They are thorough where
  they look, and silent elsewhere: mid-frame register writes, most of
  what games do with scrolling, the sound's actual waveforms (only its
  counters and flags can be read back by a program). Games are the
  next witness.
- **The cartridge kinds without a test program.** UxROM and AxROM
  have none in the collection, MMC1 none of its own, and the 54
  mappers beyond 0-4 and 7 none at all: for those, model and gateware
  agree with each other and with the published descriptions, and that
  is all. A game is the first real test.
- **That model and gateware are right where no test program looks.**
  Both were written by the same hand; the gateware is nearly a
  transliteration of the model. A shared misreading there passes every
  comparison.
- **Interrupt timing of the plain 6502** outside the NES: the lockstep
  test compares our two halves only.
- **Writing to a real card.** The file system side is tested as hard
  as the benches allow; the card's side of a write (how long it stays busy,
  what it does when written to quickly) is the model's, and machboot's
  `sd_write`, which its card reader uses.
- **Anything a real card does that the model of one does not**: slow
  starts, cards that want more clocks, old cards that address bytes.
  The firmware's card code is machboot's, which has read real cards;
  the bench's card is the simplest one that follows the specification.
- **The SDRAM's real delays.** The model has the data sheet's minimum
  times as remembered, and none of the board's.
- **The DDR3's PHY.** No simulation here contains it: it is made of
  the ECP5's own cells. What stands in for it answers 15 cycles after
  a read command, as the PHY's code says it does, and has no pins.
  Whether the real one trains from our firmware, and whether it takes
  reads five cycles apart, is the board's to say
  ([ddr3.md](ddr3.md), "What only a board can say").
- **The DDR3 build as synthesised**: there is no gate-level run of
  it (the PHY again).
- **USB hubs.** machboot's code for them is in the firmware unchanged
  and no bench here has a hub.
- **Real USB devices**: the bench's two are well-behaved and
  written for the purpose. Zeitlos's notes are a list of what real ones did
  differently.
- **The small USB HID host** (the test bitstreams): compiled, never simulated (there is no USB
  device model here), as in Mach86.
- **Anything about pins**: the PLLs, the output cells, the monitors,
  the sound outputs. The test bitstreams
  ([getting-started.md](getting-started.md)) are for those.

## A test that found something

`check-gate` failed the first time: the colours came out nearly black.
The colour ROM (512 words of 24 bits) had become one block RAM in its
36-bit mode, which the block RAM model does not have; the netlist was
probably right and the model wrong, but "probably" is not what the
test is for. The ROM is now two of 12 bits, every block RAM is in a
mode the model covers, and the test passes. It costs one block RAM.

## What the test programs found

The first version of the NES passed every comparison between its own
two halves and failed 14 of the programs that need no sound unit: [nes.md](nes.md) lists what they found.
That is the measure of what comparing a model with gateware written
from it can and cannot show.

## Checking the checkers

Each harness was shown a fault on purpose and reported it: the NES's
vectors run with decimal mode on (4,732 of 10,000 ADCs wrong); a
sprite counter changed in the picture unit (the first differing
processor cycle named, with its line and dot).

The DDR3 benches earned their keep before they passed: the system
bench's count of refreshes owed showed that the first engine, which
refreshed only when nothing else was wanted, fell behind under the
memory test cartridge (one refresh every 8.3 us instead of 7.8; no
single gap long enough to notice). The second, which gives refreshes
their own slots, is the one described in [ddr3.md](ddr3.md). And the
stand-in for the picture unit in the engine's bench, written wrongly
at first (it kept an old address up while announcing a new one, which
the real one never does), made the engine read every block twice and
set a late mark: the mark works.
