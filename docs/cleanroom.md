# Clean-room policy

Mach86's rule, unchanged (its `docs/cleanroom.md`): mach65 is written
from public descriptions of how the machines behave, not from other
people's implementations of them.

## The rule

A mach65 source file may be derived from:

1. **Manufacturer documentation**: data sheets, programming and
   hardware manuals, application notes, published standards.
2. **Descriptions of interfaces and behaviour**: what a register bit
   does, what the bus does in a cycle, when a flag is set.
3. **Observed behaviour**: what a real machine shows, and what an
   existing emulator does when run as a program (which includes test
   vectors made by running one).
4. **Zeitlos, Kakao, Mach86 and machboot**, which are ours ([reuse.md](reuse.md)).
5. **Permissively licensed code**, when it is vendored openly with its
   licence ([third-party.md](third-party.md)). That is reuse, not
   clean-room work, and it is labelled as such.

A mach65 source file may not be derived from:

- The source of another core for these processors or machines, in any
  language.
- The source of an emulator of them.
- The source or a disassembly of a manufacturer's ROM. This includes
  the ROM listings printed in manufacturers' manuals (Apple's
  reference manuals print theirs); the hardware chapters and the
  tables of entry points are fine.
- Tables extracted from a real chip or copied from an emulator (a
  colour palette, for instance), where a documented behaviour would do.

Running an emulator to compare results is allowed. Reading its source
to find out why it differs is not.

This holds for the ROMs and cartridges we write ourselves as much as
for the gateware ([roms.md](roms.md)).

## Provenance in each file

Every gateware, model, firmware and tool source file begins with a
comment that names what it was written from, by the short names below:

```
// Sources: MOS-HM (appendix A), UNINT, SST-65 (observed behaviour).
```

A file copied from Zeitlos, Kakao, Mach86 or machboot says so, or the README beside it does, and gives the commit.

## Sources

