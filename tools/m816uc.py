#!/usr/bin/env python3
# mach65 -- the 16-bit core's microcode and opcode decoder: writes
# rtl/cpu/m816/m816_uc.vh.
#
#   m816uc.py out.vh
#
# One micro-op is one bus cycle after the opcode fetch: where the
# address comes from, read, write or internal, the VDA/VPA/VPB/MLB
# outputs, where a byte read goes, what a write writes, what happens
# to S, whether the cycle happens at all (a condition), and an action
# at its end. Each opcode's sequence ends with an END entry, which is
# not a cycle: the instruction's own effect (its "exec") happens at
# the end of the last cycle that ran. A condition that is false skips
# its micro-op; at most two in a row are false.
#
# The sequences are those of model/m816.c, cycle for cycle; that model
# passes the single-step tests (SST-816).
# Sources: WDC-816 (the cycle-by-cycle table), SST-816.
import sys

ADDR = ["PC", "PCM1", "EA", "EA1", "EAW", "IOA", "DPW0", "DPW1", "DP0", "DP1", "DP2",
        "DPXI0", "DPXI1", "SR0", "SR1", "STK", "STKP", "STK1", "VEC", "VEC1",
        "JI0", "JI1", "JI2", "BLKS", "BLKD"]
BUS = ["RD", "WR", "IO"]
LAT = ["NONE", "O", "TL", "TH", "TB", "DL", "DH"]
WSRC = ["REGL", "REGH", "PCL", "PCH", "PCM1L", "PCM1H", "PBR", "DBR", "DL", "DH",
        "TL", "TH", "PERL", "PERH", "P", "PI", "DATL", "DATH"]
SP = ["NONE", "PUSH", "PULL"]
COND = ["ALW", "DLNZ", "W16", "IDXR", "TAKEN", "EMUX", "NAT", "EMU"]
ACT = ["NONE", "RMWC", "SETP", "INTSEL"]
VDA, VPA, VPB, MLB = 1, 2, 4, 8

def uop(addr="PC", bus="IO", kind=0, pcinc=0, lat="NONE", wsrc="REGL", sp="NONE", spw=1, cond="ALW", act="NONE", end=0):
    return dict(addr=addr, bus=bus, kind=kind, pcinc=pcinc, lat=lat, wsrc=wsrc, sp=sp, spw=spw, cond=cond, act=act, end=end)

def F(lat="NONE", cond="ALW"): return uop("PC", "RD", VPA, 1, lat, cond=cond)
def IO(addr="PC", cond="ALW", act="NONE", kind=0, pcinc=0): return uop(addr, "IO", kind, pcinc, cond=cond, act=act)
def R(addr, lat="NONE", kind=VDA, cond="ALW", act="NONE", sp="NONE", spw=1): return uop(addr, "RD", kind, 0, lat, cond=cond, act=act, sp=sp, spw=spw)
def W(addr, wsrc, kind=VDA, cond="ALW", act="NONE"): return uop(addr, "WR", kind, 0, wsrc=wsrc, cond=cond, act=act)
def PUSH(wsrc, wrap=1, cond="ALW"): return uop("STK", "WR", VDA, 0, wsrc=wsrc, sp="PUSH", spw=wrap, cond=cond)
def PULL(lat="NONE", wrap=1, cond="ALW", act="NONE"): return uop("STKP", "RD", VDA, 0, lat, sp="PULL", spw=wrap, cond=cond, act=act)
END = uop(end=1)

# ---- the addressing modes: the cycles that make the address ----
def front(mode, cls):
    wr = cls != "R"
    return {
        "ABS":   [F("TL"), F("TH")],
        "ABSX":  [F("TL"), F("TH"), IO("IOA", "ALW" if wr else "IDXR")],
        "ABSY":  [F("TL"), F("TH"), IO("IOA", "ALW" if wr else "IDXR")],
        "LONG":  [F("TL"), F("TH"), F("TB")],
        "LONGX": [F("TL"), F("TH"), F("TB")],
        "DP":    [F("O"), IO("PCM1", "DLNZ")],
        "DPX":   [F("O"), IO("PCM1", "DLNZ"), IO("PCM1")],
        "DPY":   [F("O"), IO("PCM1", "DLNZ"), IO("PCM1")],
        "DPI":   [F("O"), IO("PCM1", "DLNZ"), R("DPW0", "TL"), R("DPW1", "TH")],
        "DPXI":  [F("O"), IO("PCM1", "DLNZ"), IO("PCM1"), R("DPXI0", "TL"), R("DPXI1", "TH")],
        "DPIY":  [F("O"), IO("PCM1", "DLNZ"), R("DPW0", "TL"), R("DPW1", "TH"), IO("IOA", "ALW" if wr else "IDXR")],
        "DPIL":  [F("O"), IO("PCM1", "DLNZ"), R("DP0", "TL"), R("DP1", "TH"), R("DP2", "TB")],
        "DPILY": [F("O"), IO("PCM1", "DLNZ"), R("DP0", "TL"), R("DP1", "TH"), R("DP2", "TB")],
        "SR":    [F("O"), IO("PCM1")],
        "SRIY":  [F("O"), IO("PCM1"), R("SR0", "TL"), R("SR1", "TH"), IO("SR1")],
    }[mode]

