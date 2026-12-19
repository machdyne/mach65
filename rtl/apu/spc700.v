/*
 * mach65 -- the SPC700 core: the SNES's sound processor, every
 * instruction and every bus cycle as model/spc700.c has them.
 *
 * One `ce` is one bus cycle: it comes at the cycle's end, with `din`
 * the byte read if the cycle reads. Between them the core shows the
 * cycle on its outputs:
 *
 *   kind   0 read, 1 write, 2 internal (no address, nothing happens)
 *   addr   16 bits;  dout  the byte a write writes
 *   ready  the outputs are the cycle's: `ce` may come
 *
 * `ready` comes at most four clocks after `ce` (the micro-op ROM is a
 * clock behind its index, and an instruction's end takes two more),
 * so `ce` should come no more often than every five clocks: on the
 * SNES there are about 24 pixel clocks to a cycle of the sound
 * processor.
 *
 * The sequences of cycles are microcode (rtl/apu/spc700_uc.vh, written
 * by tools/spcuc.py); an instruction's effect on the registers happens
 * at its end, here. DIV divides a bit a clock, from its second cycle
 * on, and is done long before its last.
 *
 * Sources: SNESDEV (the instruction set), SST-SPC (the bus in each
 * cycle; DIV's, DAA's and DAS's results).
 */
