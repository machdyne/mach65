/*
 * mach65 NES -- MMC5 (mapper 5), the part of the cartridge logic that
 * is its alone. model/nes_cart.h says what each register does; this is
 * the same, clock for clock with the model's dots.
 *
 * What it gives nes_cart.v: the program bank for the processor's
 * address and whether that is the cartridge's RAM; the pattern ROM's
 * address for the picture unit's address and for its early one; under
 * each quarter of the name tables, the console's page; and for a read
 * of the name tables that is MMC5's own (its 1 KB of RAM, "fill", the
 * extended attributes, the split), the byte. Its own reads (5204h-
 * 5206h, the RAM at 5C00h) and its request.
 *
 * The picture unit's fetch is told from its dot and line (MMC5 itself
 * counts the fetches): the background's name, attribute and pattern
 * bytes, the sprites' patterns. The early pattern address is mapped as
 * the fetch it is for: a tile's comes in the tile's own dots, a
 * sprite's in the sprites' dots.
 *
 * Timing against the model, whose cart_dot() runs before each dot and
 * whose reads in that dot see what it did: here a dot's changes count
 * from the next dot. So nothing that changes in a dot is read in that
 * dot: the tile's ExRAM byte is taken at its first dot (the name byte,
 * which does not use it, is read then), and the lines are counted at
 * the fifth (a pattern byte, which does not use the split's line).
 *
 * Sources: NESDEV-MAP (the MMC5 page).
 */
