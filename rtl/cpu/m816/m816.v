/*
 * mach65 -- m816, the 16-bit core: the WDC 65C816 as in the SNES's
 * processor, native and emulation mode, with the bus doing in each
 * cycle what the real one does, its internal cycles included.
 *
 * One `ce` is one cycle: it comes at the cycle's end, when `din` is
 * the byte read. The cycle's outputs (`addr`, `rw`, `dout`, `vda`,
 * `vpa`, `vpb`, `mlb`) are made from flip-flops that change only with
 * `ce`, so they hold for the whole cycle from the clock after the `ce`
 * that began it; a write is done with the `ce` that ends its cycle. A
 * cycle with neither VDA nor VPA is internal: nothing is read or
 * written (the SNES gives it 6 master clocks). `nmi` and `irq` are
 * levels, 1 = asserted, looked at with each `ce`. There is no RDY: the
 * SNES's DMA stops the processor by not giving it `ce`.
 *
 * Built from microcode (rtl/cpu/m816/m816_uc.vh, written by
 * tools/m816uc.py): a micro-op is a bus cycle after the opcode fetch;
 * the instruction's own effect happens at the end of its last cycle.
 * The model (model/m816.c) is written an instruction at a time;
 * sim/m816_vec.cpp runs the gateware against the same tests.
 *
 * Sources: WDC-816 (the instructions and the cycle-by-cycle table of
 * the addressing modes), SST-816 (observed behaviour), NESDEV-INT
 * (when interrupts are looked at, as m65).
 */