`default_nettype none
module spc700 (
    input  wire        clk,
    input  wire        rst,             // the registers cleared; PC from FFFEh-FFFFh (the first cycles read it)
    input  wire        ce,
    input  wire [7:0]  din,
    output wire [1:0]  kind,
    output wire [15:0] addr,
    output wire [7:0]  dout,
    output wire        ready,
    output wire        sync,            // this cycle fetches an opcode
    // for the benches
    output reg  [15:0] pc,
    output reg  [7:0]  a,
    output reg  [7:0]  x,
    output reg  [7:0]  y,
    output reg  [7:0]  sp,
    output reg  [7:0]  psw
);
`include "spc700_uc.vh"

    reg  [10:0] upc;
    reg  [19:0] uop;
    reg         uv;                 // uop is upc's
    reg  [7:0]  op, t, u, d, d2, eal, eah;
    reg  [1:0]  rstv;               // reset: the vector's two bytes to read
    wire [1:0]  u_bus  = uop[1:0];
    wire [4:0]  u_addr = uop[6:2];
    wire        u_pcinc = uop[7];
    wire [2:0]  u_lat  = uop[10:8];
    wire [3:0]  u_wsrc = uop[14:11];
    wire [1:0]  u_sp   = uop[16:15];
    wire        u_skip = uop[17];
    wire        u_act  = uop[18];
    wire        u_end  = uop[19];

    wire [3:0]  row = op[7:4], col = op[3:0];
    wire [2:0]  ar = op[7:5];       // the arithmetic rows: OR AND EOR CMP ADC SBC (ASL ROL LSR ROR DEC INC)
    wire [7:0]  dpg = psw[5] ? 8'h01 : 8'h00;

    // ---- the address ----
    reg  [15:0] ad;
    wire [15:0] abs = {u, t};
    wire [15:0] ptr = {eah, eal};
    wire [15:0] vec = 16'hffde - {11'd0, op[7:4], 1'b0};
    always @* begin
        case (u_addr)
        ADDR_PC:    ad = pc;
        ADDR_DPT:   ad = {dpg, t};
        ADDR_DPT1:  ad = {dpg, t + 8'd1};
        ADDR_DPU:   ad = {dpg, u};
        ADDR_DPTX:  ad = {dpg, t + x};
        ADDR_DPTX1: ad = {dpg, t + x + 8'd1};
        ADDR_DPTY:  ad = {dpg, t + y};
        ADDR_DPX:   ad = {dpg, x};
        ADDR_DPY:   ad = {dpg, y};
        ADDR_ABS:   ad = abs;
        ADDR_ABSX:  ad = abs + {8'd0, x};
        ADDR_ABSX1: ad = abs + {8'd0, x} + 16'd1;
        ADDR_ABSY:  ad = abs + {8'd0, y};
        ADDR_M13:   ad = {3'd0, u[4:0], t};
        ADDR_PTR:   ad = ptr;
        ADDR_PTRY:  ad = ptr + {8'd0, y};
        ADDR_STK:   ad = {8'h01, sp};
        ADDR_STKP:  ad = {8'h01, sp + 8'd1};
        ADDR_VEC:   ad = vec;
        default:    ad = vec + 16'd1;
        endcase
    end

    // ---- the arithmetic ----
    // {psw, result} of OR AND EOR CMP ADC SBC on two bytes
    function [15:0] alu;
        input [2:0] o;
        input [7:0] p, l, r;
        reg [8:0] s;
        reg [7:0] rr, q;
        reg       h;
        begin
            q = p; rr = l;
            case (o)
            3'd0: rr = l | r;
            3'd1: rr = l & r;
            3'd2: rr = l ^ r;
            3'd3: begin s = {1'b0, l} + {1'b0, ~r} + 9'd1; q[0] = s[8]; rr = s[7:0]; end
            default: begin
                s = {1'b0, l} + {1'b0, (o == 3'd4) ? r : ~r} + {8'd0, p[0]};
                h = ({1'b0, l[3:0]} + {1'b0, (o == 3'd4) ? r[3:0] : ~r[3:0]} + {4'd0, p[0]}) > 5'd15;
                q[3] = h;
                q[6] = ~(l[7] ^ ((o == 3'd4) ? r[7] : ~r[7])) & (l[7] ^ s[7]);
                q[0] = s[8];
                rr = s[7:0];
            end
            endcase
            q[7] = rr[7]; q[1] = (rr == 8'd0);
            alu = {q, (o == 3'd3) ? l : rr};
        end
    endfunction
    // {psw, result} of ASL ROL LSR ROR DEC INC
    function [15:0] shf;
        input [2:0] o;
        input [7:0] p, v;
        reg [7:0] q, r;
        begin
            q = p;
            case (o)
            3'd0: begin q[0] = v[7]; r = {v[6:0], 1'b0}; end
            3'd1: begin q[0] = v[7]; r = {v[6:0], p[0]}; end
            3'd2: begin q[0] = v[0]; r = {1'b0, v[7:1]}; end
            3'd3: begin q[0] = v[0]; r = {p[0], v[7:1]}; end
            3'd4: r = v - 8'd1;
            default: r = v + 8'd1;
            endcase
            q[7] = r[7]; q[1] = (r == 8'd0);
            shf = {q, r};
        end
    endfunction
    function [7:0] nzf;
        input [7:0] p, v;
        begin nzf = {v[7], p[6:2], v == 8'd0, p[0]}; end
    endfunction
    function [7:0] nzw;
        input [7:0] p;
        input [15:0] v;
        begin nzw = {v[15], p[6:2], v == 16'd0, p[0]}; end
    endfunction

    wire [2:0]  k = u[7:5];                   // m.b's bit
    wire        mbit = d[k];
    wire [15:0] alu_m = alu(ar, psw, d2, d);  // op mem,mem / mem,#i
    wire [15:0] shf_m = shf(ar, psw, d);
    wire [15:0] ya = {y, a};
    wire [15:0] mw = {d2, d};
    wire [15:0] incw = mw + ((row == 4'h3) ? 16'd1 : 16'hffff);

    // the byte a write writes, where it is computed
    reg  [7:0]  res, resh;
    always @* begin
        res = d; resh = incw[15:8];
        case (col)
        4'h2: res = row[0] ? (d & ~(8'd1 << row[3:1])) : (d | (8'd1 << row[3:1]));
        4'h8, 4'h9: res = alu_m[7:0];
        4'ha: res = (row == 4'hc) ? ((d & ~(8'd1 << k)) | ({7'd0, psw[0]} << k)) :
                    (row == 4'he) ? (d ^ (8'd1 << k)) : incw[7:0];
        4'hb, 4'hc: res = shf_m[7:0];
        4'he: res = (row == 4'h0) ? (d | a) : (row == 4'h4) ? (d & ~a) : (d - 8'd1);
        default: ;
        endcase
    end

    // a branch taken
    reg taken;
    always @* begin
        taken = 1'b0;
        if (col == 4'h0) begin
            case (row)
            4'h1: taken = !psw[7]; 4'h3: taken = psw[7];
            4'h5: taken = !psw[6]; 4'h7: taken = psw[6];
            4'h9: taken = !psw[0]; 4'hb: taken = psw[0];
            4'hd: taken = !psw[1]; 4'hf: taken = psw[1];
            default: taken = 1'b0;
            endcase
        end else if (col == 4'h3) taken = d[row[3:1]] == !row[0];
        else if (op == 8'h2e || op == 8'hde) taken = d != a;
        else if (op == 8'h6e) taken = d != 8'd1;
        else if (op == 8'hfe) taken = y != 8'd1;
        else if (op == 8'h2f) taken = 1'b1;
    end

    // ---- DIV: a sequential divider, 16 clocks ----
    reg  [4:0]  dv_n;
    reg  [15:0] dv_q;
    reg  [9:0]  dv_r;
    reg  [8:0]  dv_d;
    reg         dv_ovf;
    wire [10:0] dv_t = {dv_r, dv_q[15]};
    wire        dv_ge = dv_t >= {2'd0, dv_d};

    // ---- the outputs ----
    wire        busc = uv && !u_end;
    assign ready = busc;
    assign kind = busc ? u_bus : 2'd2;
    assign addr = ad;
    assign sync = (upc == 11'd0);
    reg  [7:0] wd;
    always @* begin
        case (u_wsrc)
        WSRC_A: wd = a;
        WSRC_X: wd = x;
        WSRC_Y: wd = y;
        WSRC_PCL: wd = pc[7:0];
        WSRC_PCH: wd = pc[15:8];
        WSRC_PSW: wd = psw;
        WSRC_D: wd = d;
        WSRC_RES: wd = res;
        default: wd = resh;
        endcase
    end
    assign dout = wd;

    // the effects at an instruction's end
    wire [15:0] alu_a = alu(ar, psw, a, d);
    wire [15:0] shf_a = shf(ar, psw, a);
    wire [16:0] ws = {1'b0, ya} + {1'b0, (row == 4'h9) ? ~mw : mw} + {16'd0, row == 4'h9};
    wire [12:0] wh = {1'b0, ya[11:0]} + {1'b0, (row == 4'h9) ? ~mw[11:0] : mw[11:0]} + {12'd0, row == 4'h9};
    wire [16:0] wc = {1'b0, ya} + {1'b0, ~mw} + 17'd1;
    wire [7:0]  sub_x = x - d, sub_y = y - d, sub_t = a - d;
    wire [15:0] mul = y * a;
    reg  [7:0]  daa;
    reg         daac;
    always @* begin
        daa = a; daac = psw[0];
        if (op == 8'hdf) begin
            if (psw[0] || a > 8'h99) begin daa = daa + 8'h60; daac = 1'b1; end
            if (psw[3] || daa[3:0] > 4'd9) daa = daa + 8'd6;
        end else begin
            if (!psw[0] || a > 8'h99) begin daa = daa - 8'h60; daac = 1'b0; end
            if (!psw[3] || daa[3:0] > 4'd9) daa = daa - 8'd6;
        end
    end
    wire [7:0] div_a = dv_ovf ? 8'd255 - dv_q[7:0] : dv_q[7:0];
    wire [7:0] div_y = dv_ovf ? x + dv_r[7:0] : dv_r[7:0];

    task cmpf;
        input [7:0] l, r;
        reg [8:0] s;
        begin s = {1'b0, l} + {1'b0, ~r} + 9'd1; psw <= {s[7], psw[6:2], s[7:0] == 8'd0, s[8]}; end
    endtask

    always @(posedge clk) begin
        uop <= spc_uc(upc);
        uv <= 1'b1;
        if (dv_n != 5'd0) begin
            dv_q <= {dv_q[14:0], dv_ge};
            dv_r <= dv_ge ? dv_t[9:0] - {1'b0, dv_d} : dv_t[9:0];
            dv_n <= dv_n - 5'd1;
        end
        if (rst) begin
            upc <= 11'd0; uv <= 1'b0; rstv <= 2'd2;
            a <= 8'd0; x <= 8'd0; y <= 8'd0; sp <= 8'hef; psw <= 8'd0; dv_n <= 5'd0;
            pc <= 16'hfffe;
        end else if (rstv != 2'd0) begin
            // the reset vector: two reads, as the opcode fetch reads, into PC
            if (ce) begin
                rstv <= rstv - 2'd1;
                if (rstv == 2'd2) begin t <= din; pc <= 16'hffff; end
                else pc <= {din, t};
            end
        end else if (ce && busc) begin
            if (u_pcinc) pc <= pc + 16'd1;
            case (u_sp)
            SP_PUSH: sp <= sp - 8'd1;
            SP_POP: sp <= sp + 8'd1;
            default: ;
            endcase
            if (u_bus == BUS_RD) case (u_lat)
                LAT_T: t <= din;
                LAT_U: u <= din;
                LAT_D: d <= din;
                LAT_D2: d2 <= din;
                LAT_EAL: eal <= din;
                LAT_EAH: eah <= din;
                default: ;
            endcase
            if (u_act) begin
                // DIV: which division (see model/spc700.c), then 16 steps
                dv_n <= 5'd16; dv_r <= 10'd0;
                if ({1'b0, y} < {x, 1'b0}) begin dv_q <= ya; dv_d <= {1'b0, x}; dv_ovf <= 1'b0; end
                else begin dv_q <= ya - {x[6:0], 9'd0}; dv_d <= 9'd256 - {1'b0, x}; dv_ovf <= 1'b1; end
            end
            uv <= 1'b0;
            if (upc == 11'd0) begin op <= din; upc <= spc_start(din); end
            else if (upc == 11'd2) upc <= UC_STOP;
            else if (u_skip && !taken) upc <= upc + 11'd3;
            else upc <= upc + 11'd1;
        end else if (uv && u_end) begin
            // ---- the instruction's effect ----
            uv <= 1'b0;
            upc <= (op == 8'hef || op == 8'hff) ? UC_STOP : 11'd0;
            if (taken && (col == 4'h0 || col == 4'h3 || op == 8'h2e || op == 8'hde || op == 8'h6e || op == 8'hfe || op == 8'h2f))
                pc <= pc + {{8{u[7]}}, u};
            case (col)
            4'h0: case (row)
                4'h2: psw[5] <= 1'b0;
                4'h4: psw[5] <= 1'b1;
                4'h6: psw[0] <= 1'b0;
                4'h8: psw[0] <= 1'b1;
                4'ha: psw[2] <= 1'b1;
                4'hc: psw[2] <= 1'b0;
                4'he: begin psw[6] <= 1'b0; psw[3] <= 1'b0; end
                default: ;
                endcase
            4'h1: pc <= abs;
            4'h2, 4'h3: ;                // memory and branches only
            4'h4, 4'h5, 4'h6, 4'h7:
                if (row == 4'he || row == 4'hf) begin a <= d; psw <= nzf(psw, d); end
                else if (row < 4'hc) begin psw <= alu_a[15:8]; a <= alu_a[7:0]; end
            4'h8:
                if (row < 4'hc) begin
                    if (!row[0]) begin psw <= alu_a[15:8]; a <= alu_a[7:0]; end
                    else psw <= alu_m[15:8];
                end else case (row)
                    4'hc: cmpf(x, d);
                    4'he: begin a <= d; psw <= nzf(psw, d); end
                    4'hf: begin x <= d; psw <= nzf(psw, d); end
                    default: ;
                endcase
            4'h9:
                if (row < 4'hc) psw <= alu_m[15:8];
                else if (row == 4'he || row == 4'hf) begin x <= d; psw <= nzf(psw, d); end
            4'ha: case (row)
                4'h0: psw[0] <= psw[0] | mbit;
                4'h2: psw[0] <= psw[0] | !mbit;
                4'h4: psw[0] <= psw[0] & mbit;
                4'h6: psw[0] <= psw[0] & !mbit;
                4'h8: psw[0] <= psw[0] ^ mbit;
                4'ha: psw[0] <= mbit;
                4'h1, 4'h3: psw <= nzw(psw, incw);
                4'h5: psw <= {wc[15], psw[6:2], wc[15:0] == 16'd0, wc[16]};
                4'h7, 4'h9: begin
                    a <= ws[7:0]; y <= ws[15:8];
                    psw <= {ws[15], ~(ya[15] ^ ((row == 4'h9) ? ~mw[15] : mw[15])) & (ya[15] ^ ws[15]),
                            psw[5:4], wh[12], psw[2], ws[15:0] == 16'd0, ws[16]};
                end
                4'hb: begin a <= d; y <= d2; psw <= nzw(psw, mw); end
                default: ;
                endcase
            4'hb, 4'hc:
                if (row < 4'hc) begin
                    if (col == 4'hc && row[0]) begin a <= shf_a[7:0]; psw <= shf_a[15:8]; end
                    else psw <= shf_m[15:8];
                end else case ({col[0], row[1:0]})
                    3'b1_10, 3'b1_11: begin y <= d; psw <= nzf(psw, d); end        // MOV Y,d  MOV Y,d+X
                    3'b0_01: begin y <= y - 8'd1; psw <= nzf(psw, y - 8'd1); end   // DEC Y
                    3'b0_10: begin y <= d; psw <= nzf(psw, d); end                 // MOV Y,!a
                    3'b0_11: begin y <= y + 8'd1; psw <= nzf(psw, y + 8'd1); end   // INC Y
                    default: ;
                endcase
            4'hd: case (row)
                4'h1: begin x <= x - 8'd1; psw <= nzf(psw, x - 8'd1); end
                4'h3: begin x <= x + 8'd1; psw <= nzf(psw, x + 8'd1); end
                4'h5: begin x <= a; psw <= nzf(psw, a); end
                4'h7: begin a <= x; psw <= nzf(psw, x); end
                4'h8: begin y <= d; psw <= nzf(psw, d); end
                4'h9: begin x <= sp; psw <= nzf(psw, sp); end
                4'ha: cmpf(y, d);
                4'hb: sp <= x;
                4'hc: begin x <= d; psw <= nzf(psw, d); end
                4'hd: begin a <= y; psw <= nzf(psw, y); end
                4'he: psw[0] <= !psw[0];
                4'hf: begin y <= a; psw <= nzf(psw, a); end
                default: ;
                endcase
            4'he: case (row)
                4'h0, 4'h4: psw <= nzf(psw, sub_t);
                4'h1, 4'h3: cmpf(x, d);
                4'h5, 4'h7: cmpf(y, d);
                4'hf: y <= y - 8'd1;
                4'h8: psw <= d;
                4'ha: a <= d;
                4'hc: x <= d;
                4'he: y <= d;
                4'h9: begin
                    a <= div_a; y <= div_y;
                    psw <= {div_a[7], y >= x, psw[5:4], y[3:0] >= x[3:0], psw[2], div_a == 8'd0, psw[0]};
                end
                4'hb: begin a <= daa; psw <= {daa[7], psw[6:2], daa == 8'd0, daac}; end
                default: ;
                endcase
            default: case (row)          // column F
                4'h0: begin pc <= abs; psw <= {psw[7:5], 1'b1, psw[3], 1'b0, psw[1:0]}; end
                4'h1: pc <= mw;
                4'h3, 4'h5, 4'h6: pc <= abs;
                4'h4: pc <= {8'hff, t};
                4'h7: begin psw <= d; pc <= abs; end
                4'h9: begin a <= {a[3:0], a[7:4]}; psw <= nzf(psw, {a[3:0], a[7:4]}); end
                4'ha: x <= x + 8'd1;
                4'hb: begin a <= d; x <= x + 8'd1; psw <= nzf(psw, d); end
                4'hc: begin a <= mul[7:0]; y <= mul[15:8]; psw <= nzf(psw, mul[15:8]); end
                4'hd: begin a <= daa; psw <= {daa[7], psw[6:2], daa == 8'd0, daac}; end
                default: ;
                endcase
            endcase
        end
    end
endmodule
`default_nettype wire
