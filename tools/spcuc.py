#!/usr/bin/env python3
# mach65 -- the SPC700 core's microcode: writes rtl/apu/spc700_uc.vh.
#
#   spcuc.py out.vh
#
# One micro-op is one bus cycle after the opcode fetch: read, write or
# internal; where the address comes from; whether PC steps on; where a
# byte read goes; what a write writes; what happens to SP. A branch's
# offset fetch may say "skip": if the branch is not taken the two
# internal cycles after it do not happen. Each opcode's list ends with
# END, which is not a cycle: the instruction's own effect (in
# spc700.v) happens there.
#
# The lists are those of model/spc700.c, cycle for cycle; that model
# passes the single-step tests (SST-SPC).
# Sources: SNESDEV (the instruction set), SST-SPC.
import sys

BUS = ["RD", "WR", "IO"]
ADDR = ["PC", "DPT", "DPT1", "DPU", "DPTX", "DPTX1", "DPTY", "DPX", "DPY", "ABS", "ABSX",
        "ABSX1", "ABSY", "M13", "PTR", "PTRY", "STK", "STKP", "VEC", "VEC1"]
LAT = ["NONE", "T", "U", "D", "D2", "EAL", "EAH"]
WSRC = ["A", "X", "Y", "PCL", "PCH", "PSW", "D", "RES", "RESH"]
SP = ["NONE", "PUSH", "POP"]
ACT = ["NONE", "DIVGO"]

def u(bus, addr="PC", pcinc=0, lat="NONE", wsrc="A", sp="NONE", skip=0, act="NONE", end=0):
    return dict(bus=bus, addr=addr, pcinc=pcinc, lat=lat, wsrc=wsrc, sp=sp, skip=skip, act=act, end=end)
def F(lat="NONE", skip=0): return u("RD", "PC", 1, lat, skip=skip)
DUMMY = u("RD", "PC")
def IO(act="NONE"): return u("IO", act=act)
def R(addr, lat="NONE", sp="NONE"): return u("RD", addr, lat=lat, sp=sp)
def W(addr, wsrc, sp="NONE"): return u("WR", addr, wsrc=wsrc, sp=sp)
def PUSH(wsrc): return W("STK", wsrc, "PUSH")
def POP(lat): return R("STKP", lat, "POP")
END = u("IO", end=1)
BR = [F("U", skip=1), IO(), IO()]          # a branch's offset, and the two cycles if taken

