/*
 * mach65 -- the SNES's picture unit in gateware: its registers, VRAM,
 * CGRAM and OAM, and the line drawn from them. It follows
 * model/snes_ppu.c, and has what it has: backgrounds in modes 0-4 and
 * 7, sprites, the main and sub screens, windows, colour maths,
 * brightness, forced blank.
 *
 * Registers are read and written in the clock of the access (`rd`,
 * `wr`, combinational from snes.v), as the model's master clock has
 * them; what a read gives (`q`) is there in that clock.
 *
 * A line: at `ev_line` (h = 88 of lines 1-224/239) the registers it
 * needs are copied, and it is drawn in three parts:
 *   - backgrounds, on VRAM's port B: for each background of the mode
 *     the main screen shows, its 34 eight-dot groups (one map word,
 *     one to four pattern words each) into that background's line
 *     buffer, a word of four dots at a time;
 *   - at the same time sprites, on VRAM's port A and OAM's port B: the
 *     search through the 128 for up to 32 on the line, then their
 *     8-dot slivers (34 at most), the last found first, into the
 *     sprite line buffer;
 *   - in mode 7, in place of the backgrounds, on VRAM's port B: the
 *     line's starting place in the plane from the matrix (eight
 *     products on one multiplier), then each dot's map byte and tile
 *     byte, a read every clock (two a dot), into BG1's line buffer;
 *   - then the dots: for the main screen and the sub screen, the layers
 *     each shows (less those its window hides) in front of each other
 *     by the mode's order; the two colours from CGRAM, one a clock;
 *     colour maths; brightness: a dot every other clock on `pix`.
 * All in under 1,100 clocks (a line has 1,182 between h = 88 and
 * h = 1096); until h = 1096 the memories are the
 * line's and take no writes from the processor (the model says the
 * same).
 *
 * Sources: SNESDEV (the PPU register page; backgrounds, tiles and
 * sprites as the wiki describes them), the model.
 */
