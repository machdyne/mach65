#!/usr/bin/env python3
# mach65 -- the test cartridge's program for the sound processor
# (roms/snes/test/test.s loads it at 0200h by the boot protocol):
#
#   - 12 x 13 by MUL into port 1, 1234h / 56h by DIV into ports 2-3,
#     5Ah into port 0: the main processor checks them;
#   - when it answers A5h: the DSP set up from a table and all eight
#     voices keyed on: 0 a square wave of one looping BRR block (500 Hz,
#     with echo), 1 noise with a quick attack and decay, 2 the square
#     wave with its pitch modulated by voice 1's output and a GAIN that
#     bends up, 3 a one-shot sample of three blocks (every filter, large
#     shifts) that ends, 4-7 GAIN's other modes and ADSR with release;
#     the echo with all eight taps;
#   - then for ever: timer 0's count (1 kHz) into ports 2-3, voice 0's
#     envelope (ENVX) into port 1, ENDX into port 0 (cleared now and
#     then); every 256 ms voices 3, 6 and 7 keyed off, then on again, and
#     voices 4 and 5 switched between GAIN modes.
#
#   mkspctest.py out.bin
#
# Its own code; a two-pass assembler of the instructions it uses.
# Sources: SNESDEV (the SPC-700's instructions, the DSP's registers,
# BRR), as model/snes_dsp.c has them.
import sys

ORG = 0x0200
DIR = 0x0300                    # the sample directory
BRR = 0x0310                    # one block: a square wave, looping
BRR2 = 0x0320                   # three blocks, one-shot
TABLE = 0x0340                  # DSP register, value pairs

def dsp_table():
    t = [
        (0x6C, 0x30),           # FLG: out of reset, echo writes still off while it is set up
        (0x5D, DIR >> 8),       # DIR
        (0x6D, 0x60), (0x7D, 0x01),     # ESA 6000h, EDL 2 KB
        (0x0D, 0x40),           # EFB
        (0x0F, 0x40), (0x1F, 0x10), (0x2F, 0xF0), (0x3F, 0x08),     # FIR: all eight taps
        (0x4F, 0x00), (0x5F, 0xF8), (0x6F, 0x04), (0x7F, 0x02),
        (0x4D, 0x09),           # EON: voices 0, 3
        (0x2D, 0x04),           # PMON: voice 2 by voice 1
        (0x3D, 0x02),           # NON: voice 1
        (0x0C, 0x60), (0x1C, 0x60),     # MVOL
        (0x2C, 0x30), (0x3C, 0x30),     # EVOL
        # voice 0: the square, ADSR: fast attack, no decay to speak of
        (0x00, 0x30), (0x01, 0x30), (0x02, 0x00), (0x03, 0x04), (0x04, 0x00), (0x05, 0x8F), (0x06, 0xE0),
        # voice 1: noise, ADSR: attack 15, decay 7, sustain level 0, rate 0
        (0x10, 0x20), (0x11, 0x20), (0x12, 0x00), (0x13, 0x10), (0x14, 0x00), (0x15, 0xFF), (0x16, 0x00),
        # voice 2: the square again, GAIN bent increase (rate 12)
        (0x20, 0x20), (0x21, 0x20), (0x22, 0x00), (0x23, 0x06), (0x24, 0x00), (0x25, 0x00), (0x27, 0xEC),
        # voice 3: the one-shot sample, ADSR, right volume negative
        (0x30, 0x20), (0x31, 0xE0), (0x32, 0x00), (0x33, 0x08), (0x34, 0x01), (0x35, 0x8A), (0x36, 0x2F),
        # voice 4: GAIN direct (and exponential decrease, by turns)
        (0x40, 0x18), (0x41, 0x18), (0x42, 0x00), (0x43, 0x03), (0x44, 0x00), (0x45, 0x00), (0x47, 0x50),
        # voice 5: GAIN linear increase (and linear decrease, by turns)
        (0x50, 0x18), (0x51, 0x18), (0x52, 0x55), (0x53, 0x05), (0x54, 0x00), (0x55, 0x00), (0x57, 0xC8),
        # voice 6: GAIN bent increase, fast
        (0x60, 0x18), (0x61, 0x18), (0x62, 0x00), (0x63, 0x02), (0x64, 0x01), (0x65, 0x00), (0x67, 0xFA),
        # voice 7: ADSR, attack 15, decay 7, sustain level 7, rate 5; keyed off and on
        (0x70, 0x18), (0x71, 0x18), (0x72, 0xAB), (0x73, 0x09), (0x74, 0x00), (0x75, 0xFF), (0x76, 0xE5),
        (0x6C, 0x10),           # FLG: echo writes on, noise rate 16
        (0x4C, 0xFF),           # KON: all eight
    ]
    return t

