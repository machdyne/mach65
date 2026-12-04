/*
 * mach65 2600 -- the TIA: picture, sound, the fire buttons. A colour
 * clock on each `cc`; the processor's writes on `we`, never on the same
 * clock edge as `cc` (a2600.v puts its access a clock after the third
 * colour clock of its cycle). The model's a26_tia_clock(), a26_tia_write()
 * and a26_tia_read() (model/a2600.c) are this, step for step: the order
 * of the work inside a colour clock is the model's, and why is said
 * there and in docs/a2600.md.
 *
 * A movable object's state is packed in 27 bits for the two functions
 * that step it (`ostep`) and deliver its start (`odeliver`):
 *   [7:0] c (the position counter, count x 4 + quarter, 0 to 159),
 *   [10:8] hold, [13:11] pend, [21:14] r, [25:22] scan (players:
 *   4'hF started, 0 to 7 the bit, 8 idle), [26] main.
 *
 * Sources: A26-FACTS tia.md (as model/a2600.c).
 */
`default_nettype none
module a26_tia (
    input  wire        clk,
    input  wire        rst,
    input  wire        cc,          // a colour clock
    // the processor
    input  wire        we,
    input  wire [5:0]  wreg,
    input  wire [7:0]  wdata,
    input  wire [3:0]  rreg,
    input  wire [7:0]  bus,         // the data bus's last byte: the lines a read does not drive
    output reg  [7:0]  rdata,
    output wire        wsync_o,     // RDY low
    // the fire buttons, 1 released
    input  wire [1:0]  fire_pin,
    // what the clock just put out: bit 8 blank, else the colour's bits 7 to 1
    output reg  [8:0]  out_q,
    output wire [7:0]  hc_o,        // the colour clock the next `cc` makes
    output wire [8:0]  fline_o,     // the line's number counted from the line VSYNC began
    output wire [4:0]  level        // the sound, 0 to 30
);
    // ---- state ----
    reg [7:0]  hc = 8'd0;
    reg        hblank, hmove_latch, wsync;
    reg [1:0]  rsync_cnt;
    reg        hmove_pend;
    reg [7:0]  hmove_age;
    reg [3:0]  ripple;
    reg        rip_run;
    reg [7:0]  vsync, vblank, ctrlpf, pf0, pf1, pf2, colupf, colubk, enabl_new, enabl_old, vdelbl;
    reg [7:0]  nusiz [0:1];
    reg [7:0]  colup [0:1];
    reg [7:0]  refp  [0:1];
    reg [7:0]  grp_new [0:1];
    reg [7:0]  grp_old [0:1];
    reg [7:0]  enam  [0:1];
    reg [7:0]  vdelp [0:1];
    reg [7:0]  resmp [0:1];
    reg [7:0]  hm    [0:4];
    reg [7:0]  audc  [0:1];
    reg [7:0]  audf  [0:1];
    reg [7:0]  audv  [0:1];
    reg [7:0]  gd    [0:1];
    reg [7:0]  vb_d;
    reg        pf_cur, pf_smp;
    reg [5:0]  pf_cell, pf_smp_cell;
    reg [26:0] ost   [0:4];
    reg [4:0]  mlatch;
    reg [1:0]  cx    [0:7];
    reg [8:0]  abits [0:1];
    reg [4:0]  acnt  [0:1];
    reg [1:0]  fire_latch;
    reg [8:0]  fline;
    reg        vs_prev;

    // What other modules read is in registers set the ordinary way; the
    // state itself is worked out with blocking assignments, step after
    // step as the model does, and nothing outside may look at it in the
    // clock edge it changes (a simulator may show the new value there).
    reg [7:0]  hc_q;
    reg [8:0]  fline_q;
    reg [8:0]  out;
    reg        wsync_q;
    assign wsync_o = wsync_q;
    assign hc_o = hc_q;
    assign fline_o = fline_q;
    assign level = (abits[0][8] ? {1'b0, audv[0][3:0]} : 5'd0) + (abits[1][8] ? {1'b0, audv[1][3:0]} : 5'd0);

    // ---- the objects' logic, as the model's functions ----
    function copy_ok;
        input [2:0] nz; input [2:0] n;
        begin
            case (nz)
            3'd1: copy_ok = (n == 3'd1);
            3'd2: copy_ok = (n == 3'd2);
            3'd3: copy_ok = (n == 3'd1 || n == 3'd2);
            3'd4: copy_ok = (n == 3'd3);
            3'd6: copy_ok = (n == 3'd2 || n == 3'd3);
            default: copy_ok = 1'b0;
            endcase
        end
    endfunction

    // the start a decode was waiting for (deliver())
    function [26:0] odeliver;
        input [26:0] s; input [2:0] nz; input [1:0] kind;     // kind: 0 player, 1 missile, 2 ball
        reg [2:0] copy;
        begin
            odeliver = s;
            copy = s[13:11] - 3'd1;
            odeliver[13:11] = 3'd0;
            if (copy == 3'd0 || (kind != 2'd2 && copy_ok(nz, copy))) begin
                odeliver[21:14] = 8'd0;
                if (kind == 2'd0) begin odeliver[25:22] = 4'hf; odeliver[26] = (copy == 3'd0); end
            end
        end
    endfunction

    // the player's scan counter (scan_step()): {trigger RESMP, scan}
    function [4:0] oscan;
        input [26:0] s; input [2:0] nz; input resmp_on;
        reg [1:0] q; reg gate; reg [3:0] sc;
        begin
            q = s[1:0]; sc = s[25:22];
            gate = (nz == 3'd5) ? (q == 2'd1 || q == 2'd3) : (nz == 3'd7) ? (q == 2'd1) : 1'b1;
            oscan = {1'b0, sc};
            if (sc != 4'd8 && gate) begin
                sc = sc + 4'd1;
                oscan = {(sc == 4'd2) && s[26] && resmp_on, sc};
            end
        end
    endfunction

    // one step of the position counter (obj_step()): {trigger RESMP, state}
    function [27:0] ostep;
        input [26:0] s; input [2:0] nz; input [1:0] kind; input resmp_on;
        reg [26:0] n; reg [4:0] sc; reg trig;
        begin
            n = s; trig = 1'b0;
            if (kind == 2'd0) begin sc = oscan(s, nz, resmp_on); n[25:22] = sc[3:0]; trig = sc[4]; end
            if (n[21:14] != 8'd255) n[21:14] = (n[21:14] >= 8'd7) ? 8'd255 : n[21:14] + 8'd1;
            n[7:0] = (n[7:0] == 8'd159) ? 8'd0 : n[7:0] + 8'd1;
            if (n[7:0] == 8'd156) n[13:11] = 3'd1;
            else if (kind != 2'd2 && n[7:0] == 8'd12) n[13:11] = 3'd2;
            else if (kind != 2'd2 && n[7:0] == 8'd28) n[13:11] = 3'd3;
            else if (kind != 2'd2 && n[7:0] == 8'd60) n[13:11] = 3'd4;
            else if (n[1:0] == 2'd0 && n[13:11] != 3'd0) n = odeliver(n, nz, kind);
            ostep = {trig, n};
        end
    endfunction

    // the object's pixel (obj_out())
    function oout;
        input [26:0] s; input [1:0] kind; input [7:0] g; input refl; input en; input [1:0] wsz; input hide;
        reg [2:0] b;
        begin
            if (kind == 2'd0) begin
                b = refl ? s[24:22] : 3'd7 - s[24:22];
                oout = !s[25] && g[b];
            end else
                oout = !hide && en && s[21:14] != 8'd255 && (s[21:14] < (8'd1 << wsz));
        end
    endfunction

    // the playfield's cell n
    function pfbit;
        input [5:0] n0; input [7:0] p0, p1, p2; input refl;
        reg [5:0] n;
        begin
            n = n0;
            if (n >= 6'd20) begin n = n - 6'd20; if (refl) n = 6'd19 - n; end
            if (n < 6'd4) pfbit = p0[4 + n];
            else if (n < 6'd12) pfbit = p1[11 - n];
            else pfbit = p2[n - 12];
        end
    endfunction

    // a divided pulse of a sound channel (aud_pulse())
    function [8:0] apulse;
        input [8:0] b; input [3:0] c;
        reg nc0, p4, nc5; reg [8:0] n;
        begin
            if (c == 4'd0) nc0 = 1'b1;
            else if (c[1:0] == 2'd0) nc0 = (b == 9'd0) ? 1'b1 : (b[8] ^ b[4]);
            else nc0 = (b[4:0] == 5'd0) ? 1'b1 : (b[2] ^ b[4]);
            case (c[1:0])
            2'd2: p4 = (b[4:0] == 5'd8 || b[4:0] == 5'd24);
            2'd3: p4 = b[4];
            default: p4 = 1'b1;
            endcase
            n = {b[8:5], b[3:0], nc0};
            if (p4) begin
                if (c == 4'd0) nc5 = 1'b1;
                else case (c[3:2])
                2'd0: nc5 = (b[8:5] == 4'd0) ? 1'b1 : (b[7] ^ b[8]);
                2'd1: nc5 = !b[5];
                2'd2: nc5 = b[4];
                default: nc5 = (b[7:5] == 3'd5) ? 1'b1 : !b[7];
                endcase
                n = {b[7:5], nc5, n[4:0]};
            end
            apulse = n;
        end
    endfunction

    // ---- reads (a26_tia_read()) ----
    always @(*) begin
        case (rreg)
        4'd0, 4'd1, 4'd2, 4'd3, 4'd4, 4'd5, 4'd7: rdata = {cx[rreg], bus[5:0]};
        4'd6:  rdata = {cx[6][1], bus[6:0]};
        4'd12: rdata = {vblank[6] ? fire_latch[0] : fire_pin[0], bus[6:0]};
        4'd13: rdata = {vblank[6] ? fire_latch[1] : fire_pin[1], bus[6:0]};
        4'd14, 4'd15: rdata = bus;
        default: rdata = {1'b0, bus[6:0]};
        endcase
    end

    // ---- the clock and the writes ----
    integer i;
    reg        motck, grid, l0, l1, l2, pf, pri, score;
    reg [4:0]  extra;
    reg [4:0]  o;
    reg [27:0] st;
    reg [4:0]  sc5;
    reg [7:0]  col, c2, pfcol;
    reg [2:0]  nzs  [0:4];
    reg [7:0]  hcn;
    function [1:0] kind;    // 0 player, 1 missile, 2 ball
        input integer n;
        kind = (n < 2) ? 2'd0 : (n < 4) ? 2'd1 : 2'd2;
    endfunction

    always @(posedge clk) begin
        if (rst) begin
            // the horizontal count goes on under reset: a display that follows it keeps its lines (a2600.v)
            if (cc) hc = (hc == 8'd227) ? 8'd0 : hc + 8'd1;
            hblank = 1'b1; hmove_latch = 1'b0; wsync = 1'b0; rsync_cnt = 2'd0;
            hmove_pend = 1'b0; hmove_age = 8'd0; ripple = 4'd15; rip_run = 1'b0;
            vsync = 8'd0; vblank = 8'd0; ctrlpf = 8'd0; pf0 = 8'd0; pf1 = 8'd0; pf2 = 8'd0;
            colupf = 8'd0; colubk = 8'd0; enabl_new = 8'd0; enabl_old = 8'd0; vdelbl = 8'd0;
            vb_d = 8'd0; pf_cur = 1'b0; pf_smp = 1'b0; pf_cell = 6'd0; pf_smp_cell = 6'd0;
            mlatch = 5'd0; fire_latch = 2'b11; fline = 9'd0; vs_prev = 1'b0; out = 9'h100;
            for (i = 0; i < 2; i = i + 1) begin
                nusiz[i] = 8'd0; colup[i] = 8'd0; refp[i] = 8'd0; grp_new[i] = 8'd0; grp_old[i] = 8'd0;
                enam[i] = 8'd0; vdelp[i] = 8'd0; resmp[i] = 8'd0; audc[i] = 8'd0; audf[i] = 8'd0;
                audv[i] = 8'd0; gd[i] = 8'd0; abits[i] = 9'h1ff; acnt[i] = 5'd0;
            end
            for (i = 0; i < 5; i = i + 1) begin hm[i] = 8'd0; ost[i] = {1'b0, 4'd8, 8'd255, 3'd0, 3'd0, 8'd0}; end
            for (i = 0; i < 8; i = i + 1) cx[i] = 2'd0;
        end else if (cc) begin
            // the line's events
            if (hc == 8'd0) begin
                hblank = 1'b1; wsync = 1'b0; hmove_latch = 1'b0;
                if (vsync[1] && !vs_prev) fline = 9'd0;
                else if (fline != 9'd511) fline = fline + 9'd1;
                vs_prev = vsync[1];
            end
            if (hc == 8'd68 && !hmove_latch) hblank = 1'b0;
            if (hc == 8'd76) hblank = 1'b0;
            if (hmove_pend && hmove_age != 8'd255) hmove_age = hmove_age + 8'd1;
            motck = !hblank;
            grid = (hc[1:0] == 2'd2);
            extra = 5'd0;
            if (grid) begin
                extra = mlatch;
                if (rip_run) begin if (ripple == 4'd0) begin ripple = 4'd15; rip_run = 1'b0; end else ripple = ripple - 4'd1; end
                if (hmove_pend && hmove_age >= 8'd5) begin
                    hmove_pend = 1'b0;
                    if (!rip_run) begin ripple = 4'd15; rip_run = 1'b1; end
                    mlatch = 5'b11111;
                    hmove_latch = 1'b1;
                end
                for (i = 0; i < 5; i = i + 1)
                    if (mlatch[i] && ripple == (hm[i][7:4] ^ 4'd7)) mlatch[i] = 1'b0;
            end
            // the objects
            nzs[0] = nusiz[0][2:0]; nzs[1] = nusiz[1][2:0]; nzs[2] = nusiz[0][2:0]; nzs[3] = nusiz[1][2:0]; nzs[4] = 3'd0;
            for (i = 0; i < 5; i = i + 1) begin
                if (ost[i][10:8] != 3'd0) begin
                    o[i] = oout(ost[i], kind(i), gd[i & 1], refp[i & 1][3],
                                (i == 4) ? (vdelbl[0] ? enabl_old[1] : enabl_new[1]) : enam[i & 1][1],
                                (i == 4) ? ctrlpf[5:4] : nusiz[i & 1][5:4], (i == 2 || i == 3) && resmp[i & 1][1]);
                    if (ost[i][10:8] == 3'd4) begin
                        ost[i][21:14] = 8'd255;
                        if (i < 2 && ost[i][25:22] == 4'hf) ost[i][25:22] = 4'd8;
                    end
                    if (i < 2 && motck) begin
                        sc5 = oscan(ost[i], nzs[i], resmp[i][1]);
                        ost[i][25:22] = sc5[3:0];
                        if (sc5[4]) begin ost[i + 2][10:8] = 3'd3; ost[i + 2][21:14] = 8'd255; end
                    end
                    if (ost[i][10:8] > 3'd2) ost[i][10:8] = ost[i][10:8] - 3'd1;
                    else if (motck || extra[i]) ost[i][10:8] = ost[i][10:8] - 3'd1;
                    if (ost[i][10:8] == 3'd0) begin
                        ost[i][7:0] = 8'd0;
                        if (i == 4) begin ost[i][13:11] = 3'd1; ost[i] = odeliver(ost[i], nzs[i], kind(i)); end
                        else if (ost[i][13:11] != 3'd0) ost[i] = odeliver(ost[i], nzs[i], kind(i));
                    end
                end else begin
                    if (extra[i]) begin
                        st = ostep(ost[i], nzs[i], kind(i), (i < 2) && resmp[i & 1][1]);
                        ost[i] = st[26:0];
                        if (i < 2 && st[27]) begin ost[i + 2][10:8] = 3'd3; ost[i + 2][21:14] = 8'd255; end
                    end
                    o[i] = oout(ost[i], kind(i), gd[i & 1], refp[i & 1][3],
                                (i == 4) ? (vdelbl[0] ? enabl_old[1] : enabl_new[1]) : enam[i & 1][1],
                                (i == 4) ? ctrlpf[5:4] : nusiz[i & 1][5:4], (i == 2 || i == 3) && resmp[i & 1][1]);
                    if (motck && !extra[i]) begin
                        st = ostep(ost[i], nzs[i], kind(i), (i < 2) && resmp[i & 1][1]);
                        ost[i] = st[26:0];
                        if (i < 2 && st[27]) begin ost[i + 2][10:8] = 3'd3; ost[i + 2][21:14] = 8'd255; end
                    end
                end
            end
            // the playfield
            if (hc >= 8'd68 && hc[1:0] == 2'd0) begin pf_cur = pf_smp; pf_cell = pf_smp_cell; end
            if (hc >= 8'd66 && hc <= 8'd222 && hc[1:0] == 2'd2) begin
                pf_smp_cell = (hc - 8'd66) >> 2;
                pf_smp = pfbit(pf_smp_cell, pf0, pf1, pf2, ctrlpf[0]);
            end
            pf = (hc >= 8'd68) ? pf_cur : 1'b0;
            // collisions
            if (!vb_d[1]) begin
                cx[0] = cx[0] | {o[2] && o[1], o[2] && o[0]};
                cx[1] = cx[1] | {o[3] && o[0], o[3] && o[1]};
                cx[2] = cx[2] | {o[0] && pf,   o[0] && o[4]};
                cx[3] = cx[3] | {o[1] && pf,   o[1] && o[4]};
                cx[4] = cx[4] | {o[2] && pf,   o[2] && o[4]};
                cx[5] = cx[5] | {o[3] && pf,   o[3] && o[4]};
                cx[6] = cx[6] | {o[4] && pf,   1'b0};
                cx[7] = cx[7] | {o[0] && o[1], o[2] && o[3]};
            end
            // the pixel
            if (hblank || vb_d[1]) out = 9'h100;
            else begin
                pri = ctrlpf[2]; score = ctrlpf[1] && !pri;
                pfcol = score ? colup[pf_cell >= 6'd20] : colupf;
                l0 = o[0] || o[2]; l1 = o[1] || o[3]; l2 = pf || o[4];
                c2 = pf ? pfcol : colupf;
                if (pri) col = l2 ? c2 : l0 ? colup[0] : l1 ? colup[1] : colubk;
                else     col = l0 ? colup[0] : l1 ? colup[1] : l2 ? c2 : colubk;
                out = {1'b0, col[7:1], 1'b0};
            end
            // the sound
            if (hc == 8'd36 || hc == 8'd148)
                for (i = 0; i < 2; i = i + 1) begin
                    if (acnt[i] == audf[i][4:0]) begin acnt[i] = 5'd0; abits[i] = apulse(abits[i], audc[i][3:0]); end
                    else acnt[i] = acnt[i] + 5'd1;
                end
            // the fire buttons' latches
            for (i = 0; i < 2; i = i + 1) begin
                if (!vblank[6]) fire_latch[i] = 1'b1;
                else if (!fire_pin[i]) fire_latch[i] = 1'b0;
            end
            // a clock late
            for (i = 0; i < 2; i = i + 1) gd[i] = vdelp[i][0] ? grp_old[i] : grp_new[i];
            vb_d = vblank;
            // the next clock
            hcn = (hc == 8'd227) ? 8'd0 : hc + 8'd1;
            if (rsync_cnt != 2'd0) begin rsync_cnt = rsync_cnt - 2'd1; if (rsync_cnt == 2'd0) hcn = 8'd0; end
            hc = hcn;
        end else if (we) begin
            case (wreg)
            6'h00: vsync = wdata;
            6'h01: vblank = wdata;
            6'h02: wsync = 1'b1;
            6'h03: rsync_cnt = 2'd3;
            6'h04: nusiz[0] = wdata;
            6'h05: nusiz[1] = wdata;
            6'h06: colup[0] = wdata;
            6'h07: colup[1] = wdata;
            6'h08: colupf = wdata;
            6'h09: colubk = wdata;
            6'h0a: ctrlpf = wdata;
            6'h0b: refp[0] = wdata;
            6'h0c: refp[1] = wdata;
            6'h0d: pf0 = wdata;
            6'h0e: pf1 = wdata;
            6'h0f: pf2 = wdata;
            6'h10: ost[0][10:8] = 3'd4;
            6'h11: ost[1][10:8] = 3'd4;
            6'h12: ost[2][10:8] = 3'd4;
            6'h13: ost[3][10:8] = 3'd4;
            6'h14: ost[4][10:8] = 3'd4;
            6'h15: audc[0] = wdata;
            6'h16: audc[1] = wdata;
            6'h17: audf[0] = wdata;
            6'h18: audf[1] = wdata;
            6'h19: audv[0] = wdata;
            6'h1a: audv[1] = wdata;
            6'h1b: begin grp_new[0] = wdata; grp_old[1] = grp_new[1]; end
            6'h1c: begin grp_new[1] = wdata; grp_old[0] = grp_new[0]; enabl_old = enabl_new; end
            6'h1d: enam[0] = wdata;
            6'h1e: enam[1] = wdata;
            6'h1f: enabl_new = wdata;
            6'h20: hm[0] = wdata;
            6'h21: hm[1] = wdata;
            6'h22: hm[2] = wdata;
            6'h23: hm[3] = wdata;
            6'h24: hm[4] = wdata;
            6'h25: vdelp[0] = wdata;
            6'h26: vdelp[1] = wdata;
            6'h27: vdelbl = wdata;
            6'h28: resmp[0] = wdata;
            6'h29: resmp[1] = wdata;
            6'h2a: begin hmove_pend = 1'b1; hmove_age = 8'd0; end
            6'h2b: for (i = 0; i < 5; i = i + 1) hm[i] = 8'd0;
            6'h2c: for (i = 0; i < 8; i = i + 1) cx[i] = 2'd0;
            default: ;
            endcase
        end
        hc_q <= hc; fline_q <= fline; out_q <= out; wsync_q <= wsync;
    end
endmodule
`default_nettype wire
