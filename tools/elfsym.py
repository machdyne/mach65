#!/usr/bin/env python3
# mach65 -- a symbol's value from a 32-bit little-endian ELF file (the
# firmware's): elfsym.py file.elf name
# Sources: ELF-SPEC (the file header, section headers, the symbol table).
import struct, sys
d = open(sys.argv[1], 'rb').read()
shoff, = struct.unpack_from('<I', d, 0x20)
shentsize, shnum = struct.unpack_from('<HH', d, 0x2e)
secs = [struct.unpack_from('<IIIIIIIIII', d, shoff + i * shentsize) for i in range(shnum)]
for s in secs:
    if s[1] == 2:                       # SHT_SYMTAB
        strtab = secs[s[6]]
        for o in range(s[4], s[4] + s[5], 16):
            name, value = struct.unpack_from('<II', d, o)
            n = d[strtab[4] + name:d.index(b'\0', strtab[4] + name)].decode()
            if n == sys.argv[2]:
                print(value)
                sys.exit(0)
sys.exit("%s: no %s" % (sys.argv[1], sys.argv[2]))