PROG = [
    (None, [0x8D, 0x0C]),               # MOV Y,#12
    (None, [0xE8, 0x0D]),               # MOV A,#13
    (None, [0xCF]),                     # MUL YA
    (None, [0xC4, 0xF5]),               # MOV F5h,A
    (None, [0x8D, 0x12]),               # MOV Y,#12h
    (None, [0xE8, 0x34]),               # MOV A,#34h
    (None, [0xCD, 0x56]),               # MOV X,#56h
    (None, [0x9E]),                     # DIV YA,X
    (None, [0xC4, 0xF6]),               # MOV F6h,A
    (None, [0xCB, 0xF7]),               # MOV F7h,Y
    (None, [0x8F, 0x08, 0xFA]),         # MOV FAh,#8: timer 0, 1 kHz
    (None, [0x8F, 0x81, 0xF1]),         # MOV F1h,#81h
    (None, [0x8F, 0x00, 0x10]),         # MOV 10h,#0
    (None, [0x8F, 0x00, 0x11]),         # MOV 11h,#0
    (None, [0x8F, 0x00, 0x12]),         # MOV 12h,#0
    (None, [0x8F, 0x5A, 0xF4]),         # MOV F4h,#5Ah: done
    ("wait", [0x78, 0xA5, 0xF4]),       # CMP F4h,#A5h
    (None, [0xD0, ("rel", "wait")]),    # BNE wait
    (None, [0xCD, 0x00]),               # MOV X,#0
    ("set", [0xF5, ("lo", "table"), ("hi", "table")]),     # MOV A,!table+X
    (None, [0xC4, 0xF2]),               # MOV F2h,A
    (None, [0x3D]),                     # INC X
    (None, [0xF5, ("lo", "table"), ("hi", "table")]),      # MOV A,!table+X
    (None, [0xC4, 0xF3]),               # MOV F3h,A
    (None, [0x3D]),                     # INC X
    (None, [0xC8, ("n", None)]),        # CMP X,#entries*2
    (None, [0xD0, ("rel", "set")]),     # BNE set
    ("loop", [0xE4, 0xFD]),             # MOV A,FDh
    (None, [0x60]),                     # CLRC
    (None, [0x84, 0x10]),               # ADC A,10h
    (None, [0xC4, 0x10]),               # MOV 10h,A
    (None, [0xE8, 0x00]),               # MOV A,#0
    (None, [0x84, 0x11]),               # ADC A,11h
    (None, [0xC4, 0x11]),               # MOV 11h,A
    (None, [0xFA, 0x10, 0xF6]),         # MOV F6h,10h
    (None, [0xFA, 0x11, 0xF7]),         # MOV F7h,11h
    (None, [0x8F, 0x08, 0xF2]),         # MOV F2h,#08h: ENVX of voice 0
    (None, [0xFA, 0xF3, 0xF5]),         # MOV F5h,F3h
    (None, [0x8F, 0x7C, 0xF2]),         # MOV F2h,#7Ch: ENDX
    (None, [0xFA, 0xF3, 0xF4]),         # MOV F4h,F3h
    (None, [0xE4, 0x10]),               # MOV A,10h: every 256 ms
    (None, [0x28, 0x80]),               # AND A,#80h
    (None, [0x64, 0x12]),               # CMP A,12h
    (None, [0xF0, ("rel", "loop")]),    # BEQ loop
    (None, [0xC4, 0x12]),               # MOV 12h,A
    (None, [0x8F, 0x00, 0xF3]),         # MOV F3h,#0: ENDX cleared (F2h is still 7Ch)
    (None, [0x68, 0x00]),               # CMP A,#0
    (None, [0xF0, ("rel", "off")]),     # BEQ off
    (None, [0x8F, 0x5C, 0xF2]),         # on: KOFF none
    (None, [0x8F, 0x00, 0xF3]),
    (None, [0x8F, 0x47, 0xF2]),         # voice 4: GAIN direct
    (None, [0x8F, 0x7F, 0xF3]),
    (None, [0x8F, 0x57, 0xF2]),         # voice 5: GAIN linear increase
    (None, [0x8F, 0xC8, 0xF3]),
    (None, [0x8F, 0x4C, 0xF2]),         # KON voices 3, 6, 7
    (None, [0x8F, 0xC8, 0xF3]),
    (None, [0x2F, ("rel", "loop")]),    # BRA loop
    ("off", [0x8F, 0x5C, 0xF2]),        # off: KOFF voices 3, 6, 7
    (None, [0x8F, 0xC8, 0xF3]),
    (None, [0x8F, 0x47, 0xF2]),         # voice 4: GAIN exponential decrease, rate 28
    (None, [0x8F, 0xBC, 0xF3]),
    (None, [0x8F, 0x57, 0xF2]),         # voice 5: GAIN linear decrease, rate 26
    (None, [0x8F, 0x9A, 0xF3]),
    (None, [0x2F, ("rel", "loop")]),    # BRA loop
]

