/*
 * mach65 NES -- the picture unit: 341 dots a line, 262 lines a frame,
 * a background of tiles and 64 sprites, eight on a line.
 *
 * One `ce` is one dot. The model's ppu_tick() (model/nes.c) is the
 * same thing in C, statement for statement, and the two are compared
 * dot for dot (sim/nes_tb.cpp).
 *
 * The processor's side: `reg_cs` goes with the `ce` of the dot the
 * access falls together with. What is read (`reg_q`) is the state
 * before that dot; what the access changes counts from the dot after,
 * and wins over what the dot itself would have set.
 *
 * The memory side: `addr` is a register and holds for the dot; `din`
 * is that address's byte, any time before the next `ce`.
 *
 * What is not there yet: docs/nes.md.
 * Sources: NESDEV-PPU.
 */
`default_nettype none
module nes_ppu #(
    parameter ODD_SKIP = 1          // 0, for display tests only: every frame the full length
) (
    input  wire        clk,
    input  wire        ce,
    input  wire        rst,         // power-on
    input  wire        soft_rst,    // the reset button: control, mask and scroll registers only
    input  wire        off,         // as `rst`, but the dot and line counters run on (the machine is off, its picture clock is not)
    // the processor's side
    input  wire        reg_cs,
    input  wire        reg_rw,      // 1 = read
    input  wire [2:0]  reg_a,
    input  wire [7:0]  reg_d,
    output reg  [7:0]  reg_q,
    output wire        nmi,         // as it will be after this dot and this access
    // the picture unit's memory
    output reg  [13:0] addr,
    // The pattern address that `addr` will show a few dots from now, as
    // early as it is known, for a memory that needs longer than two
    // dots: a tile's, at the end of the first dot of its eight (its
    // number has then arrived from the name table): four dots before
    // the address itself, five before the first byte is taken. A
    // sprite's, at its slot's start. With the picture off, `addr`
    // itself. A memory may ignore it.
    output reg  [13:0] pre_addr,
    // For a memory that must find room for other work between the
    // fetches: `pre_tog` turns over with every early address of the
    // fetch pattern (changed or not; they are seven dots apart at the
    // least), and `pre_fast` says that pattern is running or will be
    // within 41 dots (the last dots of the line before the first).
    output reg         pre_tog,
    output wire        pre_fast,
    input  wire [7:0]  din,
    output reg         we,          // one clock, after the ce of a write to the data port
    output reg  [13:0] waddr,
    output reg  [7:0]  wdata,
    // the picture: colour (6 bits) and emphasis (3), one clock a dot
    output reg         pix_stb,
    output reg  [8:0]  pix,
    output reg  [7:0]  pix_x,
    output reg  [7:0]  pix_y,
    // where it is
    output reg  [8:0]  dot,
    output reg  [8:0]  line,
    output reg         odd,
    // for the cartridge (MMC5 watches them)
    output wire        ren_o,       // the picture on
    output wire        spr16_o      // sprites 8x16
);
    // registers
    reg        nmi_en, spr16, bg_tab, spr_tab, inc32;
    reg        grey, bg_left, spr_left, bg_en, spr_en;
    reg [2:0]  emph;
    reg        vbl, s0hit, ovf;
    reg [14:0] v, t;
    reg [2:0]  fx;
    reg        w;
    reg [7:0]  oam_addr, rdbuf, iolatch;
    reg [7:0]  rd_latch;
    reg [1:0]  rd_cnt;              // a read of the data port fills the buffer three dots later
    reg [5:0]  decay0, decay1, decay2;  // frames left to bits 7-6, 5, 4-0 of iolatch
    reg [5:0]  pal [0:31];
    reg [7:0]  oam [0:255];         // sprite memory: y, tile, attributes, x of each of the 64
    // background
    reg [7:0]  nt, ptl;
    reg [1:0]  at;
    reg [15:0] bgl, bgh, atl, ath;
    // sprites: found for the next line, and on this one
    reg [7:0]  sec_y [0:7];
    reg [7:0]  sec_t [0:7];
    reg [7:0]  sec_a [0:7];
    reg [7:0]  sec_x [0:7];
    reg [7:0]  sec_ok;
    reg [3:0]  sec_n;
    reg        sec_s0;
    reg [5:0]  ev_n;                // the search through the 64: which sprite,
    reg [1:0]  ev_m;                // which of its bytes,
    reg [2:0]  ev_state;
    reg [7:0]  ev_latch;            // and the byte read
    reg [7:0]  sp_lo [0:7];
    reg [7:0]  sp_hi [0:7];
    reg [7:0]  sp_x  [0:7];
    reg [1:0]  sp_pal [0:7];
    reg [7:0]  sp_pri;
    reg        s0line;

    integer i0;
    initial begin
        for (i0 = 0; i0 < 32; i0 = i0 + 1) pal[i0] = 6'd0;
        for (i0 = 0; i0 < 256; i0 = i0 + 1) oam[i0] = 8'd0;
    end

    // The processor looks at the NMI line as its cycle ends: it sees the
    // flag and the enable as this dot and this access leave them.
    wire vbl_nx = (reg_cs && reg_rw && reg_a == 3'd2) ? 1'b0 :
                  (line == 9'd261 && dot == 9'd1) ? 1'b0 :
                  (line == 9'd241 && dot == 9'd1) ? 1'b1 : vbl;
    wire nmi_en_nx = (reg_cs && !reg_rw && reg_a == 3'd0) ? reg_d[7] : nmi_en;
    assign nmi = vbl_nx & nmi_en_nx;

    wire ren = bg_en | spr_en;
    assign ren_o = ren;
    assign spr16_o = spr16;
    wire vis = (line < 9'd240);
    wire pre = (line == 9'd261);
    assign pre_fast = ren && (vis || pre || (line == 9'd260 && dot >= 9'd300));

    function [4:0] pal_index;
        input [4:0] a;
        pal_index = (a[4] && a[1:0] == 2'b00) ? {1'b0, a[3:0]} : a;
    endfunction

    // ---- the dot on the screen ----
    wire [7:0] x_now = dot[7:0] - 8'd1;
    wire       left8 = (x_now < 8'd8);
    wire [3:0] fsel = 4'd15 - {1'b0, fx};
    wire [1:0] bg_raw = {bgh[fsel], bgl[fsel]};
    wire [1:0] bg_pix = (bg_en && (!left8 || bg_left)) ? bg_raw : 2'd0;
    wire [1:0] bg_att = {ath[fsel], atl[fsel]};

    reg  [1:0] sp_pix, sp_att;
    reg        sp_back;
    reg  [1:0] pk;
    integer    k;
    always @* begin
        sp_pix = 2'd0; sp_att = 2'd0; sp_back = 1'b0;
        for (k = 7; k >= 0; k = k - 1) begin
            pk = {sp_hi[k][7], sp_lo[k][7]};
            if (sp_x[k] == 8'd0 && pk != 2'd0 && spr_en && (!left8 || spr_left)) begin
                sp_pix = pk; sp_att = sp_pal[k]; sp_back = sp_pri[k];
            end
        end
    end
    wire [1:0] pix0 = (sp_x[0] == 8'd0) ? {sp_hi[0][7], sp_lo[0][7]} : 2'd0;
    wire       hit0 = s0line && pix0 != 2'd0 && bg_pix != 2'd0 && spr_en && (!left8 || spr_left) && x_now != 8'd255;

    wire [4:0] idx_ren = (sp_pix != 2'd0 && (bg_pix == 2'd0 || !sp_back)) ? {1'b1, sp_att, sp_pix} :
                         (bg_pix != 2'd0) ? {1'b0, bg_att, bg_pix} : 5'd0;
    wire [4:0] idx = (!ren && v[13:8] == 6'h3f) ? pal_index(v[4:0]) : idx_ren;
    wire [5:0] colour = pal[idx] & (grey ? 6'h30 : 6'h3f);

    // ---- what the processor reads ----
    wire [7:0] oam_raw = oam[oam_addr];
    // while the picture is drawn, the port shows what the search is at
    wire [7:0] oam_q = (ren && vis && dot >= 9'd1 && dot <= 9'd64) ? 8'hff :
                       (ren && vis && dot >= 9'd65 && dot <= 9'd256) ? ev_latch :
                       (oam_addr[1:0] == 2'd2) ? (oam_raw & 8'he3) : oam_raw;
    wire       pal_rd = (v[13:8] == 6'h3f);
    wire [5:0] pal_v = pal[pal_index(v[4:0])] & (grey ? 6'h30 : 6'h3f);
    always @* begin
        case (reg_a)
        3'd2: reg_q = {vbl, s0hit, ovf, iolatch[4:0]};
        3'd4: reg_q = oam_q;
        3'd7: reg_q = (v[13:8] == 6'h3f) ? {iolatch[7:6], pal_v} : rdbuf;
        default: reg_q = iolatch;
        endcase
    end

    // ---- sprites of the next line ----
    wire [7:0]  ev_rd = oam[{ev_n, ev_m}];
    wire [8:0]  ev_diff = line - {1'b0, ev_latch};      // not below the sprite's first line,
    wire        ev_on = !ev_diff[8] && (spr16 ? (ev_diff[7:0] < 8'd16) : (ev_diff[7:0] < 8'd8));    // and within its height
    wire [5:0]  ev_n1 = ev_n + 6'd1;
    wire [1:0]  ev_m1 = ev_m + 2'd1;

    wire [8:0]  sf_d  = dot - 9'd257;
    wire [2:0]  sf_k  = sf_d[5:3];
    wire [2:0]  sf_q  = sf_d[2:0];
    wire [7:0]  sf_r0 = line[7:0] - sec_y[sf_k];
    wire [7:0]  sf_a  = sec_a[sf_k];
    wire [7:0]  sf_t  = sec_t[sf_k];
    wire [3:0]  sf_row = sf_a[7] ? ((spr16 ? 4'd15 : 4'd7) - sf_r0[3:0]) : sf_r0[3:0];
    // the same for the slot that begins with the next dot (pre_addr)
    wire [8:0]  pf_d  = dot - 9'd256;
    wire [2:0]  pf_k  = pf_d[5:3];
    wire [7:0]  pf_r0 = line[7:0] - sec_y[pf_k];
    wire [7:0]  pf_a  = sec_a[pf_k];
    wire [7:0]  pf_t  = sec_t[pf_k];
    wire [3:0]  pf_row = pf_a[7] ? ((spr16 ? 4'd15 : 4'd7) - pf_r0[3:0]) : pf_r0[3:0];
    wire [12:0] pf_pa = spr16 ? {pf_t[0], pf_t[7:1], pf_row[3], 1'b0, pf_row[2:0]}
                              : {spr_tab, pf_t, 1'b0, pf_row[2:0]};
    wire [12:0] sf_pa = spr16 ? {sf_t[0], sf_t[7:1], sf_row[3], 1'b0, sf_row[2:0]}
                              : {spr_tab, sf_t, 1'b0, sf_row[2:0]};
    function [7:0] rev8;
        input [7:0] b;
        rev8 = {b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7]};
    endfunction

    wire fetch = (dot >= 9'd1 && dot <= 9'd256) || (dot >= 9'd321 && dot <= 9'd336);
    wire [8:0] dm1 = dot - 9'd1;
    wire [2:0] q = dm1[2:0];

    // values that change within a dot, in the model's order
    reg [14:0] vn, tn;
    reg [7:0]  oan;
    reg [4:0]  cy;
    integer    j;

    always @(posedge clk) begin
        pix_stb <= 1'b0;
        we <= 1'b0;
        if (rst || off) begin
            if (rst) begin dot <= 9'd0; line <= 9'd0; odd <= 1'b0; end
            else if (ce) begin
                if (dot == 9'd340) begin
                    dot <= 9'd0;
                    if (line == 9'd261) begin line <= 9'd0; odd <= ~odd; end
                    else line <= line + 9'd1;
                end else dot <= dot + 9'd1;
            end
            nmi_en <= 1'b0; spr16 <= 1'b0; bg_tab <= 1'b0; spr_tab <= 1'b0; inc32 <= 1'b0;
            grey <= 1'b0; bg_left <= 1'b0; spr_left <= 1'b0; bg_en <= 1'b0; spr_en <= 1'b0; emph <= 3'd0;
            vbl <= 1'b0; s0hit <= 1'b0; ovf <= 1'b0;
            v <= 15'd0; t <= 15'd0; fx <= 3'd0; w <= 1'b0;
            oam_addr <= 8'd0; rdbuf <= 8'd0; iolatch <= 8'd0;
            rd_latch <= 8'd0; rd_cnt <= 2'd0; decay0 <= 6'd0; decay1 <= 6'd0; decay2 <= 6'd0;
            ev_n <= 6'd0; ev_m <= 2'd0; ev_state <= 3'd0; ev_latch <= 8'd0;
            addr <= 14'd0; pre_addr <= 14'd0; pre_tog <= 1'b0; nt <= 8'd0; ptl <= 8'd0; at <= 2'd0;
            bgl <= 16'd0; bgh <= 16'd0; atl <= 16'd0; ath <= 16'd0;
            sec_ok <= 8'd0; sec_n <= 4'd0; sec_s0 <= 1'b0; s0line <= 1'b0; sp_pri <= 8'd0;
            for (j = 0; j < 8; j = j + 1) begin
                sp_lo[j] <= 8'd0; sp_hi[j] <= 8'd0; sp_x[j] <= 8'd0; sp_pal[j] <= 2'd0;
                sec_y[j] <= 8'd0; sec_t[j] <= 8'd0; sec_a[j] <= 8'd0; sec_x[j] <= 8'd0;
            end
        end else if (ce) begin
            vn = v; tn = t; oan = oam_addr;

            // the dot on the screen
            if (vis && dot >= 9'd1 && dot <= 9'd256) begin
                pix_stb <= 1'b1;
                pix <= {emph, colour};
                pix_x <= x_now;
                pix_y <= line[7:0];
                if (hit0) s0hit <= 1'b1;
                for (j = 0; j < 8; j = j + 1) begin
                    if (sp_x[j] != 8'd0) sp_x[j] <= sp_x[j] - 8'd1;
                    else begin sp_lo[j] <= {sp_lo[j][6:0], 1'b0}; sp_hi[j] <= {sp_hi[j][6:0], 1'b0}; end
                end
            end

            if (ren && (vis || pre)) begin
                // the background: a tile every eight dots, two tiles ahead
                if (fetch) begin
                    bgl <= {bgl[14:0], 1'b0}; bgh <= {bgh[14:0], 1'b0};
                    atl <= {atl[14:0], 1'b0}; ath <= {ath[14:0], 1'b0};
                    case (q)
                    3'd1: nt <= din;
                    3'd3: at <= din[{v[6], v[1], 1'b0} +: 2];
                    3'd5: ptl <= din;
                    3'd7: begin
                        bgl <= {bgl[14:0], 1'b0} | {8'd0, ptl};
                        bgh <= {bgh[14:0], 1'b0} | {8'd0, din};
                        atl <= {atl[14:0], 1'b0} | {8'd0, {8{at[0]}}};
                        ath <= {ath[14:0], 1'b0} | {8'd0, {8{at[1]}}};
                        // one tile to the right
                        if (vn[4:0] == 5'd31) begin vn[4:0] = 5'd0; vn[10] = ~vn[10]; end
                        else vn[4:0] = vn[4:0] + 5'd1;
                    end
                    default: ;
                    endcase
                end
                if (dot == 9'd256) begin        // one line down
                    if (vn[14:12] != 3'd7) vn[14:12] = vn[14:12] + 3'd1;
                    else begin
                        vn[14:12] = 3'd0;
                        cy = vn[9:5];
                        if (cy == 5'd29) begin cy = 5'd0; vn[11] = ~vn[11]; end
                        else if (cy == 5'd31) cy = 5'd0;
                        else cy = cy + 5'd1;
                        vn[9:5] = cy;
                    end
                end
                if (dot == 9'd257) begin vn[10] = t[10]; vn[4:0] = t[4:0]; end
                if (pre && dot >= 9'd280 && dot <= 9'd304) begin vn[14:11] = t[14:11]; vn[9:5] = t[9:5]; end
                // The address for the next dot. A fetch is two dots: the
                // address comes out with the first, the byte is taken at
                // the end of the second. (Cartridges watch these
                // addresses: the MMC3 counts lines by them.)
                if (dot <= 9'd255 || (dot >= 9'd320 && dot <= 9'd335)) begin
                    case (dot[2:0])
                    3'd0: addr <= {2'b10, vn[11:0]};
                    3'd2: addr <= {2'b10, vn[11:10], 4'b1111, vn[9:7], vn[4:2]};
                    3'd4: addr <= {1'b0, bg_tab, nt, 1'b0, vn[14:12]};
                    3'd6: addr <= {1'b0, bg_tab, nt, 1'b1, vn[14:12]};
                    default: ;
                    endcase
                end else if (dot <= 9'd319) begin
                    case (dot[2:0])
                    3'd0, 3'd2: addr <= {2'b10, vn[11:0]};
                    3'd4: addr <= {1'b0, sf_pa};
                    3'd6: addr <= {1'b0, sf_pa[12:4], 1'b1, sf_pa[2:0]};
                    default: ;
                    endcase
                end else if (dot == 9'd336 || dot == 9'd338) addr <= {2'b10, vn[11:0]};
                if ((dot <= 9'd255 || (dot >= 9'd320 && dot <= 9'd335)) && dot[2:0] == 3'd1) begin
                    pre_addr <= {1'b0, bg_tab, din, 1'b0, vn[14:12]}; pre_tog <= ~pre_tog;
                end else if (dot >= 9'd256 && dot <= 9'd319 && dot[2:0] == 3'd0) begin
                    pre_addr <= {1'b0, pf_pa}; pre_tog <= ~pre_tog;
                end

                // Which sprites are on the next line. From dot 65 the 64 are
                // gone through a byte at a time: read on the odd dots, acted
                // on on the even ones. A sprite on the line takes eight dots
                // (its four bytes are copied), one that is not takes two.
                // When eight are found the search goes on for a ninth, to
                // set the overflow flag, and there the real unit's mistake
                // is kept: it steps on to the next byte as well as the next
                // sprite, so it compares the wrong bytes.
                if (dot == 9'd64) begin
                    sec_n <= 4'd0; sec_s0 <= 1'b0; sec_ok <= 8'd0;
                    ev_n <= 6'd0; ev_m <= 2'd0; ev_state <= 3'd0;
                end
                if (vis && dot >= 9'd65 && dot <= 9'd256) begin
                    if (dot[0])
                        ev_latch <= ev_rd;
                    else case (ev_state)
                    3'd0: begin             // a sprite's first byte
                        sec_y[sec_n[2:0]] <= ev_latch;
                        if (ev_on) begin
                            if (ev_n == 6'd0) sec_s0 <= 1'b1;
                            ev_m <= 2'd1; ev_state <= 3'd1;
                        end else begin
                            ev_n <= ev_n1;
                            if (ev_n1 == 6'd0) ev_state <= 3'd4;
                        end
                    end
                    3'd1: begin             // its other three
                        if (ev_m == 2'd1) sec_t[sec_n[2:0]] <= ev_latch;
                        else if (ev_m == 2'd2) sec_a[sec_n[2:0]] <= ev_latch;
                        else sec_x[sec_n[2:0]] <= ev_latch;
                        ev_m <= ev_m1;
                        if (ev_m1 == 2'd0) begin
                            sec_ok[sec_n[2:0]] <= 1'b1; sec_n <= sec_n + 4'd1;
                            ev_n <= ev_n1;
                            ev_state <= (ev_n1 == 6'd0) ? 3'd4 : (sec_n == 4'd7) ? 3'd2 : 3'd0;
                        end
                    end
                    3'd2: begin             // eight found: is there a ninth?
                        ev_m <= ev_m1;
                        if (ev_on) begin
                            ovf <= 1'b1;
                            if (ev_m1 == 2'd0) ev_n <= ev_n1;
                            ev_state <= 3'd3;
                        end else begin
                            ev_n <= ev_n1;
                            if (ev_n1 == 6'd0) ev_state <= 3'd4;
                        end
                    end
                    3'd3: begin             // the ninth's other bytes are read, to no purpose
                        ev_m <= ev_m1;
                        if (ev_m1 == 2'd0) begin ev_n <= ev_n1; ev_state <= 3'd4; end
                    end
                    default: ev_n <= ev_n1;
                    endcase
                end
                // their patterns
                if (dot >= 9'd257 && dot <= 9'd320) begin
                    oan = 8'd0;
                    case (sf_q)
                    3'd5: ptl <= din;
                    3'd7: begin
                        sp_lo[sf_k] <= !sec_ok[sf_k] ? 8'd0 : sf_a[6] ? rev8(ptl) : ptl;
                        sp_hi[sf_k] <= !sec_ok[sf_k] ? 8'd0 : sf_a[6] ? rev8(din) : din;
                        sp_pal[sf_k] <= sf_a[1:0]; sp_pri[sf_k] <= sf_a[5];
                        sp_x[sf_k] <= sec_x[sf_k];
                    end
                    default: ;
                    endcase
                    if (dot == 9'd257) s0line <= sec_s0;
                end
            end
            if (!ren || (!vis && !pre)) begin addr <= vn[13:0]; pre_addr <= vn[13:0]; end

            if (rd_cnt != 2'd0) begin
                rd_cnt <= rd_cnt - 2'd1;
                if (rd_cnt == 2'd1) rdbuf <= rd_latch;
            end

            // the flags
            if (line == 9'd241 && dot == 9'd1) begin
                vbl <= 1'b1;
                // the register latch forgets: a bit not refreshed for 36 frames (0.6 s) is 0
                if (decay0 != 6'd0) begin decay0 <= decay0 - 6'd1; if (decay0 == 6'd1) iolatch[7:6] <= 2'd0; end
                if (decay1 != 6'd0) begin decay1 <= decay1 - 6'd1; if (decay1 == 6'd1) iolatch[5] <= 1'b0; end
                if (decay2 != 6'd0) begin decay2 <= decay2 - 6'd1; if (decay2 == 6'd1) iolatch[4:0] <= 5'd0; end
            end
            if (pre && dot == 9'd1) begin vbl <= 1'b0; s0hit <= 1'b0; ovf <= 1'b0; end

            // the counters; every other frame is a dot shorter while drawing
            if (dot == 9'd340 || (pre && dot == 9'd339 && odd && ren && ODD_SKIP != 0)) begin
                dot <= 9'd0;
                if (line == 9'd261) begin line <= 9'd0; odd <= ~odd; end
                else line <= line + 9'd1;
            end else
                dot <= dot + 9'd1;

            // the processor's access, after the dot
            if (reg_cs && reg_rw) begin
                // a read refreshes the latch only in the bits the unit itself drove
                if (reg_a == 3'd2) begin iolatch[7:5] <= reg_q[7:5]; decay0 <= 6'd36; decay1 <= 6'd36; end
                if (reg_a == 3'd4 || (reg_a == 3'd7 && !pal_rd)) begin
                    iolatch <= reg_q; decay0 <= 6'd36; decay1 <= 6'd36; decay2 <= 6'd36;
                end
                if (reg_a == 3'd7 && pal_rd) begin iolatch[5:0] <= reg_q[5:0]; decay1 <= 6'd36; decay2 <= 6'd36; end
                if (reg_a == 3'd2) begin vbl <= 1'b0; w <= 1'b0; end
                if (reg_a == 3'd7) begin
                    // what the bus carried in this dot, in the buffer three dots
                    // on: a second read in the very next cycle still gets the old byte
                    rd_latch <= din; rd_cnt <= 2'd3;
                    vn = vn + (inc32 ? 15'd32 : 15'd1);
                end
            end
            if (reg_cs && !reg_rw) begin
                iolatch <= reg_d; decay0 <= 6'd36; decay1 <= 6'd36; decay2 <= 6'd36;
                case (reg_a)
                3'd0: begin
                    nmi_en <= reg_d[7]; spr16 <= reg_d[5]; bg_tab <= reg_d[4]; spr_tab <= reg_d[3];
                    inc32 <= reg_d[2];
                    tn[11:10] = reg_d[1:0];
                end
                3'd1: begin
                    grey <= reg_d[0]; bg_left <= reg_d[1]; spr_left <= reg_d[2];
                    bg_en <= reg_d[3]; spr_en <= reg_d[4]; emph <= reg_d[7:5];
                end
                3'd3: oan = reg_d;
                3'd4: begin
                    oam[oan] <= reg_d;
                    oan = oan + 8'd1;
                end
                3'd5: begin
                    if (!w) begin tn[4:0] = reg_d[7:3]; fx <= reg_d[2:0]; end
                    else begin tn[14:12] = reg_d[2:0]; tn[9:5] = reg_d[7:3]; end
                    w <= ~w;
                end
                3'd6: begin
                    if (!w) tn[14:8] = {1'b0, reg_d[5:0]};
                    else begin tn[7:0] = reg_d; vn = tn; end
                    w <= ~w;
                end
                3'd7: begin
                    if (vn[13:8] == 6'h3f) pal[pal_index(vn[4:0])] <= reg_d[5:0];
                    else begin we <= 1'b1; waddr <= vn[13:0]; wdata <= reg_d; end
                    vn = vn + (inc32 ? 15'd32 : 15'd1);
                end
                default: ;
                endcase
            end
            v <= vn; t <= tn; oam_addr <= oan;
        end
        if (soft_rst && !rst && !off) begin
            nmi_en <= 1'b0; spr16 <= 1'b0; bg_tab <= 1'b0; spr_tab <= 1'b0; inc32 <= 1'b0;
            grey <= 1'b0; bg_left <= 1'b0; spr_left <= 1'b0; bg_en <= 1'b0; spr_en <= 1'b0; emph <= 3'd0;
            t <= 15'd0; fx <= 3'd0; w <= 1'b0; rdbuf <= 8'd0;
        end
    end
endmodule
`default_nettype wire