DATA = {
    "R": [R("EA", "DL"), R("EA1", "DH", cond="W16")],
    "W": [W("EA", "REGL"), W("EA1", "REGH", cond="W16")],
    "RMW": [R("EA", "DL", VDA | MLB), R("EA1", "DH", VDA | MLB, cond="W16"),
            W("EA", "DATL", MLB, cond="EMU", act="RMWC"),
            IO("EAW", cond="NAT", act="RMWC", kind=MLB),
            W("EA1", "DATH", VDA | MLB, cond="W16"), W("EA", "DATL", VDA | MLB)],
}
EAM = ["ABS", "ABSX", "ABSY", "LONG", "LONGX", "DP", "DPX", "DPY", "DPI", "DPXI", "DPIY",
       "DPIL", "DPILY", "SR", "SRIY", "NONE"]

SEQ = {}
for m in EAM[:-1]:
    for cls in ("R", "W", "RMW"):
        SEQ[m + "_" + cls] = front(m, cls) + DATA[cls]
SEQ["IMM"] = [F("DL"), F(cond="W16")]

# ---- the rest, one by one ----
VECTAIL = [PUSH("PBR", cond="NAT"), PUSH("PCH"), PUSH("PCL")]
SEQ.update({
    "IMPL":  [IO()],
    "IMPL2": [IO(), IO()],
    "WDM":   [IO(pcinc=1)],
    "REPSEP": [F("DL"), IO("PCM1")],
    "BR":    [F("TL"), IO("PCM1", "TAKEN"), IO("PCM1", "EMUX")],
    "BRL":   [F("TL"), F("TH"), IO("PCM1")],
    "PUSHW": [IO(), PUSH("REGH", cond="W16"), PUSH("REGL")],
    "PHP":   [IO(), PUSH("P")],
    "PHB":   [IO(), PUSH("DBR", 0)],
    "PHK":   [IO(), PUSH("PBR", 0)],
    "PHD":   [IO(), PUSH("DH", 0), PUSH("DL", 0)],
    "PULLW": [IO(), IO(), PULL("DL"), PULL(cond="W16")],
    "PLP":   [IO(), IO(), PULL()],
    "PLB":   [IO(), IO(), PULL(wrap=0)],
    "PLD":   [IO(), IO(), PULL("DL", 0), PULL(wrap=0)],
    "PEA":   [F("TL"), F("TH"), PUSH("TH", 0), PUSH("TL", 0)],
    "PEI":   [F("O"), IO("PCM1", "DLNZ"), R("DP0", "TL"), R("DP1", "TH"), PUSH("TH", 0), PUSH("TL", 0)],
    "PER":   [F("TL"), F("TH"), IO("PCM1"), PUSH("PERH", 0), PUSH("PERL", 0)],
    "JMP":   [F("TL"), F()],
    "JML":   [F("TL"), F("TH"), F()],
    "JMPI":  [F("TL"), F("TH"), R("JI0", "DL"), R("JI1")],
    "JMPIX": [F("TL"), F("TH"), IO("PCM1"), R("JI0", "DL"), R("JI1")],
    "JMLI":  [F("TL"), F("TH"), R("JI0", "DL"), R("JI1", "DH"), R("JI2")],
    "JSR":   [F("TL"), F("TH"), IO("PCM1"), PUSH("PCM1H"), PUSH("PCM1L")],
    "JSL":   [F("TL"), F("TH"), PUSH("PBR", 0), IO("STK1"), F("TB"), PUSH("PCM1H", 0), PUSH("PCM1L", 0)],
    "JSRIX": [F("TL"), PUSH("PCH", 0), PUSH("PCL", 0), F("TH"), IO("PCM1"), R("JI0", "DL"), R("JI1")],
    "RTS":   [IO(), IO(), PULL("DL"), PULL("DH"), IO("STK")],
    "RTL":   [IO(), IO(), PULL("DL", 0), PULL("DH", 0), PULL(wrap=0)],
    "RTI":   [IO(), IO(), PULL(act="SETP"), PULL("DL"), PULL("DH"), PULL(cond="NAT")],
    "BRK":   [F()] + VECTAIL + [PUSH("P"), R("VEC", "DL", VDA | VPB), R("VEC1", kind=VDA | VPB)],
    "INT":   [IO(), IO(act="INTSEL")] + VECTAIL + [PUSH("PI"), R("VEC", "DL", VDA | VPB), R("VEC1", kind=VDA | VPB)],
    "RESET": [IO(), IO(), R("STK", sp="PUSH"), R("STK", sp="PUSH"), R("STK", sp="PUSH"),
              R("VEC", "DL", VDA | VPB), R("VEC1", kind=VDA | VPB)],
    "BLK":   [F("TL"), F("TH"), R("BLKS", "DL"), W("BLKD", "DATL"), IO("BLKD"), IO("BLKD")],
})

