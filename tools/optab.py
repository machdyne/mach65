#!/usr/bin/env python3
# mach65 -- the 8-bit core's opcode table, written out for the C model
# (model/m65_dec.h) and the gateware (rtl/cpu/m65/m65_dec.vh).
#
# Sources: MOS-PM (the instruction set and addressing modes), UNINT
# (the opcodes MOS did not document). docs/cleanroom.md has the names.
import sys

T = """
BRK imp|ORA izx|JAM imp|SLO izx|NOP zp |ORA zp |ASL zp |SLO zp |PHP imp|ORA imm|ASL acc|ANC imm|NOP abs|ORA abs|ASL abs|SLO abs
BPL rel|ORA izy|JAM imp|SLO izy|NOP zpx|ORA zpx|ASL zpx|SLO zpx|CLC imp|ORA aby|NOP imp|SLO aby|NOP abx|ORA abx|ASL abx|SLO abx
JSR jsr|AND izx|JAM imp|RLA izx|BIT zp |AND zp |ROL zp |RLA zp |PLP imp|AND imm|ROL acc|ANC imm|BIT abs|AND abs|ROL abs|RLA abs
BMI rel|AND izy|JAM imp|RLA izy|NOP zpx|AND zpx|ROL zpx|RLA zpx|SEC imp|AND aby|NOP imp|RLA aby|NOP abx|AND abx|ROL abx|RLA abx
RTI imp|EOR izx|JAM imp|SRE izx|NOP zp |EOR zp |LSR zp |SRE zp |PHA imp|EOR imm|LSR acc|ALR imm|JMP jmp|EOR abs|LSR abs|SRE abs
BVC rel|EOR izy|JAM imp|SRE izy|NOP zpx|EOR zpx|LSR zpx|SRE zpx|CLI imp|EOR aby|NOP imp|SRE aby|NOP abx|EOR abx|LSR abx|SRE abx
RTS imp|ADC izx|JAM imp|RRA izx|NOP zp |ADC zp |ROR zp |RRA zp |PLA imp|ADC imm|ROR acc|ARR imm|JMP ind|ADC abs|ROR abs|RRA abs
BVS rel|ADC izy|JAM imp|RRA izy|NOP zpx|ADC zpx|ROR zpx|RRA zpx|SEI imp|ADC aby|NOP imp|RRA aby|NOP abx|ADC abx|ROR abx|RRA abx
NOP imm|STA izx|NOP imm|SAX izx|STY zp |STA zp |STX zp |SAX zp |DEY imp|NOP imm|TXA imp|ANE imm|STY abs|STA abs|STX abs|SAX abs
BCC rel|STA izy|JAM imp|SHA izy|STY zpx|STA zpx|STX zpy|SAX zpy|TYA imp|STA aby|TXS imp|TAS aby|SHY abx|STA abx|SHX aby|SHA aby
LDY imm|LDA izx|LDX imm|LAX izx|LDY zp |LDA zp |LDX zp |LAX zp |TAY imp|LDA imm|TAX imp|LXA imm|LDY abs|LDA abs|LDX abs|LAX abs
BCS rel|LDA izy|JAM imp|LAX izy|LDY zpx|LDA zpx|LDX zpy|LAX zpy|CLV imp|LDA aby|TSX imp|LAS aby|LDY abx|LDA abx|LDX aby|LAX aby
CPY imm|CMP izx|NOP imm|DCP izx|CPY zp |CMP zp |DEC zp |DCP zp |INY imp|CMP imm|DEX imp|SBX imm|CPY abs|CMP abs|DEC abs|DCP abs
BNE rel|CMP izy|JAM imp|DCP izy|NOP zpx|CMP zpx|DEC zpx|DCP zpx|CLD imp|CMP aby|NOP imp|DCP aby|NOP abx|CMP abx|DEC abx|DCP abx
CPX imm|SBC izx|NOP imm|ISC izx|CPX zp |SBC zp |INC zp |ISC zp |INX imp|SBC imm|NOP imp|SBC imm|CPX abs|SBC abs|INC abs|ISC abs
BEQ rel|SBC izy|JAM imp|ISC izy|NOP zpx|SBC zpx|INC zpx|ISC zpx|SED imp|SBC aby|NOP imp|ISC aby|NOP abx|SBC abx|INC abx|ISC abx
"""
AMS = "imp acc imm zp zpx zpy abs abx aby izx izy rel jsr jmp ind".split()
# how an instruction uses its operand: read it, write it, or both
WR  = "STA STX STY SAX SHA SHX SHY TAS".split()
RMW = "ASL LSR ROL ROR INC DEC SLO RLA SRE RRA DCP ISC".split()
tab = [c.split() for r in T.strip().splitlines() for c in r.split("|")]
assert len(tab) == 256
ops = sorted(set(o for o, _ in tab))
# the branches share one operation; which flag and sense come from the opcode
ops = [o for o in ops if o not in "BPL BMI BVC BVS BCC BCS BNE BEQ".split()] + ["BR"]
def opn(o): return "BR" if o in "BPL BMI BVC BVS BCC BCS BNE BEQ".split() else o
def kind(o, a):
    if a in ("imp", "acc", "rel", "jsr", "jmp", "ind"): return 0
    if o in WR: return 2
    if o in RMW: return 3
    return 1                       # read

def c_out(f):
    f.write("/* made by tools/optab.py -- do not edit */\n")
    f.write("enum { " + ", ".join("AM_" + a.upper() for a in AMS) + " };\n")
    f.write("enum { " + ", ".join("OP_" + o for o in ops) + " };\n")
    f.write("static const unsigned char m65_dec[256][3] = {\n")
    for i, (o, a) in enumerate(tab):
        f.write("  {OP_%s, AM_%s, %d},%s" % (opn(o), a.upper(), kind(o, a), "\n" if i % 4 == 3 else ""))
    f.write("};\n")
    f.write("static const char *const m65_opname[256] = {\n")
    for i, (o, a) in enumerate(tab):
        f.write('  "%s %s",%s' % (o, a, "\n" if i % 8 == 7 else ""))
    f.write("};\n")

def v_out(f):
    f.write("// made by tools/optab.py -- do not edit\n")
    for i, a in enumerate(AMS): f.write("localparam [3:0] AM_%s = 4'd%d;\n" % (a.upper(), i))
    for i, o in enumerate(ops): f.write("localparam [6:0] OP_%s = 7'd%d;\n" % (o, i))
    f.write("// {operation, addressing mode, kind: 0 none 1 read 2 write 3 read-modify-write}\n")
    f.write("function [12:0] m65_dec;\n    input [7:0] ir;\n    begin\n        case (ir)\n")
    for i, (o, a) in enumerate(tab):
        f.write("        8'h%02x: m65_dec = {OP_%s, AM_%s, 2'd%d};\n" % (i, opn(o), a.upper(), kind(o, a)))
    f.write("        endcase\n    end\nendfunction\n")

if __name__ == "__main__":
    with open(sys.argv[1], "w") as f: c_out(f)
    with open(sys.argv[2], "w") as f: v_out(f)
