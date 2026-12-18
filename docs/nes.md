# The NES

`rtl/nes/nes.v` (the machine), `rtl/nes/nes_ppu.v` (the picture unit),
`rtl/nes/nes_apu.v` (the sound unit) and `rtl/nes/nes_cart.v` (the
cartridge's logic); models `model/nes.c` and
`model/nes_apu.c`. NTSC timing: 341 dots a line, 262 lines a frame,
three dots a processor cycle, every other frame a dot shorter while
the picture is on.

## What is there

| | |
|---|---|
| Processor | m65 without decimal mode ([m65.md](m65.md)) |
| Memory | 2 KB, mirrored to 1FFFh; where nothing answers, the bus keeps its last byte |
| Picture unit | The eight registers; background with fine scrolling in both directions and both mirrorings; 64 sprites, eight a line, 8 x 8 and 8 x 16, flipped either way, in front of or behind the background; the search for a line's sprites a byte at a time, with the real unit's mistaken overflow flag; sprite 0's hit; the left column's masks; greyscale and emphasis bits; the 32 palette entries with their mirrors; the read buffer and its delay; the register latch and its decay; NMI at the frame's end with its races; the short frame |
| Sound unit | Two pulse channels with envelope, sweep and length counter; triangle with its linear counter; noise; the sample channel (DMC) with its interrupt; the frame counter in both modes with its interrupt; the non-linear mixer |
| DMA | Sprite DMA (513 or 514 cycles); the sample channel's (the processor stopped at a read, which is repeated); the two at once |
| Controllers | Two standard pads, from USB keyboards and pads ([usb.md](usb.md)) |
| Cartridge | 60 kinds, below; up to 512 KB of program and 256 KB of patterns; patterns in ROM or in 8 KB of RAM; 8 KB of memory at 6000h if wanted. Which kind, and its sizes, are inputs to the machine, not build options: one bitstream takes any of them |
| Reset | Power-on, and the reset button as a line of its own |
| Off | An input that leaves the machine as without power while its picture unit goes on counting dots and lines, for a shell that shows a menu meanwhile; switched on again it starts at the beginning of an even frame, as at power-on ([shell.md](shell.md)) |

## Cartridges

The number is the one in a cartridge image's header (iNES).

| | Kind | What it switches | How it is tested |
|---|---|---|---|
| 0 | none (NROM) | nothing | most of the test programs; games on a board |
| 1 | MMC1 | program in 16 or 32 KB, patterns in 4 or 8 KB, the name tables' layout, the memory at 6000h on and off; 512 KB programs by the pattern register's bit 4 | 9 test programs of the machine that are on such a cartridge and switch banks to run; nothing tests the MMC1 itself |
| 2 | UxROM | program in 16 KB | one demonstration program runs, model and gateware alike; **no test program** |
| 3 | CNROM | patterns in 8 KB | 2 test programs on such a cartridge |
| 4 | MMC3 | program in 8 KB, patterns in 1 and 2 KB, the name tables' layout; **a line counter with an interrupt** | 15 test programs of the counter itself: what clocks it, to the dot |
| 7 | AxROM | program in 32 KB, one name table or the other | one demonstration program runs, model and gateware alike; **no test program** |

And 58 more (`model/nes_cart.h` says what each does;
`rtl/nes/nes_cart.v` is the same in gateware):

| | Mappers |
|---|---|
| Nintendo | 5 MMC5 (below); 9 MMC2, 10 MMC4 (patterns switched by the picture unit's own fetches of tiles FDh and FEh); 118 TxSROM (MMC3 with the name tables from the patterns' bank); 119 TQROM (MMC3 with 8 KB of pattern RAM beside the ROM, by bank bit 6); 13 CPROM (16 KB of pattern RAM, **Mozart ML2 only**) |
| Konami | 21, 22, 23, 25 VRC2 and VRC4; 24, 26 VRC6; 85 VRC7; 73 VRC3; 75 VRC1 |
| Namco | 206 (Namco 108) and its boards 76, 88, 95, 154; 19 Namco 163; 210 Namco 175 and 340 |
| Sunsoft | 69 FME-7, 68 Sunsoft-4, 67 Sunsoft-3, 89 and 93 Sunsoft-2, 184 Sunsoft-1 |
| Bandai | 16, 153, 159 FCG and LZ93D50, with the serial EEPROM where there is one (below) |
| Taito | 33 TC0190, 48 TC0690, 80 and 207 X1-005, 82 X1-017 |
| Irem | 32 G-101, 65 H3001, 78, 97 |
| Jaleco | 18 SS88006, 87, 140 |
| Tengen | 64 and 158 RAMBO-1 |
| One register or two | 11 Color Dreams, 66 GxROM, 34 BNROM and NINA-001, 70, 152, 94, 180, 185; 71 and 232 Camerica; 79, 113, 146 AVE NINA-03/06 |

Their counters: the cycle counters (VRC, FME-7, Bandai, Jaleco, Irem,
Sunsoft-3, Namco 163, VRC3), the line counters of TC0690 and RAMBO-1
(with their delay, and RAMBO-1's cycle mode), MMC2/MMC4's latches.
Where an image's header does not say which board of a mapper it is
(NES 2.0's submapper is read), the guesses the descriptions suggest:
mapper 34 is NINA-001 if it has more than 8 KB of patterns; 78 is Holy
Diver's board if the header's "four screens" bit is set; 210 is the
Namco 175 if the header says battery; 185's patterns are off for the
first two reads of 2007h; 16 answers at both 6000h and 8000h.

**MMC5** (mapper 5): the four program and pattern bank modes, 8 KB
of its RAM (at 6000h and in the program banks, with the two-register
write protection), the separate pattern banks of 8x16 sprites, the
name-table map with the fill tile and ExRAM as a name table, ExRAM's
four modes with extended attributes (a bank and a palette per tile),
the vertical split, the line counter with its interrupt and in-frame
flag, and the multiplier. Not there: its sound (the two pulse channels
and the PCM), RAM over 8 KB (the KOEI games' 32 and 64 KB), and the
timer of the later boards. Patterns up to 256 KB, programs up to
512 KB.

**Bandai's EEPROM**: mapper 159 and mapper 16 with submapper 0 or 5
have the serial EEPROM, an X24C01 (128 bytes) on 159 and a 24C02
(256 bytes) on 16; its bytes are the save, kept on the card as a
battery's RAM is, whatever the header says. The 24C02 sends a byte's
bits from the top, as the data sheet has it; the X24C01's order
(from the bottom) is from memory of its data sheet, not checked
against one (`make check-eeprom` drives both, model and gateware).

**Sunsoft-4** (mapper 68): the program and pattern banks and the
mirroring; not the name tables from the pattern ROM (After Burner
uses them), which would need main memory read for name tables too.
**CPROM** (13) needs 16 KB of pattern RAM, which only Mozart ML2's
build has; Lakritz refuses the image.

**How they are tested**: every one of them runs a program of random
writes and reads to the cartridge's addresses, with the picture on
and interrupts allowed, model against gateware, every processor cycle
and every dot of 60 frames (`make check-maps`: `roms/nes/mapstress`,
`tools/nesmaps.py`, 66 images); on the DDR3 boards' early pattern
address too, which must name the block the picture unit then reads. That proves the gateware is the model.
**What proves the model is the cartridges** is only that it was
written from their published descriptions (the NESdev wiki's pages);
**no game on these mappers has been tried yet**, and no test program
for them was at hand.

The header of an image is read plainly, with two allowances
(`nes_header_mapper` in the model; the firmware and
`tools/nes2cart.py` do the same): an old image with a dumping tool's
name in its last bytes has only the low half of the kind's number;
a header in the later format (NES 2.0) is taken if it says nothing the
old format could not, but for its submapper, which is used.

By the usual counts of the NES's library, mappers 0-4 and 7 cover about
four-fifths of the licensed games, and the others above most of the
rest. Games have run on a board (Super Mario Bros. on Mozart ML2); see
[getting-started.md](getting-started.md).

What is not the real thing about them:

- **MMC1**: a write with bit 7 set (a reset of the shift register)
  counts even in a cycle right after another write. Its power-on state is not defined by the
  description; here it starts with the last bank at C000h.
- **MMC3 counts as one kind of chip does** (the kind the test
  programs call "revision B" or plain MMC3: at 0 it reloads and asks
  for an interrupt again). The other kind (`6-MMC3_alt`,
  `5.MMC3_rev_A`) and the MMC6 (`6-MMC6`) count differently at one
  point; those three programs fail, as they do on a console with the
  first kind of chip. Its register that protects the memory at 6000h
  is not kept: the memory is always there and writable.
- **Bus conflicts** of UxROM, CNROM and AxROM cartridges are not
  there: the byte written is the byte taken, whatever the ROM holds at
  that address.
- **MMC1's larger boards** with 16 or 32 KB of memory at 6000h are
  not there (8 KB only).
- Sizes are powers of two. Four-screen cartridges (but mapper 78's
  board) and images with a trainer are refused.
- Of the newer mappers: no sound of their own (VRC6, VRC7, Namco 163,
  Sunsoft 5B, MMC5: the Famicom's cartridges only); no name tables
  from ROM where the chip allows it (Namco 163, VRC6, Sunsoft-4); no
  Namco 163 sound memory at 4800h. The bus conflicts of the discrete
  boards are not there either.
- Memory at 6000h: from the card it is always there and writable,
  whatever the image's header says, and **kept on the card if the
  header says there is a battery** ([shell.md](shell.md)); it is
  empty at each start otherwise. Built into block RAM, it is there for
  MMC1, MMC3 and images that say they have a battery, and not kept.

## What is not there

- **Other mappers**: multicarts and the rarer boards; the Famicom
  Disk System. MMC5 with more than 8 KB of RAM.
- **PAL** timing.
- The Famicom's extras (expansion sound, the disk system, the microphone).

## Tested against other people's programs

135 test programs written by others, which report their own verdict,
pass on the model (`make check-testroms`), and the gateware agrees
with the model on every processor cycle, sound sample and picture dot
of each (`make check-nes-all`: about 1.4 billion processor cycles
compared; [verification.md](verification.md)). The list is `tests/nes-testroms.txt`:

| What | Programs |
|---|---|
| Every instruction, documented or not; dummy reads and writes | `instr_test-v5` (16), `instr_misc` (4), `cpu_dummy_writes` (2), `cpu_exec_space` (2) |
| Instruction and branch timing | `instr_timing` (2), `cpu_timing_test6`, `branch_timing_tests` (3) |
| Interrupts: latency, NMI against BRK and IRQ, IRQ around DMA, the branch exception | `cpu_interrupts_v2` (5) |
| Reset | `cpu_reset` (2), `apu_reset` (6) |
| The frame's end: flag and NMI to the dot, their races, the short frame | `ppu_vbl_nmi` (10), `vbl_nmi_timing` (7) |
| Picture unit memory, palette, sprite memory, the register latch | `blargg_ppu_tests` (4 of 5), `ppu_open_bus`, `oam_read`, `oam_stress` |
| Sprite 0's hit, the overflow flag | `sprite_hit_tests` (11), `sprite_overflow_tests` (5) |
| Sound: length counters, frame counter and its interrupt to the cycle, the sample channel | `blargg_apu_2005` (11), `apu_test` (8) |
| DMA: the sample channel's during reads, and during sprite DMA | `dmc_dma_during_read4` (5), `sprdma_and_dmc_dma` (2) |
| MMC3's line counter: what clocks it, reloading, the interrupt to the dot with patterns laid out either way | `mmc3_test_2` (5 of 6), `mmc3_test` (5 of 6), `mmc3_irq_tests` (5 of 6) |
| The whole sets above as one program each, on MMC1 and CNROM cartridges | `instr_test-v5` (2), `instr_test-v3` (2), `instr_misc`, `instr_timing`, `ppu_vbl_nmi`, `apu_test`, `read_joy3`, `cpu_dummy_reads`, `ppu_read_buffer` |

Not on the list: `power_up_palette` (it expects the palette one
particular console happened to power up with); the three MMC3
programs for other chips; `cpu_interrupts_v2`'s all-in-one image (80
KB of program, not a power of two; its five parts are on the list);
programs for other mappers; and those whose result is to be heard or
seen, not reported.

What these programs found that the descriptions had not made clear:

- An NMI is seen by the processor a dot earlier than first written:
  the line is looked at after the cycle's third dot and after the
  cycle's own access, not before.
- The sprite search took a dot a sprite; the real one takes two or
  eight, which is when the overflow flag is set. A sprite at Y = 255
  was found on lines 0 to 6.
- The register latch never decayed.
- Opcode ABh: a NES's processor shows the constant FFh where the
  single-step tests have EEh. It is a parameter now.

## Settled by test programs, not by documents

Where the descriptions leave a cycle or a parity open, these were set
so that the programs pass. They are the first places to look if a
game misbehaves:

- The frame counter's steps relative to a write to 4017h, and its
  state at power-on and after reset.
- Which of a pair of cycles is DMA's "get" cycle; the cycle the sample
  channel's timer starts on; how long after a write to 4015h the first
  fetch waits.
- That an interrupt arriving during sprite DMA waits for the
  instruction after the DMA, not the one before.
- The read buffer's delay of three dots.
- MMC3: that a rise of address line 12 counts only after the line was
  low at the end of **four** processor cycles (three, the figure
  usually given, makes the nine dots between one line's last
  background fetch and the next line's first count as a second clock
  a line when the background's patterns are in the upper half); and
  that the processor sees the request in the cycle whose last dot
  made it.

## Where it is still not the real thing

Model and gateware agree on all of these; a real NES differs.

- **The sprite search starts at the first sprite**, whatever the
  sprite address register holds; and what the eight slots hold between
  the search and the fetch is not readable as on the real unit.
- **Writes to the registers while the picture is drawn** take effect
  at the dot after the access; the real unit delays some by a few dots,
  and a write to the data port then changes the scroll in a known odd
  way that is not reproduced.
- **The registers ignore nothing after power-on**; the real unit
  ignores some writes for about a frame.
- **Processor and picture unit start aligned one way** of the four a
  real NES can power up in.
- **The triangle at periods too short to hear** is not silenced.
- **The sample channel's fetch landing on a write cycle** waits for
  the next read; the real unit's one-cycle variations there are not
  all reproduced.

## Time

A dot is the unit. Of a processor cycle's three dots, the processor's
access to a register of the picture unit falls together with the
third: what it reads is the state before that dot, and what it writes
counts from the dot after, winning over what that dot itself would
have set. The sound unit works in whole processor cycles the same way.
The model's `raw_cycle()` and the gateware's `reg_cs` say the same
thing.

## Colours

The picture unit puts out a colour number (6 bits) and the emphasis
bits (3). `tools/mkpalette.py` turns the 512 combinations into red,
green and blue by decoding the composite signal a NES would make of
them, from its published levels and phases; nothing is copied from an
emulator's palette. Televisions differed; so will opinions about the
result. The hue offset in that file is the tint knob.

## Sound

The sound unit puts out one 16-bit sample a processor cycle
(1,789,773 a second), mixed as the real unit's two resistor ladders
mix (`tools/mkapu.py` makes the two tables). The NES's own filters
after the mixer are not modelled; the shell takes the sample from
there ([shell.md](shell.md)).