# ---- the decoder: opcode -> sequence, operation, register, address mode, width ----
# reg: the register a store or push writes (0 A, 1 X, 2 Y, 3 zero);
# wsel: 0 the M flag sets the width, 1 the X flag; jix: (abs,X) jumps
OPX = ["NONE", "ORA", "AND", "EOR", "ADC", "LDA", "CMP", "SBC", "BIT", "BITI",
       "LDX", "LDY", "CPX", "CPY",
       "ASL", "ROL", "LSR", "ROR", "INC", "DEC", "TSB", "TRB",
       "ASLA", "ROLA", "LSRA", "RORA", "INCA", "DECA",
       "CLC", "SEC", "CLI", "SEI", "CLV", "CLD", "SED", "REP", "SEP", "XCE",
       "TAX", "TAY", "TXA", "TYA", "TXY", "TYX", "TSX", "TXS", "TCD", "TDC", "TCS", "TSC", "XBA",
       "INX", "INY", "DEX", "DEY",
       "PLA", "PLX", "PLY", "PLP", "PLB", "PLD",
       "JMP", "JML", "JMPD", "JMLD", "JSR", "JSL", "RTS", "RTL", "RTI", "BR", "BRL", "VEC",
       "MVN", "MVP", "WAI", "STP"]
G1 = {0x01: "DPXI", 0x03: "SR", 0x05: "DP", 0x07: "DPIL", 0x09: "IMM", 0x0d: "ABS", 0x0f: "LONG",
      0x11: "DPIY", 0x12: "DPI", 0x13: "SRIY", 0x15: "DPX", 0x17: "DPILY", 0x19: "ABSY", 0x1d: "ABSX", 0x1f: "LONGX"}
G1OP = ["ORA", "AND", "EOR", "ADC", "STA", "LDA", "CMP", "SBC"]

