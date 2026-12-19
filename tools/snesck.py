#!/usr/bin/env python3
# mach65 -- put an SNES image's checksum and its complement in its header.
#
#   snesck.py image.sfc [header offset, default 7FC0h]
#
# The checksum is the sum of every byte, as 16 bits, with the four
# bytes it lives in counted as FFh FFh 00h 00h.
# Sources: SNESDEV (the cartridge header).
import sys
p = sys.argv[1]
at = int(sys.argv[2], 0) if len(sys.argv) > 2 else 0x7FC0
b = bytearray(open(p, "rb").read())
b[at + 0x1C:at + 0x20] = b"\xff\xff\x00\x00"
ck = sum(b) & 0xFFFF
b[at + 0x1C:at + 0x20] = bytes([~ck & 0xFF, (~ck >> 8) & 0xFF, ck & 0xFF, ck >> 8])
open(p, "wb").write(b)
