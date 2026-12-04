/*
 * mach65 -- m65, the 8-bit core: a 6502 as MOS made it, every opcode,
 * the undocumented ones included, with the bus doing in each cycle
 * what the real one does.
 *
 *   DECIMAL = 0   the NES's processor: the D flag is there, ADC and
 *                 SBC do not look at it
 *   DECIMAL = 1   the plain 6502
 *
 * One `ce` is one cycle: it comes at the cycle's end, when `din` is
 * the byte read. `addr`, `rw` and `dout` are registers and hold for
 * the whole of the next cycle, so a memory has from one `ce` to the
 * next to answer, and a write is done with the `ce` that ends its
 * cycle. `nmi` and `irq` are levels, 1 = asserted, looked at with
 * each `ce`.
 *
 * It is a state machine a cycle at a time; the model (model/m65.c) is
 * written an instruction at a time. sim/m65_vec.cpp runs both against
 * the same tests.
 *
 * Sources: MOS-PM, MOS-HM (appendix A: what the bus does in each
 * cycle of each addressing mode), UNINT, SST-65 (observed behaviour),
 * NESDEV-INT (when interrupts are looked at).
 */
`default_nettype none
module m65 #(
    parameter DECIMAL = 0,
    // the two unstable opcodes' constant: it differs from chip to chip.
    // EEh is what SST-65 has; the NES's processor shows FFh for ABh.
    parameter [7:0] ANE_CONST = 8'hee,
    parameter [7:0] LXA_CONST = 8'hee
) (
    input  wire        clk,
    input  wire        ce,
    input  wire        rdy,         // 0 with ce: this cycle the processor waits (it still sees nmi)
    input  wire        rst,         // power-on: held for a clock or more; registers cleared, then the reset sequence
    input  wire        res,         // the reset line alone: the reset sequence, registers kept
    input  wire        nmi,
    input  wire        irq,
    output reg  [15:0] addr,
    output reg         rw,          // 1 = read
    output reg  [7:0]  dout,
    input  wire [7:0]  din,
    output wire        sync,        // this cycle fetches an opcode
    output wire        jammed
);
`include "m65_dec.vh"

    localparam [3:0] S_T0 = 4'd0,  S_T1 = 4'd1,  S_ABS2 = 4'd2, S_ZPI = 4'd3,
                     S_PTRL = 4'd4, S_PTRH = 4'd5, S_FIX = 4'd6, S_RD = 4'd7,
                     S_WOLD = 4'd8, S_WR = 4'd9,  S_BR2 = 4'd10, S_BR3 = 4'd11,
                     S_SPEC = 4'd12, S_JAM = 4'd13;

    reg [3:0]  state;
    reg [2:0]  sc;                  // the step within S_SPEC
    reg [7:0]  ir;
    reg [15:0] pc;
    reg [7:0]  a, x, y, s;
    reg        fc, fz, fi, fd, fv, fn;
    reg [7:0]  adl, adh;            // the operand's address
    reg [7:0]  ba;                  // a zero page pointer
    reg [7:0]  dl;                  // a byte kept between cycles
    reg        pgx;               // the index carried into the high byte
    reg [1:0]  intseq;              // this BRK is 1 an interrupt, 2 the reset
    reg        vecnmi;
    reg        nmi_prev, nmi_latch;
    reg        pend_r;              // an interrupt was wanted at the last ce
    reg        pend0;               // ... at the ce of the opcode fetch
    reg        take;                // the next fetch is an interrupt instead
    reg        rstp;

    assign sync = (state == S_T0);
    assign jammed = (state == S_JAM);

    wire [12:0] dec = m65_dec(ir);
    wire [6:0]  op   = dec[12:6];
    wire [3:0]  am   = dec[5:2];
    wire [1:0]  kind = dec[1:0];

    wire [7:0] p_now = {fn, fv, 1'b1, 1'b0, fd, fi, fz, fc};
    wire [7:0] idx = (am == AM_ZPX || am == AM_ABX || am == AM_IZX) ? x : y;

    // ---- arithmetic ----
    // {n, v, z, c, result}
    function [11:0] f_adc;
        input [7:0] ai;
        input [7:0] mi;
        input       ci;
        input       dec_on;
        reg [8:0] sum;
        reg [5:0] al;
        reg [5:0] ah;
        reg       n, v, z, c;
        reg [7:0] r;
        begin
            sum = ai + mi + ci;
            if (dec_on) begin
                // the NMOS part's decimal mode: Z from the binary sum,
                // N and V from the high digit before its correction
                al = ai[3:0] + mi[3:0] + ci;
                if (al > 6'd9) al = al + 6'd6;
                ah = ai[7:4] + mi[7:4] + (al > 6'd15);
                z = (sum[7:0] == 8'd0);
                n = ah[3];
                v = ~(ai[7] ^ mi[7]) & (ai[7] ^ ah[3]);
                if (ah > 6'd9) ah = ah + 6'd6;
                c = (ah > 6'd15);
                r = {ah[3:0], al[3:0]};
            end else begin
                r = sum[7:0];
                c = sum[8];
                v = ~(ai[7] ^ mi[7]) & (ai[7] ^ sum[7]);
                n = sum[7];
                z = (sum[7:0] == 8'd0);
            end
            f_adc = {n, v, z, c, r};
        end
    endfunction

    function [11:0] f_sbc;
        input [7:0] ai;
        input [7:0] mi;
        input       ci;
        input       dec_on;
        reg [11:0] b;
        reg signed [5:0] al, ah;
        begin
            b = f_adc(ai, ~mi, ci, 1'b0);       // the flags are the binary ones
            f_sbc = b;
            if (dec_on) begin
                al = $signed({2'b00, ai[3:0]}) - $signed({2'b00, mi[3:0]}) - $signed({5'd0, !ci});
                ah = $signed({2'b00, ai[7:4]}) - $signed({2'b00, mi[7:4]});
                if (al < 0) begin al = al - 6'sd6; ah = ah - 6'sd1; end
                if (ah < 0) ah = ah - 6'sd6;
                f_sbc = {b[11:8], ah[3:0], al[3:0]};
            end
        end
    endfunction

    wire dmode = (DECIMAL != 0) && fd;

    // The operand an operation works on: the byte just read, the byte
    // kept from the cycle before (read-modify-write), or A.
    wire [7:0] m = (am == AM_ACC) ? a : (state == S_WOLD) ? dl : din;

    reg [7:0] a_n, x_n, y_n, s_n, wval;
    reg       c_n, z_n, i_n, d_n, v_n, n_n;
    reg [7:0] nzv;
    reg       nzen;
    reg [11:0] ar;
    reg [7:0] t8;
    always @* begin
        a_n = a; x_n = x; y_n = y; s_n = s;
        c_n = fc; z_n = fz; i_n = fi; d_n = fd; v_n = fv; n_n = fn;
        wval = m; nzv = 8'd0; nzen = 1'b0; ar = 12'd0; t8 = 8'd0;
        case (op)
        OP_LDA: begin a_n = m; nzv = m; nzen = 1'b1; end
        OP_LDX: begin x_n = m; nzv = m; nzen = 1'b1; end
        OP_LDY: begin y_n = m; nzv = m; nzen = 1'b1; end
        OP_LAX: begin a_n = m; x_n = m; nzv = m; nzen = 1'b1; end
        OP_TAX: begin x_n = a; nzv = a; nzen = 1'b1; end
        OP_TAY: begin y_n = a; nzv = a; nzen = 1'b1; end
        OP_TXA: begin a_n = x; nzv = x; nzen = 1'b1; end
        OP_TYA: begin a_n = y; nzv = y; nzen = 1'b1; end
        OP_TSX: begin x_n = s; nzv = s; nzen = 1'b1; end
        OP_TXS: s_n = x;
        OP_ORA: begin a_n = a | m; nzv = a_n; nzen = 1'b1; end
        OP_AND: begin a_n = a & m; nzv = a_n; nzen = 1'b1; end
        OP_EOR: begin a_n = a ^ m; nzv = a_n; nzen = 1'b1; end
        OP_ADC: begin ar = f_adc(a, m, fc, dmode); a_n = ar[7:0]; {n_n, v_n, z_n, c_n} = ar[11:8]; end
        OP_SBC: begin ar = f_sbc(a, m, fc, dmode); a_n = ar[7:0]; {n_n, v_n, z_n, c_n} = ar[11:8]; end
        OP_CMP: begin t8 = a - m; c_n = (a >= m); nzv = t8; nzen = 1'b1; end
        OP_CPX: begin t8 = x - m; c_n = (x >= m); nzv = t8; nzen = 1'b1; end
        OP_CPY: begin t8 = y - m; c_n = (y >= m); nzv = t8; nzen = 1'b1; end
        OP_BIT: begin n_n = m[7]; v_n = m[6]; z_n = ((a & m) == 8'd0); end
        OP_INX: begin x_n = x + 8'd1; nzv = x_n; nzen = 1'b1; end
        OP_INY: begin y_n = y + 8'd1; nzv = y_n; nzen = 1'b1; end
        OP_DEX: begin x_n = x - 8'd1; nzv = x_n; nzen = 1'b1; end
        OP_DEY: begin y_n = y - 8'd1; nzv = y_n; nzen = 1'b1; end
        OP_ASL: begin wval = {m[6:0], 1'b0}; c_n = m[7]; nzv = wval; nzen = 1'b1; if (am == AM_ACC) a_n = wval; end
        OP_LSR: begin wval = {1'b0, m[7:1]}; c_n = m[0]; nzv = wval; nzen = 1'b1; if (am == AM_ACC) a_n = wval; end
        OP_ROL: begin wval = {m[6:0], fc};   c_n = m[7]; nzv = wval; nzen = 1'b1; if (am == AM_ACC) a_n = wval; end
        OP_ROR: begin wval = {fc, m[7:1]};   c_n = m[0]; nzv = wval; nzen = 1'b1; if (am == AM_ACC) a_n = wval; end
        OP_INC: begin wval = m + 8'd1; nzv = wval; nzen = 1'b1; end
        OP_DEC: begin wval = m - 8'd1; nzv = wval; nzen = 1'b1; end
        OP_CLC: c_n = 1'b0;
        OP_SEC: c_n = 1'b1;
        OP_CLI: i_n = 1'b0;
        OP_SEI: i_n = 1'b1;
        OP_CLV: v_n = 1'b0;
        OP_CLD: d_n = 1'b0;
        OP_SED: d_n = 1'b1;
        // stores
        OP_STA: wval = a;
        OP_STX: wval = x;
        OP_STY: wval = y;
        OP_SAX: wval = a & x;
        // the undocumented ones: two documented operations at once
        OP_SLO: begin wval = {m[6:0], 1'b0}; c_n = m[7]; a_n = a | wval; nzv = a_n; nzen = 1'b1; end
        OP_RLA: begin wval = {m[6:0], fc};   c_n = m[7]; a_n = a & wval; nzv = a_n; nzen = 1'b1; end
        OP_SRE: begin wval = {1'b0, m[7:1]}; c_n = m[0]; a_n = a ^ wval; nzv = a_n; nzen = 1'b1; end
        OP_RRA: begin wval = {fc, m[7:1]}; ar = f_adc(a, wval, m[0], dmode); a_n = ar[7:0]; {n_n, v_n, z_n, c_n} = ar[11:8]; end
        OP_DCP: begin wval = m - 8'd1; t8 = a - wval; c_n = (a >= wval); nzv = t8; nzen = 1'b1; end
        OP_ISC: begin wval = m + 8'd1; ar = f_sbc(a, wval, fc, dmode); a_n = ar[7:0]; {n_n, v_n, z_n, c_n} = ar[11:8]; end
        OP_ANC: begin a_n = a & m; nzv = a_n; nzen = 1'b1; c_n = a_n[7]; end
        OP_ALR: begin t8 = a & m; a_n = {1'b0, t8[7:1]}; c_n = t8[0]; nzv = a_n; nzen = 1'b1; end
        OP_ARR: begin
            // AND, then rotate right; the flags come out of the
            // adder's wiring and not the shifter's
            t8 = a & m;
            a_n = {fc, t8[7:1]};
            if (dmode) begin
                z_n = (a_n == 8'd0);
                n_n = fc;
                v_n = t8[6] ^ a_n[6];
                if (({1'b0, t8[3:0]} + {4'd0, t8[0]}) > 5'd5) a_n[3:0] = a_n[3:0] + 4'd6;
                if (({1'b0, t8[7:4]} + {4'd0, t8[4]}) > 5'd5) begin a_n[7:4] = a_n[7:4] + 4'd6; c_n = 1'b1; end
                else c_n = 1'b0;
            end else begin
                nzv = a_n; nzen = 1'b1;
                c_n = a_n[6];
                v_n = a_n[6] ^ a_n[5];
            end
        end
        OP_SBX: begin t8 = a & x; c_n = (t8 >= m); x_n = t8 - m; nzv = x_n; nzen = 1'b1; end
        OP_LAS: begin t8 = m & s; a_n = t8; x_n = t8; s_n = t8; nzv = t8; nzen = 1'b1; end
        // the unstable ones
        OP_ANE: begin a_n = (a | ANE_CONST) & x & m; nzv = a_n; nzen = 1'b1; end
        OP_LXA: begin a_n = (a | LXA_CONST) & m; x_n = a_n; nzv = a_n; nzen = 1'b1; end
        default: ;
        endcase
        if (nzen) begin n_n = nzv[7]; z_n = (nzv == 8'd0); end
    end

    wire is_sh = (op == OP_SHA || op == OP_SHX || op == OP_SHY || op == OP_TAS);
    wire special = (op == OP_BRK || op == OP_JSR || op == OP_JMP || op == OP_RTS || op == OP_RTI ||
                    op == OP_PHA || op == OP_PHP || op == OP_PLA || op == OP_PLP || op == OP_JAM);

    // a branch: which flag, and which way, from the opcode
    wire br_flag = (ir[7:6] == 2'd0) ? fn : (ir[7:6] == 2'd1) ? fv : (ir[7:6] == 2'd2) ? fc : fz;
    wire br_taken = (br_flag == ir[5]);

    // interrupts: an edge on nmi is remembered; irq is a level, and
    // counts only while I is clear (the I of before this cycle)
    wire nmi_l  = nmi_latch | (nmi & ~nmi_prev);
    wire pend   = nmi_l | (irq & ~fi);

    wire [15:0] pc1 = pc + 16'd1;
    wire [8:0]  adl_idx = {1'b0, adl} + {1'b0, idx};
    wire [8:0]  din_idx = {1'b0, din} + {1'b0, idx};
    wire [7:0]  s1 = s + 8'd1;
    wire [15:0] br_t = pc1 + {{8{din[7]}}, din};
    wire [7:0]  adh1 = adh + 8'd1;
    wire [7:0]  sh_reg = (op == OP_SHX) ? x : (op == OP_SHY) ? y : (a & x);
    wire [7:0]  sh_val = sh_reg & adh1;

    // After the last cycle of an instruction: the next is a fetch.
    task finish;
        input [15:0] npc;
        input        tk;
        begin
            addr  <= npc;
            rw    <= 1'b1;
            state <= S_T0;
            take  <= tk;
        end
    endtask
    // The operand's address is known: read it, or write it.
    task go_ea;
        input [15:0] ea;
        begin
            addr <= ea;
            if (kind == 2'd2) begin
                rw <= 1'b0; dout <= wval; state <= S_WR;
            end else begin
                rw <= 1'b1; state <= S_RD;
            end
        end
    endtask
    task commit;                    // an operation's registers and flags
        begin
            a <= a_n; x <= x_n; y <= y_n; s <= s_n;
            fc <= c_n; fz <= z_n; fi <= i_n; fd <= d_n; fv <= v_n; fn <= n_n;
        end
    endtask

    always @(posedge clk) begin
        if (rst) begin
            state <= S_T0; sc <= 3'd0; ir <= 8'h00; pc <= 16'd0;
            a <= 8'd0; x <= 8'd0; y <= 8'd0; s <= 8'd0;
            fc <= 1'b0; fz <= 1'b0; fi <= 1'b0; fd <= 1'b0; fv <= 1'b0; fn <= 1'b0;
            adl <= 8'd0; adh <= 8'd0; ba <= 8'd0; dl <= 8'd0; pgx <= 1'b0;
            intseq <= 2'd0; vecnmi <= 1'b0; nmi_prev <= nmi; nmi_latch <= 1'b0;
            pend_r <= 1'b0; pend0 <= 1'b0; take <= 1'b0; rstp <= 1'b1;
            addr <= 16'd0; rw <= 1'b1; dout <= 8'd0;
        end else if (ce) begin
            nmi_prev  <= nmi;
            nmi_latch <= nmi_l;
            pend_r    <= pend;
            // Waiting in the middle of an instruction, what is seen in the
            // last cycle of the wait counts as seen in the cycle before
            // going on. (Waiting before an opcode fetch, that fetch is
            // still a fetch: `take` is not touched.)
            if (!rdy && state == S_T1) pend0 <= pend;
            if (rdy) begin

            case (state)
            S_T0: begin
                pend0 <= pend;
                if (rstp || take) begin
                    ir <= 8'h00;                // a BRK that is not one
                    intseq <= rstp ? 2'd2 : 2'd1;
                    rstp <= 1'b0; take <= 1'b0;
                end else begin
                    ir <= din;
                    intseq <= 2'd0;
                    pc <= pc1;
                    addr <= pc1;
                end
                rw <= 1'b1;
                state <= S_T1;
            end

            // the second cycle always reads the byte after the opcode
            S_T1: begin
                sc <= 3'd1;
                if (op == OP_BR) begin
                    pc <= pc1;
                    if (!br_taken)
                        finish(pc1, pend_r);
                    else begin
                        addr <= pc1; rw <= 1'b1;
                        adl <= br_t[7:0]; adh <= br_t[15:8];
                        pgx <= (br_t[15:8] != pc1[15:8]);
                        state <= S_BR2;
                    end
                end else if (special) begin
                    state <= S_SPEC;
                    case (op)
                    OP_BRK: begin
                        if (intseq == 2'd0) pc <= pc1;
                        addr <= {8'h01, s}; s <= s - 8'd1;
                        if (intseq == 2'd2) rw <= 1'b1;
                        else begin rw <= 1'b0; dout <= (intseq == 2'd0) ? pc1[15:8] : pc[15:8]; end
                    end
                    OP_JSR: begin adl <= din; pc <= pc1; addr <= {8'h01, s}; rw <= 1'b1; end
                    OP_JMP: begin adl <= din; pc <= pc1; addr <= pc1; rw <= 1'b1; end
                    OP_RTS, OP_RTI, OP_PLA, OP_PLP: begin addr <= {8'h01, s}; rw <= 1'b1; end
                    OP_PHA: begin addr <= {8'h01, s}; rw <= 1'b0; dout <= a; s <= s - 8'd1; end
                    OP_PHP: begin addr <= {8'h01, s}; rw <= 1'b0; dout <= p_now | 8'h10; s <= s - 8'd1; end
                    default: begin addr <= 16'hffff; rw <= 1'b1; end    // JAM
                    endcase
                end else case (am)
                    AM_IMP, AM_ACC: begin commit; finish(pc, pend_r); end
                    AM_IMM: begin commit; pc <= pc1; finish(pc1, pend_r); end
                    AM_ZP: begin adl <= din; adh <= 8'd0; pc <= pc1; go_ea({8'd0, din}); end
                    AM_ZPX, AM_ZPY, AM_IZX: begin ba <= din; pc <= pc1; addr <= {8'd0, din}; rw <= 1'b1; state <= S_ZPI; end
                    AM_IZY: begin ba <= din; pc <= pc1; addr <= {8'd0, din}; rw <= 1'b1; state <= S_PTRL; end
                    default: begin adl <= din; pc <= pc1; addr <= pc1; rw <= 1'b1; state <= S_ABS2; end
                endcase
            end

            S_ABS2: begin
                adh <= din; pc <= pc1;
                if (am == AM_ABS)
                    go_ea({din, adl});
                else begin
                    adl <= adl_idx[7:0]; pgx <= adl_idx[8];
                    addr <= {din, adl_idx[7:0]}; rw <= 1'b1;
                    state <= (kind == 2'd1 && !adl_idx[8]) ? S_RD : S_FIX;
                end
            end

            // a dummy read of the zero page address, while the index is added
            S_ZPI: begin
                if (am == AM_IZX) begin
                    ba <= ba + x;
                    addr <= {8'd0, ba + x}; rw <= 1'b1;
                    state <= S_PTRL;
                end else begin
                    adl <= ba + idx; adh <= 8'd0;
                    go_ea({8'd0, ba + idx});
                end
            end

            S_PTRL: begin
                adl <= din;
                addr <= {8'd0, ba + 8'd1}; rw <= 1'b1;
                state <= S_PTRH;
            end

            S_PTRH: begin
                adh <= din;
                if (am == AM_IZX)
                    go_ea({din, adl});
                else begin
                    adl <= adl_idx[7:0]; pgx <= adl_idx[8];
                    addr <= {din, adl_idx[7:0]}; rw <= 1'b1;
                    state <= (kind == 2'd1 && !adl_idx[8]) ? S_RD : S_FIX;
                end
            end

            // the address before the carry was read; now the right one
            S_FIX: begin
                adh <= adh + {7'd0, pgx};
                if (is_sh) begin
                    // a register ANDed with the high byte plus one; where
                    // the index carried, that is the address's high byte too
                    addr <= {pgx ? sh_val : adh, adl};
                    rw <= 1'b0; dout <= sh_val;
                    if (op == OP_TAS) s <= a & x;
                    state <= S_WR;
                end else
                    go_ea({adh + {7'd0, pgx}, adl});
            end

            S_RD: begin
                if (kind == 2'd3) begin
                    dl <= din;
                    rw <= 1'b0; dout <= din;    // the old value goes back first
                    state <= S_WOLD;
                end else begin
                    commit;
                    finish(pc, pend_r);
                end
            end

            S_WOLD: begin
                commit;
                rw <= 1'b0; dout <= wval;
                state <= S_WR;
            end

            S_WR: finish(pc, pend_r);

            S_BR2: begin
                if (!pgx) begin
                    pc <= {adh, adl};
                    finish({adh, adl}, pend0);  // not looked at again: the odd one
                end else begin
                    addr <= {pc[15:8], adl}; rw <= 1'b1;
                    state <= S_BR3;
                end
            end

            S_BR3: begin
                pc <= {adh, adl};
                finish({adh, adl}, pend0 | pend_r);
            end

            S_SPEC: begin
                sc <= sc + 3'd1;
                case (op)
                OP_BRK: case (sc)
                    3'd1: begin
                        addr <= {8'h01, s}; s <= s - 8'd1;
                        if (intseq != 2'd2) begin rw <= 1'b0; dout <= pc[7:0]; end
                    end
                    3'd2: begin
                        // which vector is decided now: an NMI that came
                        // this late takes over a BRK or an IRQ under way
                        // (not during the reset sequence: an NMI edge then
                        // is kept for afterwards, as the model keeps it)
                        if (intseq != 2'd2) begin vecnmi <= nmi_l; nmi_latch <= 1'b0; end
                        addr <= {8'h01, s}; s <= s - 8'd1;
                        if (intseq != 2'd2) begin rw <= 1'b0; dout <= p_now | ((intseq == 2'd0) ? 8'h10 : 8'h00); end
                    end
                    3'd3: begin
                        fi <= 1'b1;
                        addr <= (intseq == 2'd2) ? 16'hfffc : vecnmi ? 16'hfffa : 16'hfffe;
                        rw <= 1'b1;
                    end
                    3'd4: begin adl <= din; addr <= addr + 16'd1; end
                    default: begin pc <= {din, adl}; intseq <= 2'd0; finish({din, adl}, 1'b0); end
                endcase
                OP_JSR: case (sc)
                    3'd1: begin addr <= {8'h01, s}; rw <= 1'b0; dout <= pc[15:8]; s <= s - 8'd1; end
                    3'd2: begin addr <= {8'h01, s}; rw <= 1'b0; dout <= pc[7:0];  s <= s - 8'd1; end
                    3'd3: begin addr <= pc; rw <= 1'b1; end
                    default: begin pc <= {din, adl}; finish({din, adl}, pend_r); end
                endcase
                OP_JMP: case (sc)
                    3'd1: begin
                        if (am == AM_JMP) begin pc <= {din, adl}; finish({din, adl}, pend_r); end
                        else begin adh <= din; addr <= {din, adl}; rw <= 1'b1; end
                    end
                    3'd2: begin dl <= din; addr <= {adh, adl + 8'd1}; end   // no carry: the page wraps
                    default: begin pc <= {din, dl}; finish({din, dl}, pend_r); end
                endcase
                OP_RTS: case (sc)
                    3'd1: begin s <= s1; addr <= {8'h01, s1}; end
                    3'd2: begin adl <= din; s <= s1; addr <= {8'h01, s1}; end
                    3'd3: begin pc <= {din, adl}; addr <= {din, adl}; end
                    default: begin pc <= pc1; finish(pc1, pend_r); end
                endcase
                OP_RTI: case (sc)
                    3'd1: begin s <= s1; addr <= {8'h01, s1}; end
                    3'd2: begin {fn, fv} <= din[7:6]; {fd, fi, fz, fc} <= din[3:0]; s <= s1; addr <= {8'h01, s1}; end
                    3'd3: begin adl <= din; s <= s1; addr <= {8'h01, s1}; end
                    default: begin pc <= {din, adl}; finish({din, adl}, pend_r); end
                endcase
                OP_PHA, OP_PHP: finish(pc, pend_r);
                OP_PLA: case (sc)
                    3'd1: begin s <= s1; addr <= {8'h01, s1}; end
                    default: begin a <= din; fn <= din[7]; fz <= (din == 8'd0); finish(pc, pend_r); end
                endcase
                OP_PLP: case (sc)
                    3'd1: begin s <= s1; addr <= {8'h01, s1}; end
                    default: begin {fn, fv} <= din[7:6]; {fd, fi, fz, fc} <= din[3:0]; finish(pc, pend_r); end
                endcase
                default: case (sc)              // JAM: the bus says FFFF, FFFE, FFFE, then FFFF for ever
                    3'd1: addr <= 16'hfffe;
                    3'd2: addr <= 16'hfffe;
                    default: begin addr <= 16'hffff; state <= S_JAM; end
                endcase
                endcase
            end

            default: ;                          // S_JAM: nothing but a reset helps
            endcase
            end
        end
        if (res && !rst) begin
            state <= S_T0; rstp <= 1'b1; take <= 1'b0;
            nmi_latch <= 1'b0; nmi_prev <= nmi;
            addr <= pc; rw <= 1'b1;
        end
    end
endmodule
`default_nettype wire