def dec_table():
    t = {}
    def put(op, seq, opx="NONE", reg=0, eam="NONE", wsel=0, jix=0):
        assert op not in t, hex(op)
        t[op] = (seq, opx, reg, eam, wsel, jix)
    for op in range(256):
        m = G1.get(op & 0x1f)
        if m and op != 0x89:
            g = G1OP[op >> 5]
            if m == "IMM":
                put(op, "IMM", g)
            elif g == "STA":
                put(op, m + "_W", "NONE", 0, m)
            else:
                put(op, m + "_R", g, 0, m)
    rmw = {0x00: "ASL", 0x20: "ROL", 0x40: "LSR", 0x60: "ROR", 0xc0: "DEC", 0xe0: "INC"}
    for base, f in rmw.items():
        put(base | 0x06, "DP_RMW", f, eam="DP"); put(base | 0x0e, "ABS_RMW", f, eam="ABS")
        put(base | 0x16, "DPX_RMW", f, eam="DPX"); put(base | 0x1e, "ABSX_RMW", f, eam="ABSX")
    put(0x04, "DP_RMW", "TSB", eam="DP"); put(0x0c, "ABS_RMW", "TSB", eam="ABS")
    put(0x14, "DP_RMW", "TRB", eam="DP"); put(0x1c, "ABS_RMW", "TRB", eam="ABS")
    for op, f in ((0x0a, "ASLA"), (0x2a, "ROLA"), (0x4a, "LSRA"), (0x6a, "RORA"), (0x1a, "INCA"), (0x3a, "DECA")):
        put(op, "IMPL", f)
    put(0x89, "IMM", "BITI")
    for op, m in ((0x24, "DP"), (0x2c, "ABS"), (0x34, "DPX"), (0x3c, "ABSX")):
        put(op, m + "_R", "BIT", eam=m)
    for op, m, f, w in ((0xa0, "IMM", "LDY", 1), (0xa4, "DP", "LDY", 1), (0xac, "ABS", "LDY", 1), (0xb4, "DPX", "LDY", 1), (0xbc, "ABSX", "LDY", 1),
                        (0xa2, "IMM", "LDX", 1), (0xa6, "DP", "LDX", 1), (0xae, "ABS", "LDX", 1), (0xb6, "DPY", "LDX", 1), (0xbe, "ABSY", "LDX", 1),
                        (0xc0, "IMM", "CPY", 1), (0xc4, "DP", "CPY", 1), (0xcc, "ABS", "CPY", 1),
                        (0xe0, "IMM", "CPX", 1), (0xe4, "DP", "CPX", 1), (0xec, "ABS", "CPX", 1)):
        put(op, "IMM" if m == "IMM" else m + "_R", f, eam="NONE" if m == "IMM" else m, wsel=w)
    for op, m, r, w in ((0x84, "DP", 2, 1), (0x8c, "ABS", 2, 1), (0x94, "DPX", 2, 1),
                        (0x86, "DP", 1, 1), (0x8e, "ABS", 1, 1), (0x96, "DPY", 1, 1),
                        (0x64, "DP", 3, 0), (0x74, "DPX", 3, 0), (0x9c, "ABS", 3, 0), (0x9e, "ABSX", 3, 0)):
        put(op, m + "_W", reg=r, eam=m, wsel=w)
    for op in (0x10, 0x30, 0x50, 0x70, 0x90, 0xb0, 0xd0, 0xf0, 0x80):
        put(op, "BR", "BR")
    put(0x82, "BRL", "BRL")
    for op, f in ((0x18, "CLC"), (0x38, "SEC"), (0x58, "CLI"), (0x78, "SEI"), (0xb8, "CLV"), (0xd8, "CLD"), (0xf8, "SED"),
                  (0xfb, "XCE"), (0xaa, "TAX"), (0xa8, "TAY"), (0x8a, "TXA"), (0x98, "TYA"), (0x9b, "TXY"), (0xbb, "TYX"),
                  (0xba, "TSX"), (0x9a, "TXS"), (0x5b, "TCD"), (0x7b, "TDC"), (0x1b, "TCS"), (0x3b, "TSC"),
                  (0xe8, "INX"), (0xc8, "INY"), (0xca, "DEX"), (0x88, "DEY"), (0xea, "NONE")):
        put(op, "IMPL", f)
    put(0xeb, "IMPL2", "XBA")
    put(0xc2, "REPSEP", "REP"); put(0xe2, "REPSEP", "SEP")
    put(0x48, "PUSHW", reg=0, wsel=0); put(0xda, "PUSHW", reg=1, wsel=1); put(0x5a, "PUSHW", reg=2, wsel=1)
    put(0x08, "PHP"); put(0x8b, "PHB"); put(0x4b, "PHK"); put(0x0b, "PHD")
    put(0x68, "PULLW", "PLA", wsel=0); put(0xfa, "PULLW", "PLX", wsel=1); put(0x7a, "PULLW", "PLY", wsel=1)
    put(0x28, "PLP", "PLP"); put(0xab, "PLB", "PLB"); put(0x2b, "PLD", "PLD")
    put(0xf4, "PEA"); put(0xd4, "PEI"); put(0x62, "PER")
    put(0x4c, "JMP", "JMP"); put(0x5c, "JML", "JML"); put(0x6c, "JMPI", "JMPD"); put(0x7c, "JMPIX", "JMPD", jix=1)
    put(0xdc, "JMLI", "JMLD"); put(0x20, "JSR", "JSR"); put(0x22, "JSL", "JSL"); put(0xfc, "JSRIX", "JMPD", jix=1)
    put(0x60, "RTS", "RTS"); put(0x6b, "RTL", "RTL"); put(0x40, "RTI", "RTI")
    put(0x00, "BRK", "VEC"); put(0x02, "BRK", "VEC")
    put(0x54, "BLK", "MVN"); put(0x44, "BLK", "MVP")
    put(0x42, "WDM"); put(0xcb, "IMPL2", "WAI"); put(0xdb, "IMPL2", "STP")
    assert len(t) == 256, [hex(o) for o in range(256) if o not in t]
    return t