tab = dsp_table()
labels, pc = {"table": TABLE}, ORG
for lab, bs in PROG:
    if lab: labels[lab] = pc
    pc += len(bs)
assert pc <= DIR, hex(pc)
img = bytearray(TABLE + 2 * len(tab) - ORG)
pc = ORG
for lab, bs in PROG:
    for k, b in enumerate(bs):
        if isinstance(b, tuple):
            kind, l = b
            if kind == "rel":
                off = labels[l] - (pc + len(bs))
                assert -128 <= off < 128
                b = off & 0xff
            elif kind == "lo": b = labels[l] & 0xff
            elif kind == "hi": b = labels[l] >> 8
            else: b = 2 * len(tab)
        img[pc - ORG + k] = b
    pc += len(bs)
# the directory: sample 0 starts and loops at BRR
img[DIR - ORG:DIR - ORG + 8] = bytes([BRR & 0xff, BRR >> 8, BRR & 0xff, BRR >> 8,
                                      BRR2 & 0xff, BRR2 >> 8, BRR2 & 0xff, BRR2 >> 8])
# one block: shift 11, filter 0, loop and end; eight of +7, eight of -8
img[BRR - ORG:BRR - ORG + 9] = bytes([0xB3, 0x77, 0x77, 0x77, 0x77, 0x88, 0x88, 0x88, 0x88])
# three blocks of the same made-up nibbles: shift 9 filter 1, shift 13 filter 2,
# shift 7 filter 3 and the end (no loop)
nib = bytes([0x17, 0xF3, 0x5A, 0xC2, 0x6E, 0x91, 0x0B, 0x84])
blocks = bytes([0x94]) + nib + bytes([0xD8]) + nib + bytes([0x7D]) + nib
img[BRR2 - ORG:BRR2 - ORG + 27] = blocks
for i, (r, v) in enumerate(tab):
    img[TABLE - ORG + 2 * i] = r
    img[TABLE - ORG + 2 * i + 1] = v
open(sys.argv[1], "wb").write(img)
print("%d bytes" % len(img))