def seq(op):
    row, col = op >> 4, op & 15
    if col == 0:
        if row & 1: return BR
        return [DUMMY] + ([IO()] if row in (0xa, 0xc) else [])
    if col == 1: return [DUMMY, IO(), PUSH("PCH"), PUSH("PCL"), IO(), R("VEC", "T"), R("VEC1", "U")]
    if col == 2: return [F("T"), R("DPT", "D"), W("DPT", "RES")]
    if col == 3: return [F("T"), R("DPT", "D"), IO()] + BR
    if col in (4, 5, 6, 7):
        store = row in (0xc, 0xd)
        mode = col * 2 + (row & 1)
        front, ea = {
            8:  ([F("T")], "DPT"),
            9:  ([F("T"), IO()], "DPTX"),
            10: ([F("T"), F("U")], "ABS"),
            11: ([F("T"), F("U"), IO()], "ABSX"),
            12: ([DUMMY], "DPX"),
            13: ([F("T"), F("U"), IO()], "ABSY"),
            14: ([F("T"), IO(), R("DPTX", "EAL"), R("DPTX1", "EAH")], "PTR"),
            15: (([F("T"), R("DPT", "EAL"), R("DPT1", "EAH"), IO()] if store else
                  [F("T"), IO(), R("DPT", "EAL"), R("DPT1", "EAH")]), "PTRY"),
        }[mode]
        return front + ([R(ea), W(ea, "A")] if store else [R(ea, "D")])
    if col == 8:
        if row < 0xc:
            if not row & 1: return [F("D")]
            return [F("D"), F("U"), R("DPU", "D2"), IO() if row >> 1 == 3 else W("DPU", "RES")]
        return {0xc: [F("D")], 0xd: [F("T"), R("DPT"), W("DPT", "X")], 0xe: [F("D")], 0xf: [F("T"), R("DPT", "D")]}[row]
    if col == 9:
        if row < 0xc:
            last = IO() if row >> 1 == 3 else None
            if not row & 1:
                return [F("T"), R("DPT", "D"), F("U"), R("DPU", "D2"), last or W("DPU", "RES")]
            return [DUMMY, R("DPY", "D"), R("DPX", "D2"), last or W("DPX", "RES")]
        return {0xc: [F("T"), F("U"), R("ABS"), W("ABS", "X")],
                0xd: [F("T"), IO(), R("DPTY"), W("DPTY", "X")],
                0xe: [F("T"), F("U"), R("ABS", "D")],
                0xf: [F("T"), IO(), R("DPTY", "D")]}[row]
    if col == 0xa:
        if row == 0xf: return [F("T"), R("DPT", "D"), F("U"), W("DPU", "D")]
        if not row & 1:
            s = [F("T"), F("U"), R("M13", "D")]
            return s + {0x0: [IO()], 0x2: [IO()], 0x4: [], 0x6: [], 0x8: [IO()], 0xa: [],
                        0xc: [IO(), W("M13", "RES")], 0xe: [W("M13", "RES")]}[row]
        return {0x1: [F("T"), R("DPT", "D"), W("DPT", "RES"), R("DPT1", "D2"), W("DPT1", "RESH")],
                0x3: [F("T"), R("DPT", "D"), W("DPT", "RES"), R("DPT1", "D2"), W("DPT1", "RESH")],
                0x5: [F("T"), R("DPT", "D"), R("DPT1", "D2")],
                0x7: [F("T"), R("DPT", "D"), IO(), R("DPT1", "D2")],
                0x9: [F("T"), R("DPT", "D"), IO(), R("DPT1", "D2")],
                0xb: [F("T"), R("DPT", "D"), IO(), R("DPT1", "D2")],
                0xd: [F("T"), R("DPT"), W("DPT", "A"), W("DPT1", "Y")]}[row]
    if col in (0xb, 0xc):
        if row < 0xc:
            if col == 0xc and row & 1: return [DUMMY]
            if col == 0xb and not row & 1: return [F("T"), R("DPT", "D"), W("DPT", "RES")]
            if col == 0xb: return [F("T"), IO(), R("DPTX", "D"), W("DPTX", "RES")]
            return [F("T"), F("U"), R("ABS", "D"), W("ABS", "RES")]
        if col == 0xb:
            return {0xc: [F("T"), R("DPT"), W("DPT", "Y")], 0xd: [F("T"), IO(), R("DPTX"), W("DPTX", "Y")],
                    0xe: [F("T"), R("DPT", "D")], 0xf: [F("T"), IO(), R("DPTX", "D")]}[row]
        return {0xc: [F("T"), F("U"), R("ABS"), W("ABS", "Y")], 0xd: [DUMMY],
                0xe: [F("T"), F("U"), R("ABS", "D")], 0xf: [DUMMY]}[row]
    if col == 0xd:
        if row in (0x8, 0xa, 0xc): return [F("D")]
        if row in (0x0, 0x2, 0x4, 0x6): return [DUMMY, PUSH({0: "PSW", 2: "A", 4: "X", 6: "Y"}[row]), IO()]
        if row == 0xe: return [DUMMY, IO()]
        return [DUMMY]
    if col == 0xe:
        if row in (0x0, 0x4): return [F("T"), F("U"), R("ABS", "D"), R("ABS"), W("ABS", "RES")]
        if row in (0x1, 0x5): return [F("T"), F("U"), R("ABS", "D")]
        if row in (0x3, 0x7): return [F("T"), R("DPT", "D")]
        if row == 0x2: return [F("T"), R("DPT", "D"), IO()] + BR
        if row == 0xd: return [F("T"), IO(), R("DPTX", "D"), IO()] + BR
        if row == 0x6: return [F("T"), R("DPT", "D"), W("DPT", "RES")] + BR
        if row == 0xf: return [DUMMY, IO()] + BR
        if row in (0x8, 0xa, 0xc, 0xe): return [DUMMY, IO(), POP("D")]
        if row == 0x9: return [DUMMY, IO("DIVGO")] + [IO()] * 9
        return [DUMMY, IO()]                                       # DAS
    # column F
    return {0x0: [DUMMY, PUSH("PCH"), PUSH("PCL"), PUSH("PSW"), IO(), R("VEC", "T"), R("VEC1", "U")],
            0x1: [F("T"), F("U"), IO(), R("ABSX", "D"), R("ABSX1", "D2")],
            0x2: BR,
            0x3: [F("T"), F("U"), IO(), PUSH("PCH"), PUSH("PCL"), IO(), IO()],
            0x4: [F("T"), IO(), PUSH("PCH"), PUSH("PCL"), IO()],
            0x5: [F("T"), F("U")],
            0x6: [DUMMY, IO(), POP("T"), POP("U")],
            0x7: [DUMMY, IO(), POP("D"), POP("T"), POP("U")],
            0x8: [F("D"), F("U"), R("DPU"), W("DPU", "D")],
            0x9: [DUMMY, IO(), IO(), IO()],
            0xa: [DUMMY, IO(), W("DPX", "A")],
            0xb: [DUMMY, R("DPX", "D"), IO()],
            0xc: [DUMMY] + [IO()] * 7,
            0xd: [DUMMY, IO()],
            0xe: [DUMMY, IO()],
            0xf: [DUMMY, IO()]}[row]