def main(out):
    # lay the sequences out; INT and RESET are entered without an opcode
    tab = dec_table()
    used = {v[0] for v in tab.values()} | {"INT", "RESET"}
    rom, start = [], {}
    for name, seq in SEQ.items():
        if name not in used: continue
        start[name] = len(rom)
        rom += seq + [END]
    # two spare END entries so the look-ahead of two never runs off the end
    rom += [END, END]
    aw = max(1, (len(rom) - 1).bit_length())
    fields = [("addr", 5, ADDR), ("bus", 2, BUS), ("kind", 4, None), ("pcinc", 1, None), ("lat", 3, LAT),
              ("wsrc", 5, WSRC), ("sp", 2, SP), ("spw", 1, None), ("cond", 3, COND), ("act", 2, ACT), ("end", 1, None)]
    for name, width, names in fields:
        if names: assert len(names) <= (1 << width), name
    total = sum(w for _, w, _ in fields)
    def enc(u):
        v, sh = 0, 0
        for name, width, names in reversed(fields):
            x = u[name]
            if names: x = names.index(x)
            v |= x << sh
            sh += width
        return v
    o = []
    o.append("// mach65 -- generated by tools/m816uc.py: the 16-bit core's microcode and decoder. Do not edit.")
    o.append(f"localparam UAW = {aw};      // micro-op address width")
    o.append(f"localparam UW = {total};      // micro-op width")
    sh = total
    for name, width, names in fields:
        sh -= width
        o.append(f"localparam UF_{name.upper()} = {sh};  // {width} bits")
        if names:
            for i, n in enumerate(names):
                o.append(f"localparam [{width - 1}:0] {name.upper()}_{n} = {width}'d{i};")
    for i, n in enumerate(OPX):
        o.append(f"localparam [6:0] X_{n} = 7'd{i};")
    for i, n in enumerate(EAM):
        o.append(f"localparam [3:0] EAM_{n} = 4'd{i};")
    o.append(f"localparam [UAW-1:0] U_INT = {aw}'d{start['INT']};")
    o.append(f"localparam [UAW-1:0] U_RESET = {aw}'d{start['RESET']};")
    o.append("")
    o.append(f"function [UW-1:0] m816_uop(input [UAW-1:0] u);")
    o.append("    case (u)")
    for i, u in enumerate(rom):
        o.append(f"    {aw}'d{i}: m816_uop = {total}'h{enc(u):x};")
    o.append(f"    default: m816_uop = {total}'h{enc(END):x};")
    o.append("    endcase")
    o.append("endfunction")
    o.append("")
    # the look-ahead needs only whether an entry ends and its condition
    o.append(f"function [3:0] m816_ucond(input [UAW-1:0] u);   // {{end, cond}}")
    o.append("    case (u)")
    for i, u in enumerate(rom):
        o.append(f"    {aw}'d{i}: m816_ucond = 4'h{u['end'] << 3 | COND.index(u['cond']):x};")
    o.append("    default: m816_ucond = 4'h8;")
    o.append("    endcase")
    o.append("endfunction")
    o.append("")
    # decoder: {start, opx, reg, eam, wsel, jix}
    dw = aw + 7 + 2 + 4 + 1 + 1
    o.append(f"localparam DW = {dw};")
    o.append(f"function [DW-1:0] m816_dec(input [7:0] ir);")
    o.append("    case (ir)")
    for op in range(256):
        seq, opx, reg, eam, wsel, jix = tab[op]
        v = (((((start[seq] << 7 | OPX.index(opx)) << 2 | reg) << 4 | EAM.index(eam)) << 1 | wsel) << 1) | jix
        o.append(f"    8'h{op:02x}: m816_dec = {dw}'h{v:x};   // {seq} {opx}")
    o.append("    endcase")
    o.append("endfunction")
    open(out, "w").write("\n".join(o) + "\n")
    print(f"m816 microcode: {len(rom)} entries of {total} bits")

if __name__ == "__main__":
    main(sys.argv[1])