| Short name | Document | Used for |
|---|---|---|
| MOS-PM | MOS Technology, *MCS6500 Microcomputer Family Programming Manual* (1976) | The 6502's instructions, flags, decimal mode |
| MOS-HM | MOS Technology, *MCS6500 Microcomputer Family Hardware Manual* (1976), appendix A | What the bus does in each cycle of each addressing mode; interrupts and reset |
| UNINT | Published descriptions of the 6502's undocumented opcodes (the document known as *NMOS 6510 Unintended Opcodes*) | The opcodes MOS did not document, and decimal mode's flags |
| SST-65 | SingleStepTests, *65x02* (`nes6502` and `6502` sets; MIT licence). **Made by running an emulator, not captured from a chip** (its README): observed behaviour of the third kind | Checking every opcode with its bus cycles; settling the unstable opcodes' constant |
| WDC-816 | The Western Design Center, *W65C816S 8/16-bit Microprocessor* data sheet | The 65816's registers, modes and instructions, and its table of what the bus does in each cycle of each addressing mode | `model/m816.c`, `rtl/cpu/m816/`, `tools/m816uc.py` |
| SST-816 | SingleStepTests, *65816* (MIT licence): 20,000 tests an opcode with every bus cycle. **Made with an emulator, not captured from a chip**: observed behaviour of the third kind | Checking every opcode in both modes; where the data sheet leaves a cycle's address open, what the tests have is what the core does | `sim/vec816.c`, `sim/m816_vec.cpp`, `tools/vec816bin.py`, `tools/fetch_vectors.sh` |
| NESDEV-INT | The NESdev wiki's description of when the processor looks at its interrupt lines | Interrupt polling, the branch instructions' exception |
| NESDEV-CPU | The NESdev wiki's descriptions of the NES's memory map, its sprite DMA and its controller ports | `rtl/nes/nes.v`, the model |
| NESDEV-PPU | The NESdev wiki's descriptions of the picture unit: registers, rendering, scrolling, sprite evaluation, frame timing | `rtl/nes/nes_ppu.v`, the model, the test cartridge |
| NESDEV-APU | The NESdev wiki's descriptions of the sound unit: the channels, the frame counter's steps in processor cycles, the tables, the mixer's formulas | `rtl/nes/nes_apu.v`, `model/nes_apu.c`, `tools/mkapu.py` |
| NESDEV-DMA | The NESdev wiki's description of sprite DMA, the sample channel's DMA, and the two together | `rtl/nes/nes.v`, the model |
| NESDEV-MAP | The NESdev wiki's descriptions of the cartridge kinds numbered 0, 1, 2, 3, 4 and 7: their registers and what each bit switches. MMC1 and MMC3 were read against the wiki's pages; UxROM, CNROM and AxROM are from memory of them. Of the other 54, these were read from the wiki's pages (through a fetching tool's summaries): VRC2/VRC4, VRC IRQ, VRC6, FME-7, Namco 163, 206, 95, 210, mappers 16, 18, 32, 48, 64, 65, 67, 78, 80, 97, 185, MMC2; the simplest discrete boards (11, 66, 70, 87, 89, 93, 94, 140, 152, 180, 184, 71, 232, 79, 113, 146, 34, 75, 73, 82, 33, 85) and the less documented details (207's and 154's name tables, MMC4's latch ranges) are from memory of them. MMC5 (5), Sunsoft-4 (68), TQROM (119) and CPROM (13), and the Bandai EEPROM's register and read bit (16, 159), are from memory of the wiki's pages | `rtl/nes/nes_cart.v`, `model/nes_cart.h` |
| EEPROM-DS | The data sheets of the serial EEPROMs on Bandai's cartridges, the 24C02 (I2C) and Xicor's X24C01: start and stop, the device and address bytes, the acknowledges, page writes and sequential reads. **As remembered, not read off the sheets**; the X24C01's bit order is the least sure | `rtl/nes/nes_eeprom.v`, `model/nes_cart.h` (ee_*), `sim/eeprom_host.c`, `sim/eeprom_tb.v` |
| ELF-SPEC | The *System V ABI* / *Tool Interface Standard* description of the ELF file format: the file header and the program headers | `tools/elf2bin.py` (the firmware's flat image without llvm-objcopy) |
| SD-SPI | The SD Physical Layer Simplified Specification, chapter 7 (SPI mode): the commands and their answers | `sim/iop_tb.cpp`'s card (the firmware's `sd.c` is machboot's, written from the same) |
| FAT-SPEC | Microsoft's FAT specification: the boot sector, directory entries, the FAT16 chain | `tools/mkfatimg.py` |
| SDRAM-DS | Data sheets of 16-bit SDR SDRAMs (Winbond W9825G6KH, Micron MT48LC16M16A2): commands, the mode register, minimum times. **The figures are as remembered, not read off the sheets: check them against the part that is fitted** | `shell/rtl/sh_sdram.v`, `shell/rtl/sh_sdram2x.v`, `sim/sdram_model.h`, `sim/sdram2x_part.h` |
| SNESDEV | The SNESdev wiki (snes.nesdev.org), its pages *Timing*, *Memory map*, *MMIO registers*, *PPU registers* and *DMA registers*: the master clock and the processor's cycle lengths, the line and frame, the refresh, DMA's and HDMA's steps and their overheads, the registers and their bits, the backgrounds' and sprites' formats and priorities. Read through a fetching tool's summaries; written up in our own words in [snes.md](snes.md). **From memory of its pages**, not read for this: the SPC-700's instruction set (what each opcode does), the S-SMP's registers at F0h-FFh (the timers, the ports, the DSP's address and data, the boot program's switch), and the boot protocol the sound processor's boot program speaks; the cartridge header's fields (and which cartridge types have a battery); the S-DSP's registers and what each voice does (BRR blocks and their filters, pitch and its modulation, the envelope's ADSR and GAIN modes and the rate table, noise, echo with its eight-tap filter and feedback) — the order of its work inside a sample and the interpolation curve are our own (`tools/mkgauss.py`: a Gaussian of our choosing, not the chip's table); the windows', the sub screen's and colour maths' registers (W12SEL-WOBJLOG, TM-TSW, CGWSEL, CGADSUB, COLDATA) — where they leave an order open, our choice, written in snes.md | `model/snes.c`, `model/snes_ppu.c`, `model/snes_apu.c`, `model/snes_dsp.c`, `model/spc700.c`, `rtl/snes/`, `rtl/apu/`, `tools/mkgauss.py`, `tools/mkspctest.py`, `roms/snes/test/`, `tools/mkipl.py` (our own boot program, to the protocol), `shell/fw/main.c` (the header), `shell/rtl/sh_pad_snes.v` (the controller's bit order) |
| SST-SPC | SingleStepTests, *spc700* (MIT licence): 1,000 tests an opcode, registers, memory and every bus cycle (read, write, or internal). **Made with an emulator, not captured from a chip**: observed behaviour of the third kind. Where the instruction set says nothing of the bus, and for DIV's results when the quotient does not fit, and DAA's and DAS's, what the tests have is what the core does | `model/spc700.c`, `rtl/apu/spc700.v`, `tools/spcuc.py`, `sim/vecspc.c`, `sim/spc700_vec.cpp`, `tools/vecspcbin.py`, `tools/fetch_vectors.sh` |
| DDR3-DS | JEDEC's DDR3 standard (JESD79-3) and Micron's MT41K data sheets, **as Zeitlos's sources name and use them** (its controller, its model of the DRAM): the commands, tRCD, tRP, tRAS, tRC, tRTP, tCCD, tRFC, the refresh interval; and from memory, the allowance to put off eight refreshes. **Check that last one against the standard** | `shell/rtl/sh_ddr3mem.v`, `sim/ddr3_phy_model.v`, `sim/ddr3_phy_zmodel.v` |
| USB-HID | The USB HID usage tables (the keyboard page: the keys' numbers; Generic Desktop: X, Y, hat switch, direction pad; Button) and the *Device Class Definition for HID* 1.11 (the report descriptor's items, the HID descriptor, the class requests, the boot keyboard's report). **From memory of them** | `shell/rtl/sh_pad.v`, `shell/fw/hidpad.c`, `shell/fw/pads.c`, `sim/usbdev.h`, `sim/hidpad_host.c` |
| USB20 | *Universal Serial Bus Specification*, revision 2.0: chapter 7 (NRZI, bit stuffing, SYNC, EOP, the turnaround times), chapter 8 (packets, CRCs, transactions, toggles), chapter 9 (the standard requests and descriptors). **From memory**; the two CRCs were checked against the values of a captured packet that Zeitlos's sources quote | `sim/usbdev.h` (the gateware is Zeitlos's, the stack machboot's) |
| MAUSRUN | Zeitlos's mausrun (ours): `sw/apps/mausrun` and `sw/data/mausrun` at commit b62a74b -- the game's rules, physics, art, levels, colours | `roms/nes/mausrun/` |
| NESDEV-INES | The NESdev wiki's description of the iNES file header | Reading cartridge images |
| NES-TESTS | Other people's NES test programs (the collection `tools/fetch_testroms.sh` fetches), **run as programs**; of their sources only the notes on what a test expects and how it reports were read | Observed behaviour of the third kind: what a real NES does where the descriptions leave a cycle open ([nes.md](nes.md) lists what was settled this way) |
| NESDEV-NTSC | The NESdev wiki's description of the composite video signal: the levels in volts, the phases, the emphasis bits' attenuation | `tools/mkpalette.py` |
| NTSC-YIQ | The NTSC standard's matrix from luminance and colour difference to red, green and blue | `tools/mkpalette.py` |
| A26-FACTS | The Atari 2600 fact sheets of the `dbhq-uk/6502` repository (MIT licence), the folder docs/atari-2600/facts at commit `59a2d86` (15 October 2026): `tia.md`, `riot.md`, `bus.md`, `cartridge.md`, `region.md`, with their worked examples. **The repository is an emulator (in C#); only these documents were read.** Its code was removed from the copy unread. The sheets quote, section by section, the documents below, and say where those disagree | `model/a2600.c`, `rtl/a2600/`, `sim/a26_facts.c` (its worked examples are the cases), the loader's board rule |
| SPG | Steve Wright, *Stella Programmer's Guide*, Atari, 1979 (the 1993 reconstruction), through A26-FACTS | The TIA's and the RIOT's registers, the frame, the test cartridge |
| TOWERS | Andrew Towers, *Atari 2600 TIA Hardware Notes*, v1.0, 2003, written from the TIA-1A schematics; through A26-FACTS | The objects' counters, their start decodes and delays, HMOVE |
| MOTT-1998 | Bradford W. Mott's measurements of HMOVE written late in the line, Stella mailing list, April 1998; through A26-FACTS | The extra clocks for every HMOVE value at every cycle |
| 6532-DS | MOS Technology's *6532* data sheets (1977, 1981) and Rockwell's timer note, through A26-FACTS | The RIOT: ports, timer, PA7 |
| HORTON | Kevin Horton, *Cart Information*, V6.00, 1997 (atariage.com/2600/programming/bankswitch_sizes.txt); the boards' patents (US 4,368,515, US 4,485,457). Through A26-FACTS for F8 to FA; **read directly** too, through a fetching tool's summaries (it would not give the text whole), for E0, E7, 3F, F0: where the two summaries or Horton's own key and text differed, the arithmetic of the hotspots settled it (a26_board.h's notes) | The boards and their hotspots, the Superchip, FA; E0, E7, 3F, F0 |
| 2K6SPECS | Martin Korth, *Atari 2600 Specifications* (problemkaputt.de/2k6specs.htm); through A26-FACTS, and directly (the same way) for 3F's register and power-on bank and E7's fixed 2 KB | Cross-checks of the above; 3F |
| JIGO-DOC | The jigo2600 project's written analyses of the TIA schematics (`doc/TIA_*.md`, BSD-2-Clause): the project is an emulator, and of it the fact sheets read only these documents; through A26-FACTS | The sound's polynomial counters and dividers, the objects' pixel timing |
| BALL-2003 | Eric Ball's derivation of the 2600's colours from the schematics and the video standard, Stella mailing list, December 2003; through A26-FACTS | `tools/mka26pal.py` |
| RISCV-C | *The RISC-V Instruction Set Manual*, Volume I, the "C" (compressed) extension: the RVC opcode map, the expansions, the HINTs and reserved encodings. **From memory, checked against LLVM's own tables on every encoding** | `shell/ext/zeitlos/zeitlos32_cexp.v` (adapted from Kakao's), the test generator's table, `sim/zeitlos32c/` |
| ECP5-PLL | Lattice, *ECP5 and ECP5-5G sysCLOCK PLL/DLL Design and Usage Guide* (TN1263) and the family data sheet's PLL limits | `shell/rtl/sh_pll_ecp5.v`, `tools/pllfind.py` |
| VESA-DMT | VESA, *Display Monitor Timing*: 640 x 480 at 60 Hz | The display timing mach65 departs from |
| DVI-1.0 | *Digital Visual Interface*, revision 1.0 | The 25 MHz lower limit; the encoder is Mach86's |
| PT8211 | Princeton Technology, *PT8211 16-bit digital to analog converter* data sheet | The DAC's three wires (`shell/rtl/sh_audio.v`; the framing is Mach86's) |

## Who wrote it, and what that means

mach65 was written by an AI model (Claude) working from what it knows
of the documents above and from those it read; it did not open another
implementation while doing so, and nothing was copied in. (It read
test programs' notes and the assembly around their test
cases, to learn what each expects; test programs are not
implementations of the machine.) A model of that kind has read a
great deal in training and cannot name its sources the way a person in
a clean room can. If that matters for a use of mach65, the file
headers say what each file should be checkable against.

The Atari 2600 was written from the fact sheets above,
which are a second-hand description: their authors read the primary
documents and quote them. They belong to an emulator project, and two
of the documents they draw on come from emulator projects too (jigo2600's
analyses; a waveform guide computed from an emulator, used there only
as a cross-check). That is further from the primary documents than
the NES went (the NESdev wiki is also a description, but not a
project's own); it is named here so that it can be judged. No code of
either project was read.

## Patents and names

The machines were introduced between 1977 and 1990; patents of that
age have expired. "mach65" is our own name. The makers' names (NES,
Atari, Apple, PC Engine, TurboGrafx-16, SNES) say what a machine is
compatible with, in documents, menus and file names, and are never a
product name or a logo of ours.