def pack(m):
    return (BUS.index(m["bus"]) | ADDR.index(m["addr"]) << 2 | m["pcinc"] << 7 | LAT.index(m["lat"]) << 8 |
            WSRC.index(m["wsrc"]) << 11 | SP.index(m["sp"]) << 15 | m["skip"] << 17 | ACT.index(m["act"]) << 18 |
            m["end"] << 19)

# the ROM: 0 the opcode fetch; 1-2 the stopped loop (SLEEP, STOP); then each opcode's list
rom = [F(), DUMMY, IO()]
start = []
for op in range(256):
    start.append(len(rom))
    rom += seq(op) + [END]
assert len(rom) < 2048
with open(sys.argv[1], "w") as f:
    f.write("// mach65 -- generated by tools/spcuc.py from its lists; do not edit.\n")
    f.write("// %d micro-ops. Fields: bus[1:0] addr[6:2] pcinc[7] lat[10:8] wsrc[14:11] sp[16:15] skip[17] act[18] end[19]\n" % len(rom))
    for name, lst in (("BUS", BUS), ("ADDR", ADDR), ("LAT", LAT), ("WSRC", WSRC), ("SP", SP), ("ACT", ACT)):
        for i, n in enumerate(lst):
            f.write("localparam %s_%s = %d;\n" % (name, n, i))
    f.write("localparam UC_STOP = 11'd1;\n")
    f.write("function [19:0] spc_uc;\n    input [10:0] i;\n    begin\n        case (i)\n")
    for i, m in enumerate(rom):
        f.write("        11'd%d: spc_uc = 20'h%05x;\n" % (i, pack(m)))
    f.write("        default: spc_uc = 20'h%05x;\n        endcase\n    end\nendfunction\n" % pack(END))
    f.write("function [10:0] spc_start;\n    input [7:0] op;\n    begin\n        case (op)\n")
    for op in range(256):
        f.write("        8'h%02x: spc_start = 11'd%d;\n" % (op, start[op]))
    f.write("        endcase\n    end\nendfunction\n")
print("%d micro-ops" % len(rom))