`default_nettype none
module m816 (
    input  wire        clk,
    input  wire        ce,
    input  wire        rst,         // power-on: registers cleared, then the reset sequence
    input  wire        res,         // the reset line alone: the reset sequence, registers kept
    input  wire        nmi,
    input  wire        irq,
    output reg  [23:0] addr,
    output reg         rw,          // 1 = read (internal cycles too)
    output reg  [7:0]  dout,
    input  wire [7:0]  din,
    output reg         vda,
    output reg         vpa,
    output reg         vpb,
    output reg         mlb,
    output wire        e_out,       // emulation mode
    output wire        sync,        // this cycle fetches an opcode
    output wire        waiting      // stopped by WAI or STP
);
`include "m816_uc.vh"

    localparam [1:0] PH_FETCH = 2'd0, PH_UOP = 2'd1, PH_WAIT = 2'd2, PH_STOP = 2'd3;
    localparam [2:0] V_COP = 3'd0, V_BRK = 3'd1, V_ABORT = 3'd2, V_NMI = 3'd3, V_IRQ = 3'd4, V_RESET = 3'd5;

    reg [1:0]     phase;
    reg [UAW-1:0] upc;
    reg [7:0]     ir;
    reg [15:0]    pc, s, a, x, y, d;
    reg [7:0]     p, dbr, pbr;
    reg           e;
    reg [7:0]     o, tl, th, tb, dl, dh;    // operand offset, address bytes, data bytes
    reg [2:0]     vsel;
    reg           nmi_prev, nmi_latch, pend_prev;
    reg           insq;              // in an interrupt or reset sequence: no instruction of its own

    assign e_out = e;
    assign sync = (phase == PH_FETCH);
    assign waiting = (phase == PH_WAIT) || (phase == PH_STOP);

    // ---- the micro-op and the instruction ----
    wire [UW-1:0] u = m816_uop(upc);
    wire [4:0] u_addr = u[UF_ADDR +: 5];
    wire [1:0] u_bus  = u[UF_BUS +: 2];
    wire [3:0] u_kind = u[UF_KIND +: 4];
    wire       u_pcinc = u[UF_PCINC];
    wire [2:0] u_lat  = u[UF_LAT +: 3];
    wire [4:0] u_wsrc = u[UF_WSRC +: 5];
    wire [1:0] u_sp   = u[UF_SP +: 2];
    wire       u_spw  = u[UF_SPW];
    wire [1:0] u_act  = u[UF_ACT +: 2];

    // the decoder's layout: {start, opx(7), reg(2), eam(4), wsel, jix}
    wire [DW-1:0] dec = m816_dec(ir);
    wire [DW-1:0] dec_din = m816_dec(din);
    wire [UAW-1:0] dstart_din = dec_din[DW-1 -: UAW];
    wire [6:0] x_opx  = dec[2 + 4 + 2 +: 7];
    wire [1:0] x_reg  = dec[2 + 4 +: 2];
    wire [3:0] x_eam  = dec[2 +: 4];
    wire       x_wsel = dec[1];
    wire       x_jix  = dec[0];

    wire m8 = p[5];
    wire x8 = p[4];
    wire w16 = x_wsel ? !x8 : !m8;
    wire dlz = (d[7:0] == 8'd0);

    // ---- addresses ----
    function [15:0] dpa;              // a direct-page address: emulation wraps in the page when DL is 0
        input [15:0] off;
        dpa = (e && dlz) ? {d[15:8], off[7:0]} : d + off;
    endfunction

    reg [15:0] idx;
    always @* begin
        case (x_eam)
        EAM_ABSX, EAM_LONGX, EAM_DPX: idx = x;
        EAM_ABSY, EAM_DPY, EAM_DPIY, EAM_DPILY, EAM_SRIY: idx = y;
        default: idx = 16'd0;
        endcase
    end
    reg [23:0] base, ea;
    reg        b0;
    always @* begin
        b0 = 1'b0;
        case (x_eam)
        EAM_ABS, EAM_ABSX, EAM_ABSY, EAM_DPI, EAM_DPXI, EAM_DPIY, EAM_SRIY: base = {dbr, th, tl};
        EAM_LONG, EAM_LONGX, EAM_DPIL, EAM_DPILY: base = {tb, th, tl};
        default: base = 24'd0;
        endcase
        case (x_eam)
        EAM_DP:  begin ea = {8'd0, d + {8'd0, o}}; b0 = 1'b1; end
        EAM_DPX, EAM_DPY: begin ea = {8'd0, dpa({8'd0, o} + idx)}; b0 = 1'b1; end
        EAM_SR:  begin ea = {8'd0, s + {8'd0, o}}; b0 = 1'b1; end
        default: ea = base + {8'd0, idx};
        endcase
    end
    wire [23:0] ea1 = b0 ? {8'd0, ea[15:0] + 16'd1} : ea + 24'd1;
    wire [8:0]  lo_sum = {1'b0, base[7:0]} + {1'b0, idx[7:0]};
    wire [23:0] ioa = {base[23:8], lo_sum[7:0]};
    wire        ixcarry = lo_sum[8];
    wire [15:0] dpxi0 = dpa({8'd0, o} + x);
    wire [15:0] dpxi1 = (e && dlz) ? {d[15:8], dpxi0[7:0] + 8'd1} : dpxi0 + 16'd1;
    wire [15:0] ji = {th, tl} + (x_jix ? x : 16'd0);
    wire [7:0]  jbank = x_jix ? pbr : 8'd0;

    reg [15:0] vaddr;
    always @* begin
        case (vsel)
        V_COP:   vaddr = e ? 16'hfff4 : 16'hffe4;
        V_BRK:   vaddr = e ? 16'hfffe : 16'hffe6;
        V_ABORT: vaddr = e ? 16'hfff8 : 16'hffe8;
        V_NMI:   vaddr = e ? 16'hfffa : 16'hffea;
        V_IRQ:   vaddr = e ? 16'hfffe : 16'hffee;
        default: vaddr = 16'hfffc;
        endcase
    end

    // branches
    reg br_cond;
    always @* begin
        case (ir[7:6])
        2'd0: br_cond = p[7];
        2'd1: br_cond = p[6];
        2'd2: br_cond = p[0];
        default: br_cond = p[1];
        endcase
    end
    wire        br_taken = (ir == 8'h80) || (br_cond == ir[5]);
    wire [15:0] br_to = pc + {{8{tl[7]}}, tl};

    // the register a store or push writes
    reg [15:0] regv;
    always @* begin
        case (x_reg)
        2'd0: regv = a;
        2'd1: regv = x;
        2'd2: regv = y;
        default: regv = 16'd0;
        endcase
    end
    wire [15:0] pcm1 = pc - 16'd1;
    wire [15:0] per = pc + {th, tl};

    // ---- this cycle's outputs ----
    always @* begin
        addr = {pbr, pc}; rw = 1'b1; dout = 8'd0;
        vda = 1'b0; vpa = 1'b0; vpb = 1'b0; mlb = 1'b0;
        case (phase)
        PH_FETCH: begin vda = 1'b1; vpa = 1'b1; end
        PH_WAIT, PH_STOP: ;
        default: begin
            case (u_addr)
            ADDR_PC:    addr = {pbr, pc};
            ADDR_PCM1:  addr = {pbr, pcm1};
            ADDR_EA:    addr = ea;
            ADDR_EA1:   addr = ea1;
            ADDR_EAW:   addr = w16 ? ea1 : ea;
            ADDR_IOA:   addr = ioa;
            ADDR_DPW0:  addr = {8'd0, dpa({8'd0, o})};
            ADDR_DPW1:  addr = {8'd0, dpa({8'd0, o} + 16'd1)};
            ADDR_DP0:   addr = {8'd0, d + {8'd0, o}};
            ADDR_DP1:   addr = {8'd0, d + {8'd0, o} + 16'd1};
            ADDR_DP2:   addr = {8'd0, d + {8'd0, o} + 16'd2};
            ADDR_DPXI0: addr = {8'd0, dpxi0};
            ADDR_DPXI1: addr = {8'd0, dpxi1};
            ADDR_SR0:   addr = {8'd0, s + {8'd0, o}};
            ADDR_SR1:   addr = {8'd0, s + {8'd0, o} + 16'd1};
            ADDR_STK:   addr = {8'd0, s};
            ADDR_STKP:  addr = (e && u_spw) ? {16'h0001, s[7:0] + 8'd1} : {8'd0, s + 16'd1};
            ADDR_STK1:  addr = {8'd0, s + 16'd1};
            ADDR_VEC:   addr = {8'd0, vaddr};
            ADDR_VEC1:  addr = {8'd0, vaddr + 16'd1};
            ADDR_JI0:   addr = {jbank, ji};
            ADDR_JI1:   addr = {jbank, ji + 16'd1};
            ADDR_JI2:   addr = {jbank, ji + 16'd2};
            ADDR_BLKS:  addr = {th, x};
            ADDR_BLKD:  addr = {tl, y};
            default:    addr = {pbr, pc};
            endcase
            rw = (u_bus != BUS_WR);
            vda = u_kind[0]; vpa = u_kind[1]; vpb = u_kind[2]; mlb = u_kind[3];
            case (u_wsrc)
            WSRC_REGL:  dout = regv[7:0];
            WSRC_REGH:  dout = regv[15:8];
            WSRC_PCL:   dout = pc[7:0];
            WSRC_PCH:   dout = pc[15:8];
            WSRC_PCM1L: dout = pcm1[7:0];
            WSRC_PCM1H: dout = pcm1[15:8];
            WSRC_PBR:   dout = pbr;
            WSRC_DBR:   dout = dbr;
            WSRC_DL:    dout = d[7:0];
            WSRC_DH:    dout = d[15:8];
            WSRC_TL:    dout = tl;
            WSRC_TH:    dout = th;
            WSRC_PERL:  dout = per[7:0];
            WSRC_PERH:  dout = per[15:8];
            WSRC_P:     dout = e ? (p | 8'h30) : p;                    // BRK, COP, PHP: B set in emulation
            WSRC_PI:    dout = e ? ((p & 8'hef) | 8'h20) : p;          // an interrupt: B clear
            WSRC_DATL:  dout = dl;
            WSRC_DATH:  dout = dh;
            default:    dout = 8'd0;
            endcase
        end
        endcase
    end

    // ---- arithmetic ----
    // Decimal mode works a digit at a time, each digit's carry into the
    // next. So that this is not four adders in a row, each digit is
    // worked out for both carries at once and the carries then pick
    // (the result is the model's, model/m816.c, for every input, BCD
    // or not).
    // one digit of ADC: {carry out, digit, the sum before correction (5 bits)}
    function [9:0] bcd_add;
        input [3:0] ai, mi;
        input       ci;
        reg [4:0] dg;
        reg [4:0] fx;
        begin
            dg = {1'b0, ai} + {1'b0, mi} + {4'd0, ci};
            fx = dg + 5'd6;
            bcd_add = {dg > 5'd9, (dg > 5'd9) ? fx[3:0] : dg[3:0], dg};
        end
    endfunction
    // one digit of SBC (mi already inverted): {carry out, digit, the sum before correction}
    function [9:0] bcd_sub;
        input [3:0] ai, mi;
        input       ci;
        reg [4:0] dg;
        reg [4:0] fx;
        begin
            dg = {1'b0, ai} + {1'b0, mi} + {4'd0, ci};
            fx = dg - 5'd6;
            bcd_sub = {dg[4], dg[4] ? dg[3:0] : fx[3:0], dg};
        end
    endfunction
    // {n, v, z, c, result}
    function [19:0] f_arith;
        input [15:0] ai_in, mi_in;
        input        ci, dec_on, wide, sub;
        reg [15:0] ai, mi, res;
        reg [16:0] r;
        reg [9:0]  d0[0:3], d1[0:3];
        reg [4:0]  c;                 // the carry into each digit
        reg [3:0]  topsum;            // the top digit's sum before correction (its low 4 bits)
        reg        v, cy;
        integer i;
        begin
            ai = wide ? ai_in : {8'd0, ai_in[7:0]};
            mi = sub ? ~mi_in : mi_in;
            if (!wide) mi[15:8] = 8'd0;
            for (i = 0; i < 4; i = i + 1) begin
                d0[i] = sub ? bcd_sub(ai[4*i +: 4], mi[4*i +: 4], 1'b0) : bcd_add(ai[4*i +: 4], mi[4*i +: 4], 1'b0);
                d1[i] = sub ? bcd_sub(ai[4*i +: 4], mi[4*i +: 4], 1'b1) : bcd_add(ai[4*i +: 4], mi[4*i +: 4], 1'b1);
            end
            c[0] = ci;
            for (i = 0; i < 4; i = i + 1)
                c[i + 1] = c[i] ? d1[i][9] : d0[i][9];
            for (i = 0; i < 4; i = i + 1)
                res[4*i +: 4] = c[i] ? d1[i][8:5] : d0[i][8:5];
            if (dec_on) begin
                topsum = wide ? (c[3] ? d1[3][3:0] : d0[3][3:0]) : (c[1] ? d1[1][3:0] : d0[1][3:0]);
                cy = wide ? c[4] : c[2];
                v = wide ? (~(ai[15] ^ mi[15]) & (ai[15] ^ topsum[3])) : (~(ai[7] ^ mi[7]) & (ai[7] ^ topsum[3]));
                r = {cy, res};
            end else begin
                r = {1'b0, ai} + {1'b0, mi} + {16'd0, ci};
                if (!wide) r = {8'd0, r[8:0]};
                cy = wide ? r[16] : r[8];
                v = wide ? (~(ai[15] ^ mi[15]) & (ai[15] ^ r[15])) : (~(ai[7] ^ mi[7]) & (ai[7] ^ r[7]));
            end
            if (wide)
                f_arith = {r[15], v, r[15:0] == 16'd0, cy, r[15:0]};
            else
                f_arith = {r[7], v, r[7:0] == 8'd0, cy, 8'd0, r[7:0]};
        end
    endfunction
    // compare: {n, z, c}
    function [2:0] f_cmp;
        input [15:0] ri, mi;
        input        wide;
        reg [16:0] r;
        begin
            if (wide) begin r = {1'b0, ri} + {1'b0, ~mi} + 17'd1; f_cmp = {r[15], r[15:0] == 16'd0, r[16]}; end
            else begin r = {8'd0, {1'b0, ri[7:0]} + {1'b0, ~mi[7:0]} + 9'd1}; f_cmp = {r[7], r[7:0] == 8'd0, r[8]}; end
        end
    endfunction
    // shifts and the like: {n, z, c, result}; n/z for TSB and TRB mean nothing
    function [18:0] f_rmw;
        input [2:0]  fn;              // 0 ASL 1 ROL 2 LSR 3 ROR 4 INC 5 DEC 6 TSB 7 TRB
        input [15:0] v, acc;
        input        ci, wide;
        reg [15:0] r, mk;
        reg        c;
        begin
            mk = wide ? 16'hffff : 16'h00ff;
            c = ci;
            case (fn)
            3'd0: begin c = wide ? v[15] : v[7]; r = (v << 1) & mk; end
            3'd1: begin c = wide ? v[15] : v[7]; r = ((v << 1) | {15'd0, ci}) & mk; end
            3'd2: begin c = v[0]; r = (v & mk) >> 1; end
            3'd3: begin c = v[0]; r = ((v & mk) >> 1) | (ci ? (wide ? 16'h8000 : 16'h0080) : 16'd0); end
            3'd4: r = (v + 16'd1) & mk;
            3'd5: r = (v - 16'd1) & mk;
            3'd6: r = (v | acc) & mk;
            default: r = v & ~acc & mk;
            endcase
            f_rmw = {wide ? r[15] : r[7], (r & mk) == 16'd0, c, r};
        end
    endfunction

    // ---- the look-ahead: the next micro-op that happens ----
    wire [3:0] lc1 = m816_ucond(upc + 1'd1);
    wire [3:0] lc2 = m816_ucond(upc + 2'd2);
    // (a condition is looked at only once the bytes it needs are in:
    // the index carry after the low address byte, the branch's page
    // after its offset)
    function cond_ok;
        input [2:0] c;
        begin
            case (c)
            COND_ALW:   cond_ok = 1'b1;
            COND_DLNZ:  cond_ok = !dlz;
            COND_W16:   cond_ok = w16;
            COND_IDXR:  cond_ok = !x8 || ixcarry;
            COND_TAKEN: cond_ok = br_taken;
            COND_EMUX:  cond_ok = br_taken && e && (br_to[15:8] != pc[15:8]);
            COND_NAT:   cond_ok = !e;
            default:    cond_ok = e;          // COND_EMU
            endcase
        end
    endfunction
    wire ok1 = cond_ok(lc1[2:0]);
    wire ok2 = cond_ok(lc2[2:0]);
    wire [UAW-1:0] nxt = ok1 ? upc + 1'd1 : ok2 ? upc + 2'd2 : upc + 2'd3;
    wire last = m816_ucond(nxt) >> 3;

    // ---- interrupts ----
    wire nmi_latch_n = nmi_latch | (nmi & !nmi_prev);
    wire poll_n = nmi_latch_n || (irq && !p[2]);

    // ---- the clock ----
    reg [15:0] na, nx, ny, ns, nd, npc;
    reg [7:0]  np, ndbr, npbr, ndl, ndh;
    reg        ne;
    reg [19:0] ar;
    reg [18:0] rr;
    reg [2:0]  cr;
    reg [15:0] opnd, tmp;

    // the P register's rules: X set clears the index registers' high bytes; emulation keeps M and X set
    task setp;
        input [7:0] v;
        begin
            np = ne ? (v | 8'h30) : v;
            if (np[4]) begin nx[15:8] = 8'd0; ny[15:8] = 8'd0; end
        end
    endtask
    task nz8;  input [7:0] v;  begin np[7] = v[7];  np[1] = (v == 8'd0); end endtask
    task nz16; input [15:0] v; begin np[7] = v[15]; np[1] = (v == 16'd0); end endtask
    task lda;  input [15:0] v; begin if (m8) begin na = {a[15:8], v[7:0]}; nz8(v[7:0]); end else begin na = v; nz16(v); end end endtask
    task ldx;  input [15:0] v; begin if (x8) begin nx = {8'd0, v[7:0]}; nz8(v[7:0]); end else begin nx = v; nz16(v); end end endtask
    task ldy;  input [15:0] v; begin if (x8) begin ny = {8'd0, v[7:0]}; nz8(v[7:0]); end else begin ny = v; nz16(v); end end endtask

    // The clock is two stages. With `ce`: the micro-op's bus effects
    // (bytes latched, S, PC counting on) and the choice of the next
    // micro-op. The clock after: the arithmetic -- the instruction's
    // effect at its end, a read-modify-write's result, RTI's P -- from
    // the byte that `ce` took. So `ce` must not come two clocks in a
    // row (the SNES's shortest cycle is six master clocks), and the
    // registers an instruction changes are there a clock after its
    // last `ce`.
    reg [7:0]  din_x;
    reg        xq_exec, xq_rmw, xq_setp, x_io, x_ins;

    always @(posedge clk) begin
        if (rst || res) begin
            if (rst) begin
                a <= 16'd0; x <= 16'd0; y <= 16'd0; s <= 16'h01ff; p <= 8'h34; pc <= 16'd0;
                nmi_prev <= 1'b0; ir <= 8'hea; o <= 8'd0; tl <= 8'd0; th <= 8'd0; tb <= 8'd0; dl <= 8'd0; dh <= 8'd0;
            end else begin
                x[15:8] <= 8'd0; y[15:8] <= 8'd0; s[15:8] <= 8'h01; p <= (p | 8'h34) & 8'hf7;
                nmi_prev <= nmi;
            end
            e <= 1'b1; d <= 16'd0; dbr <= 8'd0; pbr <= 8'd0;
            phase <= PH_UOP; upc <= U_RESET; vsel <= V_RESET; insq <= 1'b1;
            nmi_latch <= 1'b0; pend_prev <= 1'b0;
            xq_exec <= 1'b0; xq_rmw <= 1'b0; xq_setp <= 1'b0;
        end else if (ce) begin
            nmi_prev <= nmi;
            nmi_latch <= nmi_latch_n;
            pend_prev <= poll_n;
            din_x <= din;
            case (phase)
            PH_FETCH: begin
                ir <= din;
                pc <= pc + 16'd1;
                upc <= dstart_din;
                vsel <= (din == 8'h02) ? V_COP : V_BRK;
                phase <= PH_UOP; insq <= 1'b0;
            end
            PH_WAIT: begin
                if (nmi_latch_n || irq) begin
                    if (poll_n) begin phase <= PH_UOP; upc <= U_INT; insq <= 1'b1; end
                    else phase <= PH_FETCH;
                end
            end
            PH_STOP: ;
            default: begin
                if (u_pcinc) pc <= pc + 16'd1;
                case (u_lat)
                LAT_O:  o <= din;
                LAT_TL: tl <= din;
                LAT_TH: th <= din;
                LAT_TB: tb <= din;
                LAT_DL: dl <= din;
                LAT_DH: dh <= din;
                default: ;
                endcase
                case (u_sp)
                SP_PUSH: s <= (e && u_spw) ? {8'h01, s[7:0] - 8'd1} : s - 16'd1;
                SP_PULL: s <= (e && u_spw) ? {8'h01, s[7:0] + 8'd1} : s + 16'd1;
                default: ;
                endcase
                xq_rmw <= (u_act == ACT_RMWC);
                xq_setp <= (u_act == ACT_SETP);
                if (u_act == ACT_INTSEL) begin
                    vsel <= nmi_latch_n ? V_NMI : V_IRQ;
                    if (nmi_latch_n) nmi_latch <= 1'b0;
                end
                xq_exec <= last;
                x_io <= (u_bus == BUS_IO);
                x_ins <= insq;
                if (!last) upc <= nxt;
                else begin
                    if (!insq && x_opx == X_WAI) phase <= PH_WAIT;
                    else if (!insq && x_opx == X_STP) phase <= PH_STOP;
                    // (after an interrupt or the reset, one instruction always runs first)
                    else if (pend_prev && !insq) begin phase <= PH_UOP; upc <= U_INT; insq <= 1'b1; end
                    else phase <= PH_FETCH;
                end
            end
            endcase
        end else if (xq_exec || xq_rmw || xq_setp) begin
            xq_exec <= 1'b0; xq_rmw <= 1'b0; xq_setp <= 1'b0;
            na = a; nx = x; ny = y; ns = s; nd = d; np = p; ne = e; npc = pc;
            ndbr = dbr; npbr = pbr; ndl = dl; ndh = dh;
            if (xq_rmw) begin
                rr = f_rmw(x_opx == X_ASL ? 3'd0 : x_opx == X_ROL ? 3'd1 : x_opx == X_LSR ? 3'd2 : x_opx == X_ROR ? 3'd3 :
                           x_opx == X_INC ? 3'd4 : x_opx == X_DEC ? 3'd5 : x_opx == X_TSB ? 3'd6 : 3'd7,
                           w16 ? {dh, dl} : {8'd0, dl}, w16 ? a : {8'd0, a[7:0]}, p[0], w16);
                if (x_opx == X_TSB || x_opx == X_TRB)
                    np[1] = ((w16 ? {dh, dl} : {8'd0, dl}) & (w16 ? a : {8'd0, a[7:0]})) == 16'd0;
                else begin np[7] = rr[18]; np[1] = rr[17]; np[0] = rr[16]; end
                ndl = rr[7:0]; ndh = rr[15:8];
            end
            if (xq_setp) setp(din_x);
            if (xq_exec) begin
                // the instruction's effect, from the byte its last cycle read
                opnd = w16 ? {din_x, dl} : {8'd0, din_x};
                case (x_ins ? X_VEC : x_opx)
                X_ORA: lda(a | opnd);
                X_AND: lda(a & opnd);
                X_EOR: lda(a ^ opnd);
                X_LDA: lda(opnd);
                X_ADC: begin ar = f_arith(a, opnd, p[0], p[3], w16, 1'b0); np[7] = ar[19]; np[6] = ar[18]; np[0] = ar[16];
                             np[1] = ar[17]; na = w16 ? ar[15:0] : {a[15:8], ar[7:0]}; end
                X_SBC: begin ar = f_arith(a, opnd, p[0], p[3], w16, 1'b1); np[7] = ar[19]; np[6] = ar[18]; np[0] = ar[16];
                             np[1] = ar[17]; na = w16 ? ar[15:0] : {a[15:8], ar[7:0]}; end
                X_CMP: begin cr = f_cmp(a, opnd, w16); np[7] = cr[2]; np[1] = cr[1]; np[0] = cr[0]; end
                X_CPX: begin cr = f_cmp(x, opnd, w16); np[7] = cr[2]; np[1] = cr[1]; np[0] = cr[0]; end
                X_CPY: begin cr = f_cmp(y, opnd, w16); np[7] = cr[2]; np[1] = cr[1]; np[0] = cr[0]; end
                X_BIT: begin np[1] = (opnd & a & (w16 ? 16'hffff : 16'h00ff)) == 16'd0;
                             np[7] = w16 ? opnd[15] : opnd[7]; np[6] = w16 ? opnd[14] : opnd[6]; end
                X_BITI: np[1] = (opnd & a & (w16 ? 16'hffff : 16'h00ff)) == 16'd0;
                X_LDX: ldx(opnd);
                X_LDY: ldy(opnd);
                X_ASLA, X_ROLA, X_LSRA, X_RORA, X_INCA, X_DECA: begin
                    rr = f_rmw(x_opx == X_ASLA ? 3'd0 : x_opx == X_ROLA ? 3'd1 : x_opx == X_LSRA ? 3'd2 :
                               x_opx == X_RORA ? 3'd3 : x_opx == X_INCA ? 3'd4 : 3'd5,
                               m8 ? {8'd0, a[7:0]} : a, 16'd0, p[0], !m8);
                    np[7] = rr[18]; np[1] = rr[17]; np[0] = rr[16];
                    na = m8 ? {a[15:8], rr[7:0]} : rr[15:0];
                end
                X_CLC: np[0] = 1'b0;
                X_SEC: np[0] = 1'b1;
                X_CLI: np[2] = 1'b0;
                X_SEI: np[2] = 1'b1;
                X_CLV: np[6] = 1'b0;
                X_CLD: np[3] = 1'b0;
                X_SED: np[3] = 1'b1;
                X_REP: setp(p & ~dl);
                X_SEP: setp(p | dl);
                X_XCE: begin
                    ne = p[0]; np[0] = e;
                    if (ne) begin np = np | 8'h30; nx[15:8] = 8'd0; ny[15:8] = 8'd0; end
                end
                X_TAX: ldx(a);
                X_TAY: ldy(a);
                X_TXA: lda(x);
                X_TYA: lda(y);
                X_TXY: ldy(x);
                X_TYX: ldx(y);
                X_TSX: ldx(s);
                X_TXS: ns = e ? {8'h01, x[7:0]} : x;
                X_TCD: begin nd = a; nz16(a); end
                X_TDC: begin na = d; nz16(d); end
                X_TCS: ns = e ? {8'h01, a[7:0]} : a;
                X_TSC: begin na = s; nz16(s); end
                X_XBA: begin na = {a[7:0], a[15:8]}; nz8(a[15:8]); end
                X_INX: ldx(x + 16'd1);
                X_INY: ldy(y + 16'd1);
                X_DEX: ldx(x - 16'd1);
                X_DEY: ldy(y - 16'd1);
                X_PLA: lda(opnd);
                X_PLX: ldx(opnd);
                X_PLY: ldy(opnd);
                X_PLP: setp(din_x);
                X_PLB: begin ndbr = din_x; nz8(din_x); end
                X_PLD: begin nd = {din_x, dl}; nz16({din_x, dl}); end
                X_JMP: npc = {din_x, tl};
                X_JML: begin npc = {th, tl}; npbr = din_x; end
                X_JMPD: npc = {din_x, dl};
                X_JMLD: begin npc = {dh, dl}; npbr = din_x; end
                X_JSR: npc = {th, tl};
                X_JSL: begin npc = {th, tl}; npbr = tb; end
                X_RTS: npc = {dh, dl} + 16'd1;
                X_RTL: begin npc = {dh, dl} + 16'd1; npbr = din_x; end
                X_RTI: if (e) npc = {din_x, dl}; else begin npc = {dh, dl}; npbr = din_x; end
                X_BR:  if (br_taken && x_io) npc = br_to;
                X_BRL: npc = pc + {th, tl};
                X_VEC: begin npc = {din_x, dl}; npbr = 8'd0; np[2] = 1'b1; np[3] = 1'b0; end
                X_MVN, X_MVP: begin
                    ndbr = tl;
                    if (x_opx == X_MVN) begin nx = x + 16'd1; ny = y + 16'd1; end
                    else begin nx = x - 16'd1; ny = y - 16'd1; end
                    if (x8) begin nx[15:8] = 8'd0; ny[15:8] = 8'd0; end
                    na = a - 16'd1;
                    if (na != 16'hffff) npc = pc - 16'd3;
                end
                default: ;
                endcase
                if (ne) ns[15:8] = 8'h01;
            end
            a <= na; x <= nx; y <= ny; s <= ns; d <= nd; p <= np; e <= ne; pc <= npc;
            dbr <= ndbr; pbr <= npbr; dl <= ndl; dh <= ndh;
        end
    end

    wire unused = &{1'b0, ea1[0]};
endmodule
`default_nettype wire