`default_nettype none
module snes_ppu (
    input  wire        clk,
    input  wire        rst,
    input  wire        mce,
    input  wire [10:0] h_n,
    input  wire [8:0]  v_n,
    input  wire        field,
    input  wire        wrap_h,          // this clock starts a new line
    input  wire        ev_line,         // ... draws line v_n
    input  wire        ev_vbl,          // vertical blank starts
    input  wire        vblank,
    input  wire        wr,
    input  wire [5:0]  wa,
    input  wire [7:0]  wd,
    input  wire        rd,
    input  wire [5:0]  ra,
    output reg  [7:0]  q,
    input  wire [7:0]  mdr,
    output reg  [7:0]  setini,
    output reg         pix_we,
    output reg  [7:0]  pix_x,
    output reg  [7:0]  pix_line,
    output reg  [14:0] pix
);
    integer i;

    // ---------------------------------------------------------------
    // registers
    reg  [7:0]  inidisp, obsel, bgmode, mosaic, vmain, tm, ts, tmw, tsw, cgwsel, cgadsub, wbglog, wobjlog, m7sel;
    reg  [7:0]  bgsc [0:3];
    reg  [7:0]  bgnba [0:1];
    reg  [9:0]  hofs [0:3], vofs [0:3];
    reg  [7:0]  ofs_latch, hofs_latch;
    reg  [14:0] vaddr;
    reg  [15:0] vlatch;
    reg  [9:0]  oamaddr;
    reg  [8:0]  oamreload;
    reg  [7:0]  oam_lsb;
    reg         oam_prio;
    reg  [7:0]  cgaddr, cg_lsb;
    reg         cg_hi;
    reg  [14:0] coldata;
    reg  [7:0]  wsel [0:2];
    reg  [7:0]  wh [0:3];
    reg  [15:0] m7a, m7b, m7c, m7d;
    reg  [12:0] m7x, m7y;
    reg  [12:0] m7hofs, m7vofs;
    reg  [7:0]  m7_latch, m7b_last;
    reg  [8:0]  oph, opv;
    reg         oph_hi, opv_hi, latched;
    reg  [7:0]  stat_over;

    // the line being drawn takes the memories until h = 1096
    reg         drawing;
    wire        draw_now = ev_line ? !inidisp[7] : drawing;
    wire        busy = draw_now && h_n >= 11'd88 && h_n < 11'd1096;
    wire        blanking = (vblank || inidisp[7]) && !busy;

    // ---------------------------------------------------------------
    // VRAM: two ports of 32 K words, the bytes apart
    function [14:0] vremap;
        input [14:0] a;
        input [1:0]  m;
        begin
            case (m)
            2'd1: vremap = {a[14:8], a[4:0], a[7:5]};
            2'd2: vremap = {a[14:9], a[5:0], a[8:6]};
            2'd3: vremap = {a[14:10], a[6:0], a[9:7]};
            default: vremap = a;
            endcase
        end
    endfunction
    wire [14:0] vstep = (vmain[1:0] == 2'd0) ? 15'd1 : (vmain[1:0] == 2'd1) ? 15'd32 : 15'd128;
    reg  [15:0] vram [0:32767];
    // port A: the processor's writes, the latch's reads; while drawing, the sprites
    reg  [14:0] va_a;
    reg  [15:0] va_d;
    reg  [1:0]  va_we;
    reg  [15:0] va_q;
    // port B: the backgrounds
    reg  [14:0] vb_a;
    reg  [15:0] vb_q;
    always @(posedge clk) begin
        if (va_we[0]) vram[va_a][7:0] <= va_d[7:0];
        if (va_we[1]) vram[va_a][15:8] <= va_d[15:8];
        va_q <= vram[va_a];
    end
    always @(posedge clk) vb_q <= vram[vb_a];

    // CGRAM: port A the processor's, read all the time at its address; port B the dots'
    reg  [14:0] cgram [0:255];
    reg  [14:0] cg_q, cgb_q;
    reg  [7:0]  cgb_a;
    always @(posedge clk) begin
        if (wr && wa == 6'h22 && cg_hi && !busy) cgram[cgaddr] <= {wd[6:0], cg_lsb};
        cg_q <= cgram[cgaddr];
        cgb_q <= cgram[cgb_a];
    end

    // OAM: the low table as 128 words of 32 bits (port A the processor's, port B the sprites'); the high table in flip-flops
    reg  [31:0] oam [0:127];
    reg  [7:0]  oamhi [0:31];
    reg  [31:0] oa_q, ob_q;
    reg  [6:0]  ob_a;
    always @(posedge clk) begin
        if (wr && wa == 6'h04 && !oamaddr[9] && oamaddr[0] && blanking) begin
            if (oamaddr[1]) oam[oamaddr[8:2]][31:16] <= {wd, oam_lsb};
            else oam[oamaddr[8:2]][15:0] <= {wd, oam_lsb};
        end
        oa_q <= oam[oamaddr[8:2]];
        ob_q <= oam[ob_a];
    end

    // ---------------------------------------------------------------
    // a register read: what it gives, in this clock
    wire signed [23:0] mpy = $signed(m7a) * $signed(m7b_last);
    always @* begin
        case (ra)
        6'h34: q = mpy[7:0];
        6'h35: q = mpy[15:8];
        6'h36: q = mpy[23:16];
        6'h38: q = oamaddr[9] ? oamhi[oamaddr[4:0]] : (oamaddr[1] ? (oamaddr[0] ? oa_q[31:24] : oa_q[23:16]) : (oamaddr[0] ? oa_q[15:8] : oa_q[7:0]));
        6'h39: q = vlatch[7:0];
        6'h3a: q = vlatch[15:8];
        6'h3b: q = cg_hi ? {mdr[7], cg_q[14:8]} : cg_q[7:0];
        6'h3c: q = oph_hi ? {mdr[7:1], oph[8]} : oph[7:0];
        6'h3d: q = opv_hi ? {mdr[7:1], opv[8]} : opv[7:0];
        6'h3e: q = {stat_over[7:6], 1'b0, mdr[4], 4'd1};
        6'h3f: q = {field, latched, mdr[5], 5'd3};
        default: q = mdr;
        endcase
    end

    // ---------------------------------------------------------------
    // the line: the copies of the registers it uses
    reg  [8:0]  L;                      // the line drawn: 1..239
    reg  [2:0]  mode;
    reg         bg3hi;
    reg  [3:0]  big;
    reg  [7:0]  sc [0:3];
    reg  [3:0]  nba [0:3];
    reg  [9:0]  lh [0:3], lv [0:3];
    reg  [4:0]  ltm;                    // fetched: on either screen
    // mode 7's copies and its engine
    reg  [15:0] lm7a, lm7b, lm7c, lm7d;
    reg  [12:0] lm7x, lm7y, lm7h, lm7v;
    reg  [7:0]  lm7sel;
    reg  [1:0]  m7st;                   // 0 idle, 1 the starting place, 2 the dots
    reg  [3:0]  m7k;
    reg  signed [26:0] m7p;
    reg  [29:0] m7xs, m7ys;             // the place in the plane, 8 bits of fraction
    reg  [8:0]  m7n;                    // dots asked for
    reg         m7ph;
    reg  [5:0]  m7v;                    // a dot in each of the six clocks of its reads
    reg  [15:0] m7i0, m7i1, m7i2, m7i3, m7i4, m7i5;   // {x, row, column, tile 0, nothing}
    reg  [7:0]  m7t;
    reg  [35:0] m7w;                    // four dots, gathered for the line buffer
    // the scroll less the centre, held to 10 bits and a sign
    wire [14:0] m7ox_d = {lm7h[12], lm7h[12], lm7h} - {lm7x[12], lm7x[12], lm7x};
    wire [14:0] m7oy_d = {lm7v[12], lm7v[12], lm7v} - {lm7y[12], lm7y[12], lm7y};
    wire [10:0] m7ox = {m7ox_d[13], m7ox_d[9:0]};
    wire [10:0] m7oy = {m7oy_d[13], m7oy_d[9:0]};
    wire [7:0]  m7y0 = lm7sel[1] ? 8'd255 - (L[7:0] - 8'd1) : L[7:0] - 8'd1;
    reg  signed [15:0] m7ma;
    reg  signed [10:0] m7mb;
    always @* begin
        case (m7k)
        4'd0: begin m7ma = lm7a; m7mb = m7ox; end
        4'd1: begin m7ma = lm7b; m7mb = m7oy; end
        4'd2: begin m7ma = lm7b; m7mb = {3'd0, m7y0}; end
        4'd3: begin m7ma = lm7c; m7mb = m7ox; end
        4'd4: begin m7ma = lm7d; m7mb = m7oy; end
        4'd5: begin m7ma = lm7d; m7mb = {3'd0, m7y0}; end
        4'd6: begin m7ma = lm7a; m7mb = lm7sel[0] ? 11'sd255 : 11'sd0; end
        default: begin m7ma = lm7c; m7mb = lm7sel[0] ? 11'sd255 : 11'sd0; end
        endcase
    end
    wire signed [26:0] m7mul = m7ma * m7mb;
    wire [29:0] m7dx = lm7sel[0] ? -{{14{lm7a[15]}}, lm7a} : {{14{lm7a[15]}}, lm7a};
    wire [29:0] m7dy = lm7sel[0] ? -{{14{lm7c[15]}}, lm7c} : {{14{lm7c[15]}}, lm7c};
    wire [9:0]  m7px = m7xs[17:8], m7py = m7ys[17:8];
    wire        m7out = (m7xs[29:18] != 12'd0) || (m7ys[29:18] != 12'd0);
    reg  [4:0]  lmain, lsub, lmw, lsw;
    reg  [7:0]  lwsel0, lwsel1, lwsel2, lwh0, lwh1, lwh2, lwh3, lwbg, lwobj, lcgw, lcgadd;
    reg  [14:0] lcol;
    reg  [7:0]  lobsel;
    reg  [3:0]  bright;
    reg  [6:0]  sfirst;
    reg         black;                  // forced blank: the line is black

    function [3:0] bpp_of;              // a background's bits a dot in a mode (0: none)
        input [2:0] m;
        input [1:0] n;
        begin
            case (m)
            3'd0: bpp_of = 4'd2;
            3'd1: bpp_of = (n == 2'd2) ? 4'd2 : (n == 2'd3) ? 4'd0 : 4'd4;
            3'd2: bpp_of = (n < 2'd2) ? 4'd4 : 4'd0;
            3'd3: bpp_of = (n == 2'd0) ? 4'd8 : (n == 2'd1) ? 4'd4 : 4'd0;
            3'd4: bpp_of = (n == 2'd0) ? 4'd8 : (n == 2'd1) ? 4'd2 : 4'd0;
            default: bpp_of = 4'd0;
            endcase
        end
    endfunction

    // ---- the backgrounds' line buffers: 68 words of four dots {priority, colour} ----
    reg  [35:0] bgbuf0 [0:127], bgbuf1 [0:127], bgbuf2 [0:127], bgbuf3 [0:127];
    reg  [35:0] bw_d;
    reg  [6:0]  bw_a;
    reg  [3:0]  bw_we;
    reg  [6:0]  br_a0, br_a1, br_a2, br_a3;
    reg  [35:0] br_q0, br_q1, br_q2, br_q3;
    always @(posedge clk) begin
        if (bw_we[0]) bgbuf0[bw_a] <= bw_d;
        if (bw_we[1]) bgbuf1[bw_a] <= bw_d;
        if (bw_we[2]) bgbuf2[bw_a] <= bw_d;
        if (bw_we[3]) bgbuf3[bw_a] <= bw_d;
        br_q0 <= bgbuf0[br_a0]; br_q1 <= bgbuf1[br_a1]; br_q2 <= bgbuf2[br_a2]; br_q3 <= bgbuf3[br_a3];
    end

    // ---- the sprite line buffer: 256 dots {set, priority, colour}; each
    // dot cleared as the line's dots read it, so the next line starts empty ----
    reg  [10:0] spbuf [0:255];
    initial for (i = 0; i < 256; i = i + 1) spbuf[i] = 11'd0;
    reg  [10:0] sw_d;
    reg  [7:0]  sw_a;
    reg         sw_we;
    reg  [7:0]  sr_a;
    reg  [10:0] sr_q;
    always @(posedge clk) begin
        if (sw_we) spbuf[sw_a] <= sw_d;
        sr_q <= spbuf[sr_a];
    end

    // ---------------------------------------------------------------
    // the backgrounds' part. VRAM's port B answers two clocks after it
    // is asked. Per 8-dot group: its map word asked (t), taken (t+2)
    // and its first pattern word asked from it at once, the others one
    // a clock; each pattern word taken two clocks after it was asked;
    // the next group's map word asked right after the last pattern
    // word. With all of a group's words in, its dots are worked out
    // (from copies, as the next group is under way) and written as
    // two words of four. A group takes 2 + its pattern words clocks.
    localparam [2:0] B_IDLE = 3'd0, B_START = 3'd1, B_MAP = 3'd2, B_MAPW = 3'd3, B_MAPD = 3'd4, B_CHR = 3'd5, B_DRAIN = 3'd6, B_DONE = 3'd7;
    reg  [2:0]  bst;
    reg  [1:0]  bn;                     // the background
    reg  [5:0]  bu;                     // its 8-dot group: 0..33
    reg  [2:0]  bk;                     // pattern words asked for
    reg  [15:0] be;                     // the map word
    reg  [15:0] bw0, bw1, bw2, bw3;     // the pattern words
    // the words in flight: {asked, last of the group, which}
    reg         c1_v, c2_v, c1_l, c2_l;
    reg  [1:0]  c1_k, c2_k;
    // the group whose dots are worked out
    reg  [15:0] dq_be, dq_w0, dq_w1, dq_w2, dq_w3;
    reg  [3:0]  dq_bpp;
    reg  [1:0]  dq_bn;
    reg  [5:0]  dq_bu;
    reg         dq_v;
    reg  [1:0]  c1_n, c2_n;
    reg  [5:0]  c1_u, c2_u;
    reg  [3:0]  c1_b, c2_b;
    wire [3:0]  bbpp = bpp_of(mode, bn);
    wire        bbig = big[bn];
    wire [9:0]  by = L + lv[bn];
    wire [5:0]  bgrp = bbig ? {1'b0, bu[5:1]} : bu;
    wire [6:0]  btx = (bbig ? {1'b0, lh[bn][9:4]} : lh[bn][9:3]) + {1'b0, bgrp};
    wire [6:0]  btxm = bbig ? {1'b0, btx[5:0]} : btx;
    wire [6:0]  bty = bbig ? {1'b0, by[9:4]} : by[9:3];
    wire        bscx = btxm[5] & sc[bn][0], bscy = bty[5] & sc[bn][1];
    wire [15:0] bmap = {sc[bn][7:2], 10'd0} + {6'd0, bty[4:0], btxm[4:0]} + (bscx ? 16'h0400 : 16'd0) +
                       (bscy ? (sc[bn][0] ? 16'h0800 : 16'h0400) : 16'd0);
    wire [15:0] bel = (bst == B_MAPD) ? vb_q : be;   // the map word: as it arrives, then kept
    wire        bhf = bel[14], bvf = bel[15];
    wire [3:0]  bpy0 = bbig ? by[3:0] : {1'b0, by[2:0]};
    wire [3:0]  bpy = bvf ? ((bbig ? 4'd15 : 4'd7) - bpy0) : bpy0;
    wire [9:0]  bch = bel[9:0] + (bbig ? ({9'd0, bhf ? !bu[0] : bu[0]} + {5'd0, bpy[3], 4'd0}) : 10'd0);
    wire [15:0] bta = {nba[bn], 12'd0} + ({6'd0, bch} * {10'd0, bbpp, 2'b00});
    wire [15:0] bchr_a = bta + {13'd0, bpy[2:0]} + {10'd0, bk, 3'd0};
    // the group's eight dots: {priority, colour index}, 0 clear
    reg  [8:0]  bdot [0:7];
    reg  [7:0]  bc;
    reg  [15:0] bwk [0:3];
    integer j, k2;
    always @* begin
        bwk[0] = dq_w0; bwk[1] = dq_w1; bwk[2] = dq_w2; bwk[3] = dq_w3;
        for (j = 0; j < 8; j = j + 1) begin
            bc = 8'd0;
            for (k2 = 0; k2 < 4; k2 = k2 + 1)
                if (2 * k2 < dq_bpp) begin
                    bc[2 * k2]     = bwk[k2][7 - (dq_be[14] ? 7 - j : j)];
                    bc[2 * k2 + 1] = bwk[k2][15 - (dq_be[14] ? 7 - j : j)];
                end
            if (bc == 8'd0) bdot[j] = 9'd0;
            else if (dq_bpp == 4'd8) bdot[j] = {dq_be[13], bc};
            else if (dq_bpp == 4'd4) bdot[j] = {dq_be[13], 1'b0, dq_be[12:10], bc[3:0]};
            else bdot[j] = {dq_be[13], ((mode == 3'd0) ? {1'b0, dq_bn, 5'd0} : 8'd0) + {3'd0, dq_be[12:10], bc[1:0]}};
        end
    end
    // the next background drawn: one the mode has and the main screen shows
    function [2:0] next_bg;             // {found, n}
        input [1:0] n;
        input       first;
        input [2:0] m;
        input [4:0] t;
        reg   [2:0] x;
        reg         f;
        begin
            next_bg = 3'd0; f = 1'b0;
            for (x = 0; x < 4; x = x + 1)
                if (!f && ((first && x[1:0] >= n) || (!first && x[1:0] > n)) && bpp_of(m, x[1:0]) != 4'd0 && t[x[1:0]]) begin
                    next_bg = {1'b1, x[1:0]}; f = 1'b1;
                end
        end
    endfunction
    wire [2:0]  nbg_first = next_bg(2'd0, 1'b1, mode, ltm);
    wire [2:0]  nbg_after = next_bg(bn, 1'b0, mode, ltm);
    // the write of a group's dots, two words, behind the reading
    reg  [71:0] wq;
    reg  [6:0]  wq_a;
    reg  [3:0]  wq_we;
    reg  [1:0]  wq_n;                   // words left to write

    // ---------------------------------------------------------------
    // the sprites' part
    localparam [3:0] S_IDLE = 4'd0, S_SCAN = 4'd1, S_PICK = 4'd2, S_PICKW = 4'd3, S_PICKD = 4'd4, S_COL = 4'd5,
                     S_RD0 = 4'd6, S_RD1 = 4'd7, S_RD2 = 4'd8, S_DOTS = 4'd9, S_DONE = 4'd10, S_DRAIN = 4'd11;
    reg  [3:0]  sst;
    reg  [7:0]  si;                      // the search: asked for so far, 0..128
    reg  [1:0]  sv;                      // the search's answers in flight
    reg  [6:0]  sa1, sa2;                // ... their sprite numbers
    reg  [6:0]  sfound [0:31];
    reg  [5:0]  snf;
    reg         sfull;                   // the 33rd was seen: the search is over
    reg  [5:0]  sj;
    reg  [5:0]  scol;
    reg  [6:0]  sslv;
    reg  [31:0] so;
    reg  [1:0]  shi;
    reg  [15:0] sw0, sw1;
    reg  [3:0]  sk;
    reg  [9:0]  ssx;
    reg  [7:0]  ssrow;
    reg  [7:0]  ssat;
    function [6:0] sp_w;
        input [2:0] z;
        input       lg;
        begin
            case (z)
            3'd0: sp_w = lg ? 7'd16 : 7'd8;
            3'd1: sp_w = lg ? 7'd32 : 7'd8;
            3'd2: sp_w = lg ? 7'd64 : 7'd8;
            3'd3: sp_w = lg ? 7'd32 : 7'd16;
            3'd4: sp_w = lg ? 7'd64 : 7'd16;
            3'd5: sp_w = lg ? 7'd64 : 7'd32;
            default: sp_w = lg ? 7'd32 : 7'd16;
            endcase
        end
    endfunction
    function [6:0] sp_h;
        input [2:0] z;
        input       lg;
        begin
            case (z)
            3'd0: sp_h = lg ? 7'd16 : 7'd8;
            3'd1: sp_h = lg ? 7'd32 : 7'd8;
            3'd2: sp_h = lg ? 7'd64 : 7'd8;
            3'd3: sp_h = lg ? 7'd32 : 7'd16;
            3'd4: sp_h = lg ? 7'd64 : 7'd16;
            3'd5: sp_h = lg ? 7'd64 : 7'd32;
            3'd6: sp_h = lg ? 7'd64 : 7'd32;
            default: sp_h = 7'd32;
            endcase
        end
    endfunction
    // a sprite on this line? (from its low-table word and its high bits)
    function on_line;
        input [31:0] w;
        input [1:0]  hb;
        input [7:0]  line;
        input [2:0]  z;
        reg   [6:0]  wd_, ht;
        reg   [9:0]  x;
        reg   [7:0]  row;
        begin
            wd_ = sp_w(z, hb[1]); ht = sp_h(z, hb[1]);
            x = {hb[0] ? 2'b11 : 2'b00, w[7:0]};
            row = line - 8'd1 - w[15:8];
            on_line = ({1'b0, row} < {2'b0, ht}) && ($signed(x) > -$signed({3'd0, wd_}));
        end
    endfunction
    wire [1:0]  hi_of_sa2 = oamhi[sa2[6:2]] >> {sa2[1:0], 1'b0};
    // the sprite being drawn
    wire        s_lg = shi[1];
    wire [6:0]  s_w = sp_w(lobsel[7:5], s_lg), s_h = sp_h(lobsel[7:5], s_lg);
    wire [9:0]  s_x = {shi[0] ? 2'b11 : 2'b00, so[7:0]};
    wire [7:0]  s_row0 = L[7:0] - 8'd1 - so[15:8];
    wire [7:0]  s_t = so[23:16], s_at = so[31:24];
    wire [7:0]  s_row = s_at[7] ? {1'b0, s_h} - 8'd1 - s_row0 : s_row0;
    wire [9:0]  s_sx = s_x + {4'd0, s_at[6] ? (s_w[5:0] - 6'd8 - scol) : scol};
    wire [7:0]  s_tile = {s_t[7:4] + s_row[6:3], s_t[3:0] + scol[5:3]};
    wire [2:0]  s_gap = {1'b0, lobsel[4:3]} + 3'd1;
    wire [15:0] s_ta = {lobsel[2:0], 13'd0} + (s_at[0] ? {1'b0, s_gap, 12'd0} : 16'd0) + {4'd0, s_tile, 4'd0} + {13'd0, s_row[2:0]};
    wire        s_vis = ($signed(s_sx) > -10'sd8) && ($signed(s_sx) < 10'sd256);
    wire        s_last = ({1'b0, scol} + 7'd8 >= s_w);
    // a dot of the sliver
    wire [2:0]  s_b = ssat[6] ? sk[2:0] : 3'd7 - sk[2:0];
    wire [3:0]  s_c = {sw1[8 + s_b], sw1[s_b], sw0[8 + s_b], sw0[s_b]};
    wire [9:0]  s_px = ssx + {6'd0, sk};

    // ---------------------------------------------------------------
    // the dots: asked (t), read (t+1), in front (t+2), CGRAM read
    // (t+3), out (t+4)
    reg         cst, started;
    reg  [8:0]  cx;
    reg  [3:0]  f [0:3];
    reg  [1:0]  p1_s0, p1_s1, p1_s2, p1_s3, p2_s0, p2_s1, p2_s2, p2_s3;
    reg         p1_v, p2_v, p3_v, p4_v, p5_v, p6_v, cph;
    reg  [7:0]  p1_x, p2_x, p3_x, p4_x, p5_x, p6_x, p3_sidx;
    reg         p3_clip, p4_clip, p5_clip, p3_math, p4_math, p5_math, p3_fixed, p4_fixed, p5_fixed, p3_sback, p4_sback, p5_sback;
    reg  [14:0] p5_m, p6_c;
    wire [14:0] p5_o = p5_fixed ? lcol : cgb_q;
    wire        p5_half = lcgadd[6] && !p5_clip && !(p5_sback && lcgw[1]);
    function [8:0] pick;
        input [35:0] w;
        input [1:0]  s;
        begin
            case (s)
            2'd0: pick = w[8:0];
            2'd1: pick = w[17:9];
            2'd2: pick = w[26:18];
            default: pick = w[35:27];
            endcase
        end
    endfunction
    function [4:0] rank_of;              // layer 0-3 BG1-4 (p: its priority bit), 4 sprites (p: 0-3)
        input [2:0] m;
        input       hi3;
        input [2:0] layer;
        input [1:0] p;
        begin
            rank_of = 5'd31;
            case (m)
            3'd0: case (layer)
                3'd4: rank_of = (p == 2'd3) ? 5'd0 : (p == 2'd2) ? 5'd3 : (p == 2'd1) ? 5'd6 : 5'd9;
                3'd0: rank_of = p[0] ? 5'd1 : 5'd4;
                3'd1: rank_of = p[0] ? 5'd2 : 5'd5;
                3'd2: rank_of = p[0] ? 5'd7 : 5'd10;
                default: rank_of = p[0] ? 5'd8 : 5'd11;
                endcase
            3'd7: case (layer)
                3'd4: rank_of = (p == 2'd3) ? 5'd0 : (p == 2'd2) ? 5'd1 : (p == 2'd1) ? 5'd2 : 5'd4;
                3'd0: rank_of = 5'd3;
                default: rank_of = 5'd31;
                endcase
            3'd1: if (hi3) case (layer)
                    3'd4: rank_of = (p == 2'd3) ? 5'd1 : (p == 2'd2) ? 5'd4 : (p == 2'd1) ? 5'd7 : 5'd8;
                    3'd0: rank_of = p[0] ? 5'd2 : 5'd5;
                    3'd1: rank_of = p[0] ? 5'd3 : 5'd6;
                    3'd2: rank_of = p[0] ? 5'd0 : 5'd9;
                    default: rank_of = 5'd31;
                    endcase
                else case (layer)
                    3'd4: rank_of = (p == 2'd3) ? 5'd0 : (p == 2'd2) ? 5'd3 : (p == 2'd1) ? 5'd6 : 5'd8;
                    3'd0: rank_of = p[0] ? 5'd1 : 5'd4;
                    3'd1: rank_of = p[0] ? 5'd2 : 5'd5;
                    3'd2: rank_of = p[0] ? 5'd7 : 5'd9;
                    default: rank_of = 5'd31;
                    endcase
            default: case (layer)
                3'd4: rank_of = (p == 2'd3) ? 5'd0 : (p == 2'd2) ? 5'd2 : (p == 2'd1) ? 5'd4 : 5'd6;
                3'd0: rank_of = p[0] ? 5'd1 : 5'd5;
                3'd1: rank_of = p[0] ? 5'd3 : 5'd7;
                default: rank_of = 5'd31;
                endcase
            endcase
        end
    endfunction
    // ---- windows at dot x: n 0-3 BG1-4, 4 sprites, 5 the colour window ----
    function win;
        input [3:0] sel;
        input [1:0] lg;
        input       in1, in2;
        reg         w1, w2;
        begin
            w1 = in1 ^ sel[0]; w2 = in2 ^ sel[2];
            case ({sel[3], sel[1]})
            2'b00: win = 1'b0;
            2'b01: win = w1;
            2'b10: win = w2;
            default: case (lg)
                2'd0: win = w1 | w2;
                2'd1: win = w1 & w2;
                2'd2: win = w1 ^ w2;
                default: win = ~(w1 ^ w2);
                endcase
            endcase
        end
    endfunction
    wire        in1 = p2_x >= lwh0 && p2_x <= lwh1;
    wire        in2 = p2_x >= lwh2 && p2_x <= lwh3;
    wire [5:0]  wn = { win(lwsel2[7:4], lwobj[3:2], in1, in2), win(lwsel2[3:0], lwobj[1:0], in1, in2),
                       win(lwsel1[7:4], lwbg[7:6], in1, in2), win(lwsel1[3:0], lwbg[5:4], in1, in2),
                       win(lwsel0[7:4], lwbg[3:2], in1, in2), win(lwsel0[3:0], lwbg[1:0], in1, in2) };
    wire [4:0]  mm = lmain & ~(lmw & wn[4:0]);
    wire [4:0]  sm = lsub & ~(lsw & wn[4:0]);

    // ---- the dot in front on each screen: its colour index and its layer (5: the backdrop) ----
    reg  [8:0]  d0, d1, d2, d3;
    reg  [4:0]  rank, best, sbest;
    reg  [7:0]  idx, sidx;
    reg  [2:0]  lay, slay;
    always @* begin
        d0 = pick(br_q0, p2_s0); d1 = pick(br_q1, p2_s1); d2 = pick(br_q2, p2_s2); d3 = pick(br_q3, p2_s3);
        best = 5'd31; idx = 8'd0; lay = 3'd5; sbest = 5'd31; sidx = 8'd0; slay = 3'd5; rank = 5'd31;
        if ((bpp_of(mode, 2'd0) != 4'd0 || mode == 3'd7) && d0[7:0] != 8'd0) begin rank = rank_of(mode, bg3hi, 3'd0, {1'b0, d0[8]});
            if (mm[0] && rank < best) begin best = rank; idx = d0[7:0]; lay = 3'd0; end
            if (sm[0] && rank < sbest) begin sbest = rank; sidx = d0[7:0]; slay = 3'd0; end end
        if (bpp_of(mode, 2'd1) != 4'd0 && d1[7:0] != 8'd0) begin rank = rank_of(mode, bg3hi, 3'd1, {1'b0, d1[8]});
            if (mm[1] && rank < best) begin best = rank; idx = d1[7:0]; lay = 3'd1; end
            if (sm[1] && rank < sbest) begin sbest = rank; sidx = d1[7:0]; slay = 3'd1; end end
        if (bpp_of(mode, 2'd2) != 4'd0 && d2[7:0] != 8'd0) begin rank = rank_of(mode, bg3hi, 3'd2, {1'b0, d2[8]});
            if (mm[2] && rank < best) begin best = rank; idx = d2[7:0]; lay = 3'd2; end
            if (sm[2] && rank < sbest) begin sbest = rank; sidx = d2[7:0]; slay = 3'd2; end end
        if (bpp_of(mode, 2'd3) != 4'd0 && d3[7:0] != 8'd0) begin rank = rank_of(mode, bg3hi, 3'd3, {1'b0, d3[8]});
            if (mm[3] && rank < best) begin best = rank; idx = d3[7:0]; lay = 3'd3; end
            if (sm[3] && rank < sbest) begin sbest = rank; sidx = d3[7:0]; slay = 3'd3; end end
        if (sr_q[10]) begin rank = rank_of(mode, bg3hi, 3'd4, sr_q[9:8]);
            if (mm[4] && rank < best) begin best = rank; idx = sr_q[7:0]; lay = 3'd4; end
            if (sm[4] && rank < sbest) begin sbest = rank; sidx = sr_q[7:0]; slay = 3'd4; end end
    end

    // ---- colour maths, from the stage's copies: m the main dot, o the other ----
    function [4:0] cmath;
        input [4:0] a, b;
        input       sub, half;
        reg   [6:0] t;
        begin
            t = sub ? {2'b00, a} - {2'b00, b} : {2'b00, a} + {2'b00, b};
            if (half) t = {t[6], t[6:1]};
            cmath = t[6] ? 5'd0 : (t[5] ? 5'd31 : t[4:0]);
        end
    endfunction
    function [4:0] dim;
        input [4:0] c;
        input [3:0] b;
        reg   [8:0] t;
        begin
            t = {4'd0, c} * {4'd0, ({1'b0, b} + 5'd1)};
            dim = t[8:4];
        end
    endfunction

    // ---------------------------------------------------------------
    reg vload, vload_d;
    always @(posedge clk) begin
        va_we <= 2'b00;
        bw_we <= 4'd0;
        sw_we <= 1'b0;
        pix_we <= 1'b0;
        if (rst) begin
            inidisp <= 8'h80; obsel <= 8'd0; bgmode <= 8'd0; mosaic <= 8'd0; vmain <= 8'd0; setini <= 8'd0;
            tm <= 8'd0; ts <= 8'd0; tmw <= 8'd0; tsw <= 8'd0; cgwsel <= 8'd0; cgadsub <= 8'd0; wbglog <= 8'd0; wobjlog <= 8'd0;
            m7sel <= 8'd0;
            for (i = 0; i < 4; i = i + 1) begin bgsc[i] <= 8'd0; hofs[i] <= 10'd0; vofs[i] <= 10'd0; wh[i] <= 8'd0; end
            bgnba[0] <= 8'd0; bgnba[1] <= 8'd0; wsel[0] <= 8'd0; wsel[1] <= 8'd0; wsel[2] <= 8'd0;
            ofs_latch <= 8'd0; hofs_latch <= 8'd0; vaddr <= 15'd0; vlatch <= 16'd0;
            oamaddr <= 10'd0; oamreload <= 9'd0; oam_lsb <= 8'd0; oam_prio <= 1'b0;
            cgaddr <= 8'd0; cg_lsb <= 8'd0; cg_hi <= 1'b0; coldata <= 15'd0;
            m7a <= 16'd0; m7b <= 16'd0; m7c <= 16'd0; m7d <= 16'd0; m7x <= 13'd0; m7y <= 13'd0; m7_latch <= 8'd0; m7b_last <= 8'd0;
            oph <= 9'd0; opv <= 9'd0; oph_hi <= 1'b0; opv_hi <= 1'b0; latched <= 1'b0; stat_over <= 8'd0;
            drawing <= 1'b0; bst <= B_IDLE; sst <= S_IDLE; cst <= 1'b0; started <= 1'b0; m7st <= 2'd0; m7v <= 6'd0;
            p1_v <= 1'b0; p2_v <= 1'b0; p3_v <= 1'b0; p4_v <= 1'b0; p5_v <= 1'b0; p6_v <= 1'b0; cph <= 1'b0; wq_n <= 2'd0; sv <= 2'd0;
            c1_v <= 1'b0; c2_v <= 1'b0; c1_l <= 1'b0; c2_l <= 1'b0; dq_v <= 1'b0; bk <= 3'd0;
            vload <= 1'b0; vload_d <= 1'b0; L <= 9'd1;
            for (i = 0; i < 32; i = i + 1) oamhi[i] <= 8'd0;
        end else begin
            if (wrap_h) drawing <= 1'b0;
            if (ev_vbl && !inidisp[7]) oamaddr <= {oamreload, 1'b0};

            // ---- register writes ----
            if (wr) case (wa)
                6'h00: inidisp <= wd;
                6'h01: obsel <= wd;
                6'h02: begin oamreload[7:0] <= wd; oamaddr <= {oamreload[8], wd, 1'b0}; end
                6'h03: begin oamreload[8] <= wd[0]; oam_prio <= wd[7]; oamaddr <= {wd[0], oamreload[7:0], 1'b0}; end
                6'h04: begin
                    if (oamaddr[9]) begin if (blanking) oamhi[oamaddr[4:0]] <= wd; end
                    else if (!oamaddr[0]) oam_lsb <= wd;
                    oamaddr <= oamaddr + 10'd1;
                end
                6'h05: bgmode <= wd;
                6'h06: mosaic <= wd;
                6'h07: bgsc[0] <= wd;
                6'h08: bgsc[1] <= wd;
                6'h09: bgsc[2] <= wd;
                6'h0a: bgsc[3] <= wd;
                6'h0b: bgnba[0] <= wd;
                6'h0c: bgnba[1] <= wd;
                6'h0d, 6'h0f, 6'h11, 6'h13: begin
                    hofs[wa[2:1] - 2'd2] <= {wd[1:0], ofs_latch[7:3], hofs_latch[2:0]};
                    ofs_latch <= wd; hofs_latch <= wd;
                    if (wa == 6'h0d) begin m7hofs <= {wd[4:0], m7_latch}; m7_latch <= wd; end
                end
                6'h0e, 6'h10, 6'h12, 6'h14: begin
                    vofs[(wa - 6'h0e) >> 1] <= {wd[1:0], ofs_latch};
                    ofs_latch <= wd;
                    if (wa == 6'h0e) begin m7vofs <= {wd[4:0], m7_latch}; m7_latch <= wd; end
                end
                6'h15: vmain <= wd;
                6'h16: vaddr[7:0] <= wd;
                6'h17: vaddr[14:8] <= wd[6:0];
                6'h18, 6'h19: if ((wa == 6'h19) == vmain[7]) vaddr <= vaddr + vstep;
                6'h1a: m7sel <= wd;
                6'h1b: begin m7a <= {wd, m7_latch}; m7_latch <= wd; end
                6'h1c: begin m7b <= {wd, m7_latch}; m7_latch <= wd; m7b_last <= wd; end
                6'h1d: begin m7c <= {wd, m7_latch}; m7_latch <= wd; end
                6'h1e: begin m7d <= {wd, m7_latch}; m7_latch <= wd; end
                6'h1f: begin m7x <= {wd[4:0], m7_latch}; m7_latch <= wd; end
                6'h20: begin m7y <= {wd[4:0], m7_latch}; m7_latch <= wd; end
                6'h21: begin cgaddr <= wd; cg_hi <= 1'b0; end
                6'h22: if (!cg_hi) begin cg_lsb <= wd; cg_hi <= 1'b1; end
                       else begin cgaddr <= cgaddr + 8'd1; cg_hi <= 1'b0; end
                6'h23: wsel[0] <= wd;
                6'h24: wsel[1] <= wd;
                6'h25: wsel[2] <= wd;
                6'h26: wh[0] <= wd;
                6'h27: wh[1] <= wd;
                6'h28: wh[2] <= wd;
                6'h29: wh[3] <= wd;
                6'h2a: wbglog <= wd;
                6'h2b: wobjlog <= wd;
                6'h2c: tm <= wd;
                6'h2d: ts <= wd;
                6'h2e: tmw <= wd;
                6'h2f: tsw <= wd;
                6'h30: cgwsel <= wd;
                6'h31: cgadsub <= wd;
                6'h32: begin
                    if (wd[5]) coldata[4:0] <= wd[4:0];
                    if (wd[6]) coldata[9:5] <= wd[4:0];
                    if (wd[7]) coldata[14:10] <= wd[4:0];
                end
                6'h33: setini <= wd;
                default: ;
            endcase
            // VRAM: the processor's write, and the latch's read (port A; never while the line is drawn)
            vload <= 1'b0;
            vload_d <= vload;
            if (vload_d) vlatch <= va_q;
            if (wr && (wa == 6'h18 || wa == 6'h19) && blanking) begin
                va_a <= vremap(vaddr, vmain[3:2]);
                va_d <= {wd, wd};
                va_we <= (wa == 6'h18) ? 2'b01 : 2'b10;
            end
            if (wr && (wa == 6'h16 || wa == 6'h17) && !busy) begin
                va_a <= vremap((wa == 6'h16) ? {vaddr[14:8], wd} : {wd[6:0], vaddr[7:0]}, vmain[3:2]);
                vload <= 1'b1;
            end

            // ---- reads with side effects ----
            if (rd) case (ra)
                6'h37: begin oph <= h_n[10:2]; opv <= v_n; latched <= 1'b1; end
                6'h38: oamaddr <= oamaddr + 10'd1;
                6'h39, 6'h3a: if ((ra == 6'h3a) == vmain[7]) begin
                    if (!busy) begin va_a <= vremap(vaddr, vmain[3:2]); vload <= 1'b1; end
                    vaddr <= vaddr + vstep;
                end
                6'h3b: begin if (cg_hi) cgaddr <= cgaddr + 8'd1; cg_hi <= !cg_hi; end
                6'h3c: oph_hi <= !oph_hi;
                6'h3d: opv_hi <= !opv_hi;
                6'h3f: begin latched <= 1'b0; oph_hi <= 1'b0; opv_hi <= 1'b0; end
                default: ;
            endcase

            // ---- a line starts ----
            if (ev_line) begin
                L <= v_n;
                mode <= bgmode[2:0]; bg3hi <= bgmode[3]; big <= bgmode[7:4];
                for (i = 0; i < 4; i = i + 1) begin
                    sc[i] <= bgsc[i]; lh[i] <= hofs[i]; lv[i] <= vofs[i];
                    f[i] <= bgmode[4 + i] ? hofs[i][3:0] : {1'b0, hofs[i][2:0]};
                end
                nba[0] <= bgnba[0][3:0]; nba[1] <= bgnba[0][7:4]; nba[2] <= bgnba[1][3:0]; nba[3] <= bgnba[1][7:4];
                ltm <= tm[4:0] | ts[4:0]; lmain <= tm[4:0]; lsub <= ts[4:0]; lmw <= tmw[4:0]; lsw <= tsw[4:0];
                lwsel0 <= wsel[0]; lwsel1 <= wsel[1]; lwsel2 <= wsel[2];
                lwh0 <= wh[0]; lwh1 <= wh[1]; lwh2 <= wh[2]; lwh3 <= wh[3];
                lwbg <= wbglog; lwobj <= wobjlog; lcgw <= cgwsel; lcgadd <= cgadsub; lcol <= coldata;
                lobsel <= obsel; bright <= inidisp[3:0];
                sfirst <= oam_prio ? oamreload[7:1] : 7'd0;
                black <= inidisp[7];
                drawing <= !inidisp[7];
                if (v_n == 9'd1) stat_over <= 8'd0;
                started <= 1'b1;
                lm7a <= m7a; lm7b <= m7b; lm7c <= m7c; lm7d <= m7d; lm7x <= m7x; lm7y <= m7y;
                lm7h <= m7hofs; lm7v <= m7vofs; lm7sel <= m7sel;
                if (bgmode[2:0] == 3'd7) f[0] <= 4'd0;
                if (inidisp[7]) begin bst <= B_DONE; sst <= S_DONE; end
                else begin
                    bst <= (bgmode[2:0] == 3'd7) ? B_DONE : B_START;
                    if (bgmode[2:0] == 3'd7 && (tm[0] || ts[0])) begin m7st <= 2'd1; m7k <= 4'd0; end
                    sst <= S_SCAN; si <= 8'd0; sv <= 2'd0; snf <= 6'd0; sslv <= 7'd0; sfull <= 1'b0;
                end
            end

            // ---- the backgrounds ----
            // a group's dots, worked out from the copies: two words of four
            if (dq_v) begin
                wq <= {bdot[7], bdot[6], bdot[5], bdot[4], bdot[3], bdot[2], bdot[1], bdot[0]};
                wq_a <= {dq_bu, 1'b0}; wq_we <= 4'd1 << dq_bn; wq_n <= 2'd2;
            end
            dq_v <= 1'b0;
            if (wq_n != 2'd0) begin
                bw_we <= wq_we;
                bw_a <= wq_a;
                bw_d <= (wq_n == 2'd2) ? wq[35:0] : wq[71:36];
                wq_a <= wq_a + 7'd1;
                wq_n <= wq_n - 2'd1;
            end
            // the pattern words coming in; with a group's last, its copies
            c2_v <= c1_v; c2_l <= c1_l; c2_k <= c1_k; c2_n <= c1_n; c2_u <= c1_u; c2_b <= c1_b;
            c1_v <= 1'b0; c1_l <= 1'b0;
            if (c2_v) begin
                case (c2_k)
                2'd0: bw0 <= vb_q; 2'd1: bw1 <= vb_q; 2'd2: bw2 <= vb_q; default: bw3 <= vb_q;
                endcase
                if (c2_l) begin
                    dq_v <= 1'b1; dq_be <= be; dq_bn <= c2_n; dq_bu <= c2_u; dq_bpp <= c2_b;
                    dq_w0 <= (c2_k == 2'd0) ? vb_q : bw0;
                    dq_w1 <= (c2_k == 2'd1) ? vb_q : bw1;
                    dq_w2 <= (c2_k == 2'd2) ? vb_q : bw2;
                    dq_w3 <= (c2_k == 2'd3) ? vb_q : bw3;
                end
            end
            case (bst)
            B_START: begin
                if (nbg_first[2]) begin bn <= nbg_first[1:0]; bu <= 6'd0; bst <= B_MAP; end
                else bst <= B_DRAIN;
            end
            B_MAP: begin vb_a <= bmap[14:0]; bst <= B_MAPW; end
            B_MAPW: bst <= B_MAPD;
            B_MAPD, B_CHR: begin
                // ask for pattern word bk (the first from the map word as it arrives)
                if (bst == B_MAPD) be <= vb_q;
                vb_a <= bchr_a[14:0];
                c1_v <= 1'b1; c1_k <= bk[1:0]; c1_n <= bn; c1_u <= bu; c1_b <= bbpp;
                if ({1'b0, bk} + 4'd1 == {1'b0, bbpp[3:1]}) begin
                    // its last: the next group's map word next
                    c1_l <= 1'b1; bk <= 3'd0;
                    if (bu == 6'd33) begin
                        if (nbg_after[2]) begin bn <= nbg_after[1:0]; bu <= 6'd0; bst <= B_MAP; end
                        else bst <= B_DRAIN;
                    end else begin bu <= bu + 6'd1; bst <= B_MAP; end
                end else begin bk <= bk + 3'd1; bst <= B_CHR; end
            end
            B_DRAIN: if (!c1_v && !c2_v && !dq_v && wq_n == 2'd0) bst <= B_DONE;
            default: ;
            endcase

            // ---- the sprites ----
            case (sst)
            S_SCAN: begin
                // ask for one a clock; test each two clocks later
                if (si != 8'd128 && !sfull) begin ob_a <= sfirst + si[6:0]; si <= si + 8'd1; end
                sa1 <= sfirst + si[6:0];
                sa2 <= sa1;
                sv <= {sv[0], si != 8'd128 && !sfull};
                if (sv[1] && !sfull && on_line(ob_q, hi_of_sa2, L[7:0], lobsel[7:5])) begin
                    if (snf == 6'd32) begin stat_over[6] <= 1'b1; sfull <= 1'b1; end
                    else begin sfound[snf[4:0]] <= sa2; snf <= snf + 6'd1; end
                end
                if ((si == 8'd128 || sfull) && sv == 2'd0) begin sj <= snf; sst <= S_PICK; end
            end
            S_PICK: begin
                if (sj == 6'd0) sst <= S_DONE;
                else begin ob_a <= sfound[sj[4:0] - 5'd1]; sst <= S_PICKW; end
            end
            S_PICKW: sst <= S_PICKD;
            S_PICKD: begin so <= ob_q; shi <= oamhi[ob_a[6:2]] >> {ob_a[1:0], 1'b0}; scol <= 6'd0; sst <= S_COL; end
            S_COL: begin
                if (!s_vis) begin
                    if (s_last) begin sj <= sj - 6'd1; sst <= S_PICK; end else scol <= scol + 6'd8;
                end else if (sslv == 7'd34) begin
                    stat_over[7] <= 1'b1;
                    if (s_last) begin sj <= sj - 6'd1; sst <= S_PICK; end else scol <= scol + 6'd8;
                end else begin
                    sslv <= sslv + 7'd1;
                    va_a <= s_ta[14:0]; ssx <= s_sx; ssat <= s_at;
                    sst <= S_RD0;
                end
            end
            S_RD0: begin va_a <= s_ta[14:0] + 15'd8; sst <= S_RD1; end
            S_RD1: begin sw0 <= va_q; sst <= S_RD2; end
            S_RD2: begin sw1 <= va_q; sk <= 4'd0; sst <= S_DOTS; end
            S_DOTS: begin
                if (s_c != 4'd0 && s_px[9:8] == 2'd0) begin
                    sw_we <= 1'b1; sw_a <= s_px[7:0];
                    sw_d <= {1'b1, ssat[5:4], 1'b1, ssat[3:1], s_c};
                end
                sk <= sk + 4'd1;
                if (sk == 4'd7) begin
                    if (s_last) begin sj <= sj - 6'd1; sst <= S_PICK; end
                    else begin scol <= scol + 6'd8; sst <= S_COL; end
                end
            end
            default: ;
            endcase

            // ---- the dots ----
            // ---- mode 7 ----
            // the starting place: product k asked at k, summed at k + 1
            if (m7st == 2'd1) begin
                m7p <= m7mul;
                if (m7k != 4'd0) begin
                    case (m7k)
                    4'd1: m7xs <= {{3{m7p[26]}}, m7p[26:6], 6'd0} + {{9{lm7x[12]}}, lm7x, 8'd0};
                    4'd2, 4'd3: m7xs <= m7xs + {{3{m7p[26]}}, m7p[26:6], 6'd0};
                    4'd4: m7ys <= {{3{m7p[26]}}, m7p[26:6], 6'd0} + {{9{lm7y[12]}}, lm7y, 8'd0};
                    4'd5, 4'd6: m7ys <= m7ys + {{3{m7p[26]}}, m7p[26:6], 6'd0};
                    4'd7: m7xs <= m7xs + {{3{m7p[26]}}, m7p[26:0]};
                    default: m7ys <= m7ys + {{3{m7p[26]}}, m7p[26:0]};
                    endcase
                end
                m7k <= m7k + 4'd1;
                if (m7k == 4'd8) begin m7st <= 2'd2; m7n <= 9'd0; m7ph <= 1'b0; end
            end
            // the dots: a map read on even clocks, a tile read on odd ones
            m7v <= {m7v[4:0], 1'b0};
            m7i1 <= m7i0; m7i2 <= m7i1; m7i3 <= m7i2; m7i4 <= m7i3; m7i5 <= m7i4;
            if (m7st == 2'd2) begin
                m7ph <= !m7ph;
                if (!m7ph && !m7n[8]) begin
                    vb_a <= {m7py[9:3], m7px[9:3]};
                    m7v[0] <= 1'b1;
                    m7i0 <= {m7n[7:0], m7py[2:0], m7px[2:0], m7out && lm7sel[7:6] == 2'd3, m7out && lm7sel[7:6] == 2'd2};
                    m7xs <= m7xs + m7dx; m7ys <= m7ys + m7dy;
                    m7n <= m7n + 9'd1;
                end
            end
            // (asked at the end of clock t: the map's word there in t + 2, the
            // tile's dot asked at the end of t + 3, there in t + 5)
            if (m7v[1]) m7t <= m7i1[1] ? 8'd0 : vb_q[7:0];           // the map's byte (tile 0 outside, if so)
            if (m7v[2]) vb_a <= {1'b0, m7t, m7i2[7:2]};                 // the tile's dot
            if (m7v[4]) begin
                m7w <= {(m7i4[0] ? 9'd0 : {1'b0, vb_q[15:8]}), m7w[35:9]};
                if (m7i4[9:8] == 2'd3) begin bw_we <= 4'd1; bw_a <= {1'b0, m7i4[15:10]}; bw_d <= {(m7i4[0] ? 9'd0 : {1'b0, vb_q[15:8]}), m7w[35:9]}; end
                if (m7i4[15:8] == 8'd255) m7st <= 2'd0;
            end

            if (started && bst == B_DONE && sst == S_DONE && wq_n == 2'd0 && !sw_we && m7st == 2'd0) begin
                started <= 1'b0; cst <= 1'b1; cx <= 9'd0; cph <= 1'b0;
            end
            p1_v <= 1'b0;
            if (cst) cph <= ~cph;
            if (cst && !cph) begin
                br_a0 <= ({1'b0, cx[7:0]} + {5'd0, f[0]}) >> 2;
                br_a1 <= ({1'b0, cx[7:0]} + {5'd0, f[1]}) >> 2;
                br_a2 <= ({1'b0, cx[7:0]} + {5'd0, f[2]}) >> 2;
                br_a3 <= ({1'b0, cx[7:0]} + {5'd0, f[3]}) >> 2;
                sr_a <= cx[7:0];
                p1_s0 <= cx[1:0] + f[0][1:0]; p1_s1 <= cx[1:0] + f[1][1:0];
                p1_s2 <= cx[1:0] + f[2][1:0]; p1_s3 <= cx[1:0] + f[3][1:0];
                p1_v <= 1'b1; p1_x <= cx[7:0];
                if (cx == 9'd255) cst <= 1'b0;
                cx <= cx + 9'd1;
            end
            if (p1_v) begin sw_we <= 1'b1; sw_a <= p1_x; sw_d <= 11'd0; end   // read: now empty for the next line
            p2_v <= p1_v; p2_x <= p1_x; p2_s0 <= p1_s0; p2_s1 <= p1_s1; p2_s2 <= p1_s2; p2_s3 <= p1_s3;
            // p2: the main dot's colour asked, the rest decided; p3: the sub
            // dot's asked; p4: the main's taken; p5: the sub's, and the maths;
            // p6: brightness, out
            p3_v <= p2_v; p3_x <= p2_x;
            if (p2_v) begin
                cgb_a <= black ? 8'd0 : idx; p3_sidx <= sidx;
                case (lcgw[7:6]) 2'd0: p3_clip <= 1'b0; 2'd1: p3_clip <= !wn[5]; 2'd2: p3_clip <= wn[5]; default: p3_clip <= 1'b1; endcase
                p3_math <= (lcgw[5:4] == 2'd0 || (lcgw[5:4] == 2'd1 && wn[5]) || (lcgw[5:4] == 2'd2 && !wn[5]))
                           && lcgadd[lay] && (lay != 3'd4 || idx[6]);
                p3_fixed <= !lcgw[1] || slay == 3'd5;
                p3_sback <= slay == 3'd5;
            end
            if (p3_v) cgb_a <= p3_sidx;
            p4_v <= p3_v; p4_x <= p3_x; p4_clip <= p3_clip; p4_math <= p3_math; p4_fixed <= p3_fixed; p4_sback <= p3_sback;
            if (p4_v) p5_m <= p4_clip ? 15'd0 : cgb_q;
            p5_v <= p4_v; p5_x <= p4_x; p5_clip <= p4_clip; p5_math <= p4_math; p5_fixed <= p4_fixed; p5_sback <= p4_sback;
            p6_v <= p5_v; p6_x <= p5_x;
            if (p5_v) begin
                if (p5_math) p6_c <= { cmath(p5_m[14:10], p5_o[14:10], lcgadd[7], p5_half),
                                       cmath(p5_m[9:5], p5_o[9:5], lcgadd[7], p5_half),
                                       cmath(p5_m[4:0], p5_o[4:0], lcgadd[7], p5_half) };
                else p6_c <= p5_m;
            end
            if (p6_v) begin
                pix_we <= 1'b1; pix_x <= p6_x; pix_line <= L[7:0] - 8'd1;
                pix <= black ? 15'd0 : {dim(p6_c[14:10], bright), dim(p6_c[9:5], bright), dim(p6_c[4:0], bright)};
            end
`ifdef VERILATOR
            if (h_n == 11'd1095 && drawing && (cst || p1_v || p2_v || p3_v || p4_v || p5_v || p6_v || started))
                $display("snes_ppu: line %0d not done by h = 1096", L);
`endif
        end
    end
endmodule
`default_nettype wire