`default_nettype none
module nes_mmc5 (
    input  wire        clk,
    input  wire        rst,
    input  wire        dot_ce,
    input  wire        cpu_ce,
    input  wire [15:0] b_addr,
    input  wire        b_rw,
    input  wire [7:0]  b_dout,
    input  wire [8:0]  dot,
    input  wire [8:0]  line,
    input  wire        ren,             // the picture on (background or sprites)
    input  wire        spr16,           // sprites 8x16
    input  wire [13:0] p_addr,
    input  wire [13:0] p_pre,
    input  wire [13:0] p_waddr,
    input  wire        p_we,
    input  wire [7:0]  p_wdata,
    output wire [6:0]  prg_bank,        // for b_addr in 8000h-FFFFh
    output wire        prg_ram,         // ... it is the RAM (8000h-DFFFh)
    output wire        ram_ok,          // writes to the RAM allowed
    output wire [17:0] chr_a,           // the pattern ROM's address for p_addr
    output wire [17:0] chr_p,           // ... for p_pre
    output wire [3:0]  nt_page,         // the console's page under each quarter (where it is one)
    output wire        nt_ovr,          // p_addr's name table byte is MMC5's ...
    output wire [7:0]  nt_q,            // ... this (a clock after the address)
    output wire        nt_wblock,       // a write to p_waddr is not the console's
    output wire        rd_hit,
    output wire [7:0]  rd_q,
    output wire        irq
);
    reg [1:0]  prg_mode, chr_mode, prot1, prot2, ex_mode, fill_attr, chr_hi;
    reg [7:0]  nt_map, fill_tile;
    reg [7:0]  prg [0:4];
    reg [9:0]  chr_av [0:7];
    reg [9:0]  chr_bv [0:3];
    reg        last_b;
    reg [7:0]  split_ctl, split_scroll, split_bank, split_y;
    reg [7:0]  irq_target, line_cnt, mul_a, mul_b, ext;
    reg        irq_en, irq_pend, in_frame;

    // ---- the fetch ----
    wire vp     = line < 9'd240 || line == 9'd261;
    wire active = ren && vp && dot != 9'd0;
    wire f_sp   = active && dot >= 9'd257 && dot <= 9'd320;
    wire f_bgw  = active && !f_sp;                  // dots 1-256, 321-340
    wire [2:0] sub = dot[2:0] - 3'd1;
    wire f_nt   = f_bgw && sub[2:1] == 2'd0;
    wire f_at   = f_bgw && sub[2:1] == 2'd1;
    wire f_bg   = f_bgw && sub[2];
    wire [8:0] dm1 = dot - 9'd1;
    wire [8:0] dm321 = dot - 9'd321;
    wire [5:0] k = (dot <= 9'd256) ? {1'b0, dm1[7:3]} + 6'd2 : (dot <= 9'd336) ? {5'd0, dm321[3]} : 6'd34;
    wire [4:0] split_t = split_ctl[4:0];
    wire in_split = split_ctl[7] && !ex_mode[1] && k < 6'd34 && (split_ctl[6] ? k >= {1'b0, split_t} : k < {1'b0, split_t});
    wire [4:0] srow = split_y[7:3];
    wire [4:0] scol = k[4:0];

    // ---- its RAM: the processor's port, and the picture unit's ----
    reg [7:0] ex [0:1023];
    reg [7:0] ex_qa, ex_qb;
    wire [1:0] src = nt_map[{p_addr[11:10], 1'b0} +: 2];
    wire [9:0] ex_rb = (in_split && f_nt) ? {srow, scol} :
                       (in_split && f_at) ? {4'b1111, srow[4:2], scol[4:2]} : p_addr[9:0];
    wire [1:0] wsrc = nt_map[{p_waddr[11:10], 1'b0} +: 2];
    wire ex_pwe = p_we && p_waddr[13] && wsrc == 2'd2 && !ex_mode[1];
    wire wr5 = cpu_ce && !b_rw && b_addr[15:12] == 4'h5;
    wire ex_cpu = b_addr[15:10] == 6'b010111;       // 5C00h-5FFFh
    // the frame as it will stand after this clock (see below)
    reg  in_frame_n, irq_pend_n, pend_seen;
    reg  [7:0] line_cnt_n;
    wire ex_cwe = wr5 && ex_cpu && ex_mode != 2'd3;
    wire [7:0] ex_cd = (!ex_mode[1] && !in_frame_n) ? 8'd0 : b_dout;
    integer i0;
    initial for (i0 = 0; i0 < 1024; i0 = i0 + 1) ex[i0] = 8'd0;
    // One port writes, so that it is a block RAM (this Yosys makes none
    // of two writing ports): the processor's, which a write of 2007h
    // borrows for its one clock -- the clock after the processor's write
    // cycle began, when the processor itself writes nothing, and what
    // the port reads is read again the next clock.
    wire [9:0] ex_a = ex_pwe ? p_waddr[9:0] : b_addr[9:0];
    always @(posedge clk) begin
        ex_qa <= ex[ex_a];
        if (ex_cwe || ex_pwe) ex[ex_a] <= ex_pwe ? p_wdata : ex_cd;
    end
    always @(posedge clk) ex_qb <= ex[ex_rb];

    // ---- the name tables ----
    wire [2:0] sat = {srow[1], scol[1], 1'b0};                  // the attribute's shift
    wire [7:0] sp_at = ex_qb >> sat;
    assign nt_ovr = p_addr[13] && ((in_split && (f_nt || f_at)) || (f_at && ex_mode == 2'd1) || src[1]);
    assign nt_q = (in_split && f_nt) ? ex_qb :
                  (in_split && f_at) ? {4{sp_at[1:0]}} :
                  (f_at && ex_mode == 2'd1) ? {4{ext[7:6]}} :
                  src == 2'd2 ? (ex_mode[1] ? 8'd0 : ex_qb) :
                  (p_addr[9:6] == 4'b1111) ? {4{fill_attr}} : fill_tile;
    assign nt_page = {nt_map[6], nt_map[4], nt_map[2], nt_map[0]};
    assign nt_wblock = wsrc[1];

    // ---- the program ----
    wire [1:0] s = b_addr[14:13];
    reg  [7:0] pv;
    always @* begin
        case (prg_mode)
        2'd0: pv = {1'b1, prg[4][6:2], s};
        2'd1: pv = s[1] ? {1'b1, prg[4][6:1], s[0]} : {prg[2][7:1], s[0]};
        2'd2: pv = !s[1] ? {prg[2][7:1], s[0]} : s[0] ? {1'b1, prg[4][6:0]} : prg[3];
        default: pv = s == 2'd3 ? {1'b1, prg[4][6:0]} : prg[{1'b0, s} + 3'd1];
        endcase
    end
    assign prg_bank = pv[6:0];
    assign prg_ram = b_addr[15] && !pv[7];
    assign ram_ok = prot1 == 2'd2 && prot2 == 2'd1;

    // ---- the patterns ----
    // the set: with 8x16 sprites the second for the background, the first
    // for the sprites, the last written with the picture off
    wire nofetch = !f_bgw && !f_sp;
    wire bset = spr16 && (nofetch ? last_b : !f_sp);
    // the 1 KB bank for slot t, of the set given
    function [9:0] cb(input [2:0] t, input b);
        reg [9:0] v;
        begin
            case (chr_mode)
            2'd0: begin v = b ? chr_bv[3] : chr_av[7]; cb = {v[6:0], t}; end
            2'd1: begin v = b ? chr_bv[3] : chr_av[{t[2], 2'b11}]; cb = {v[7:0], t[1:0]}; end
            2'd2: begin v = b ? chr_bv[{t[1], 1'b1}] : chr_av[{t[2:1], 1'b1}]; cb = {v[8:0], t[0]}; end
            default: cb = b ? chr_bv[t[1:0]] : chr_av[t];
            endcase
        end
    endfunction
    // a background pattern fetch in the split, or with extended attributes
    wire [17:0] bg_sp = {split_bank[5:0], 12'd0};
    wire [17:0] bg_ex = {ext[5:0], 12'd0};
    wire [9:0] cba = cb(p_addr[12:10], bset);
    wire [9:0] cbp = cb(p_pre[12:10], bset);
    assign chr_a = (f_bg && in_split) ? (bg_sp | {6'd0, p_addr[11:0]}) :
                   (f_bg && ex_mode == 2'd1) ? (bg_ex | {6'd0, p_addr[11:0]}) :
                   {cba[7:0], p_addr[9:0]};
    // the early address: a tile's in its own dots (the name, the attribute)
    assign chr_p = (f_bgw && in_split) ? (bg_sp | {6'd0, p_pre[11:0]}) :
                   (f_bgw && ex_mode == 2'd1) ? (bg_ex | {6'd0, p_pre[11:0]}) :
                   {cbp[7:0], p_pre[9:0]};

    // ---- reads ----
    wire [15:0] prod = mul_a * mul_b;
    wire is5204 = b_addr == 16'h5204, is5205 = b_addr == 16'h5205, is5206 = b_addr == 16'h5206;
    assign rd_hit = is5204 || is5205 || is5206 || (ex_cpu && ex_mode[1]);
    assign rd_q = is5204 ? {pend_seen, in_frame_n, 6'd0} : is5205 ? prod[7:0] : is5206 ? prod[15:8] : ex_qa;

    // ---- the lines: this clock's ends and counts, in the model's order ----
    // (the picture off at a cycle's start; the line counted at its fifth
    // dot; the NMI vector or 5204h read at the access)
    wire rd_cpu = cpu_ce && b_rw;
    wire vec_rd = rd_cpu && (b_addr == 16'hfffa || b_addr == 16'hfffb);
    wire count = dot_ce && dot == 9'd5 && line < 9'd240 && ren;
    always @* begin
        in_frame_n = in_frame; irq_pend_n = irq_pend; line_cnt_n = line_cnt;
        if ((cpu_ce && !ren) || (dot_ce && line == 9'd240 && dot == 9'd0)) begin in_frame_n = 1'b0; irq_pend_n = 1'b0; line_cnt_n = 8'd0; end
        if (count) begin
            if (!in_frame_n) begin in_frame_n = 1'b1; line_cnt_n = 8'd0; end
            else begin line_cnt_n = line_cnt_n + 8'd1; if (line_cnt_n == irq_target) irq_pend_n = 1'b1; end
        end
        if (vec_rd) begin in_frame_n = 1'b0; irq_pend_n = 1'b0; line_cnt_n = 8'd0; end
        pend_seen = irq_pend_n;                     // (what a read of 5204h sees, and then clears)
        if (rd_cpu && is5204) irq_pend_n = 1'b0;
    end
    wire irq_en_n = (wr5 && b_addr[11:0] == 12'h204) ? b_dout[7] : irq_en;
    assign irq = irq_pend_n && irq_en_n;

    // ---- registers ----
    integer i;
    always @(posedge clk) begin
        if (rst) begin
            prg_mode <= 2'd3; chr_mode <= 2'd0; prot1 <= 2'd1; prot2 <= 2'd2; ex_mode <= 2'd3;
            nt_map <= 8'd0; fill_tile <= 8'd0; fill_attr <= 2'd0; chr_hi <= 2'd0; last_b <= 1'b0;
            for (i = 0; i < 5; i = i + 1) prg[i] <= 8'hff;
            for (i = 0; i < 8; i = i + 1) chr_av[i] <= 10'd0;
            for (i = 0; i < 4; i = i + 1) chr_bv[i] <= 10'd0;
            split_ctl <= 8'd0; split_scroll <= 8'd0; split_bank <= 8'd0; split_y <= 8'd0;
            irq_target <= 8'd0; irq_en <= 1'b0; irq_pend <= 1'b0; in_frame <= 1'b0; line_cnt <= 8'd0;
            mul_a <= 8'd0; mul_b <= 8'd0; ext <= 8'd0;
        end else begin
            in_frame <= in_frame_n; irq_pend <= irq_pend_n; line_cnt <= line_cnt_n;
            if (dot_ce) begin
                if (f_nt && sub == 3'd0) ext <= ex_qb;
                if (count) split_y <= !in_frame ? split_scroll : (split_y == 8'd239 ? 8'd0 : split_y + 8'd1);
            end
            if (wr5) begin
                if (b_addr[11:3] == 9'b0001_0010_0) begin chr_av[b_addr[2:0]] <= {chr_hi, b_dout}; last_b <= 1'b0; end      // 5120h-5127h
                else if (b_addr[11:2] == 10'b0001_0010_10) begin chr_bv[b_addr[1:0]] <= {chr_hi, b_dout}; last_b <= 1'b1; end // 5128h-512Bh
                else if (b_addr[11:0] >= 12'h113 && b_addr[11:0] <= 12'h117) prg[b_addr[2:0] - 3'd3] <= b_dout;
                else case (b_addr[11:0])
                12'h100: prg_mode <= b_dout[1:0];
                12'h101: chr_mode <= b_dout[1:0];
                12'h102: prot1 <= b_dout[1:0];
                12'h103: prot2 <= b_dout[1:0];
                12'h104: ex_mode <= b_dout[1:0];
                12'h105: nt_map <= b_dout;
                12'h106: fill_tile <= b_dout;
                12'h107: fill_attr <= b_dout[1:0];
                12'h130: chr_hi <= b_dout[1:0];
                12'h200: split_ctl <= b_dout;
                12'h201: split_scroll <= b_dout;
                12'h202: split_bank <= b_dout;
                12'h203: irq_target <= b_dout;
                12'h204: irq_en <= b_dout[7];
                12'h205: mul_a <= b_dout;
                12'h206: mul_b <= b_dout;
                default: ;
                endcase
            end
        end
    end
endmodule
`default_nettype wire
